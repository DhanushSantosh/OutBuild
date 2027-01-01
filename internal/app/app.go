package app

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/model"

	"github.com/DhanushSantosh/OutBuild/internal/buildinfo"
	"github.com/DhanushSantosh/OutBuild/internal/cliui"
	"github.com/DhanushSantosh/OutBuild/internal/failure"
	"github.com/DhanushSantosh/OutBuild/internal/identity"
	"github.com/DhanushSantosh/OutBuild/internal/projectlifecycle"
	"github.com/DhanushSantosh/OutBuild/internal/service"
	"github.com/DhanushSantosh/OutBuild/internal/store"
	"github.com/spf13/cobra"
)

var Version = buildinfo.Version

const APIVersion = "outbuild/v1"

const (
	// daemonReadyTimeout bounds how long ensureDaemon waits for a newly
	// spawned daemon to answer a health check before giving up. Widened
	// from the original 10s: under `-race` (which adds real per-goroutine
	// scheduling overhead) combined with genuine CI/system contention,
	// TestEnsureDaemonReplacesIncompatibleDaemon's in-process daemon
	// goroutine (its TestMain replaces the real subprocess spawn with one,
	// see app_test.go) intermittently didn't get scheduled in time to bind
	// and answer even one health check within 10s, on a clean re-run of
	// the exact same commit with no code changes. Widened again from 20s
	// to 40s: even at 20s this test kept hitting the ceiling specifically
	// on GitHub's macOS-latest runners (confirmed on three separate,
	// unrelated PRs in one session, always resolved by a bare rerun of the
	// identical commit) -- macOS Actions runners are known to be
	// meaningfully slower/more contended than the Linux/Windows ones for
	// CPU-bound work like this. 40s gives real headroom there too without
	// meaningfully changing production behavior -- a real subprocess
	// normally becomes healthy in milliseconds, so this ceiling is rarely
	// reached at all outside exactly this kind of CI contention.
	daemonReadyTimeout      = 40 * time.Second
	daemonReadyPollInterval = 100 * time.Millisecond
	// daemonHealthRequestTimeout caps ONE health probe, not the whole wait
	// -- daemonReadyTimeout above does that. The distinction matters: at
	// 300ms this cap was tight enough that a daemon which was up and merely
	// answering slowly failed every single probe, so the loop burned all 40s
	// and then reported a healthy daemon as never ready. Seen live in CI run
	// 35908564798 on 0ccbb23, where TestEnsureDaemonReplacesIncompatibleDaemon
	// consumed the full budget (40.77s) on windows-latest and a re-run of the
	// identical tree passed. Raising daemonReadyTimeout again would not have
	// helped; it was already generous and fully spent.
	//
	// 3s is chosen to be far above any plausible loopback health round trip
	// while staying well under the 40s ceiling, so a stuck probe still yields
	// to the deadline rather than pinning the loop. This is not a test-only
	// concern: ensureDaemon runs for real users, and a loaded workstation hits
	// the same path.
	daemonHealthRequestTimeout = 3 * time.Second
	// daemonShutdownWaitAttempts/daemonShutdownWaitSleep bound how long
	// ensureDaemon waits for an incompatible daemon to actually stop
	// responding before spawning its replacement. This must comfortably
	// exceed the graceful-shutdown allowance daemon.Run itself grants
	// (internal/daemon/run.go's daemonShutdownTimeout, 10s) -- otherwise a
	// daemon that legitimately uses its full shutdown budget (e.g.
	// draining an in-flight request) hasn't released its socket yet when
	// the replacement tries to bind. That bind then fails silently
	// (ListenLocal sees a still-live socket and returns os.ErrExist), and
	// ensureDaemon burns its entire daemonReadyTimeout waiting for a
	// daemon that never actually started. The previous ~3s budget
	// (20 attempts * 150ms) intermittently lost this race under real
	// scheduling jitter. 100 attempts * (health-check timeout + sleep) =
	// 15s comfortably exceeds the 10s the old daemon is allowed to take.
	daemonShutdownWaitAttempts = 100
	daemonShutdownWaitSleep    = 50 * time.Millisecond
)

type Envelope struct {
	APIVersion string     `json:"api_version"`
	OK         bool       `json:"ok"`
	Command    string     `json:"command"`
	Result     any        `json:"result,omitempty"`
	Order      []string   `json:"order,omitzero"`
	NextCursor string     `json:"next_cursor,omitempty"`
	Delivery   any        `json:"delivery,omitempty"`
	Error      *ErrorBody `json:"error,omitempty"`
	Warnings   []string   `json:"warnings,omitempty"`
}

// StreamEnvelope is the stable one-record-per-line contract for commands
// whose natural result is a stream.
type StreamEnvelope struct {
	APIVersion string     `json:"api_version"`
	Command    string     `json:"command"`
	Event      string     `json:"event"`
	Timestamp  time.Time  `json:"timestamp"`
	Data       any        `json:"data,omitempty"`
	Error      *ErrorBody `json:"error,omitempty"`
}
type ErrorBody struct {
	Code    string `json:"code"`
	Message string `json:"message"`
	Details any    `json:"details,omitempty"`
}
type ExitError struct {
	Code     int
	Kind     string
	Err      error
	Reported bool
}

func (e *ExitError) Error() string { return e.Err.Error() }

// ContainsJSONFlag reports whether --json is literally present in args.
// Used both here (to still emit a JSON-formatted error when a cobra-level
// parse failure happens before c.json's normal flag binding runs) and by
// cmd/outbuild/main.go (to avoid double-printing a plain-text error
// alongside one Run already emitted as JSON) -- kept as one canonical
// implementation shared by both, rather than two copies that could drift
// out of sync with each other about what counts as "the --json flag was
// requested."
func ContainsJSONFlag(args []string) bool {
	for _, arg := range args {
		if arg == "--json" {
			return true
		}
	}
	return false
}

type cli struct {
	out, err                                    io.Writer
	json, jsonl, nonInteractive, noColor, quiet bool
	verbose, details                            bool
	output                                      string
	project, profile, actor                     string
	timeout                                     time.Duration
	// promptProtocol selects structured prompts (RFC 0054); prompts is the
	// session it opens.
	promptProtocol  int
	prompts         *promptSession
	svc             *service.Service
	cmd             string
	actorResolution identity.ActorResolution
	pendingWarnings []string
	// nextCursor is a paged list's cursor for its next page (R1 D14).
	nextCursor string
	// restoreTeamAccess undoes the Team access prepareTeamJoin stored. Run
	// calls it when the command fails, and RunE clears it once the join has
	// succeeded (R1 L8).
	restoreTeamAccess func() error
	processExitCode   int
	handoffRunner     commandRunner
	in                io.Reader
	fetchReleaseFn    func(ctx context.Context, channel, version string) (githubRelease, error)
	installReleaseFn  func(ctx context.Context, r githubRelease) (map[string]any, error)
}

type commandRunner func(
	context.Context,
	string,
	[]string,
	io.Reader,
	io.Writer,
	io.Writer,
) error

func runCommand(
	ctx context.Context,
	executable string,
	arguments []string,
	stdin io.Reader,
	stdout io.Writer,
	stderr io.Writer,
) error {
	process := exec.CommandContext(ctx, executable, arguments...)
	process.Stdin = stdin
	process.Stdout = stdout
	process.Stderr = stderr
	return process.Run()
}

var launchDaemonProcess = func(executable, projectRoot string, output io.Writer) error {
	process := exec.Command(executable, "daemon", "serve", "--project", projectRoot)
	process.Stdout = output
	process.Stderr = output
	if err := process.Start(); err != nil {
		return err
	}
	return process.Process.Release()
}

func Run(args []string, stdout, stderr io.Writer) error {
	buildinfo.Version = Version
	store.RuntimeVersion = Version
	store.RuntimeBuildID = buildinfo.ResolvedBuildID()
	c := &cli{out: stdout, err: stderr, timeout: 10 * time.Second}
	root := c.root()
	root.SetArgs(args)
	root.SetOut(stdout)
	root.SetErr(stderr)
	root.SilenceUsage = true
	root.SilenceErrors = true
	e := root.Execute()
	// A Team join stores its access before the project opens, so any later
	// failure in the command, not only the join itself, must undo it.
	// RunE clears restoreTeamAccess once the join has succeeded.
	if e != nil && c.restoreTeamAccess != nil {
		if restoreErr := c.restoreTeamAccess(); restoreErr != nil {
			e = errors.Join(e, fmt.Errorf("restore this checkout's earlier Team access: %w", restoreErr))
		}
	}
	if e != nil {
		// c.json is bound by cobra's normal flag parsing, which a
		// pre-execution parse failure (an unknown flag, in particular)
		// short-circuits before that binding ever happens -- confirmed
		// live: `decision create --summary <invalid-flag> --json` left
		// c.json false despite --json being right there in argv, and
		// printed nothing at all on any platform tested, because
		// main.go's own containsJSONFlag(os.Args[1:]) check separately
		// assumes this branch already handled it whenever --json is
		// literally present. Falling back to a raw scan of args here
		// closes that gap without either layer needing to trust the
		// other's assumption about who's responsible.
		reported := false
		if containsOutputJSONL(args) {
			_ = json.NewEncoder(stderr).Encode(StreamEnvelope{
				APIVersion: APIVersion, Command: c.cmd, Event: "error", Timestamp: time.Now().UTC(),
				Error: &ErrorBody{Code: errorCode(e), Message: e.Error(), Details: errorDetails(e)},
			})
			reported = true
		} else if c.json || ContainsJSONFlag(args) || containsOutputJSON(args) {
			body := Envelope{APIVersion: APIVersion, OK: false, Command: c.cmd, Error: &ErrorBody{Code: errorCode(e), Message: e.Error(), Details: errorDetails(e)}}
			_ = json.NewEncoder(stderr).Encode(body)
			reported = true
		} else {
			mode := cliui.Mode(c.output)
			if mode != cliui.ModePlain {
				mode = cliui.ModeHuman
			}
			_ = (cliui.Presenter{
				Out: stderr, Mode: mode,
				Capabilities: cliui.DetectCapabilities(stderr, c.noColor),
			}).RenderError(errorCode(e), e.Error(), errorHint(errorCode(e)))
			reported = true
		}
		return &ExitError{Code: exitCode(e), Kind: errorCode(e), Err: e, Reported: reported}
	}
	if c.processExitCode != 0 {
		err := fmt.Errorf("wrapped process exited with status %d", c.processExitCode)
		return &ExitError{Code: c.processExitCode, Kind: "PROCESS_EXIT", Err: err}
	}
	return nil
}

func containsOutputJSON(args []string) bool {
	for index, argument := range args {
		if argument == "--output=json" {
			return true
		}
		if argument == "--output" && index+1 < len(args) && args[index+1] == "json" {
			return true
		}
	}
	return false
}

func containsOutputJSONL(args []string) bool {
	for index, argument := range args {
		if argument == "--output=jsonl" {
			return true
		}
		if argument == "--output" && index+1 < len(args) && args[index+1] == "jsonl" {
			return true
		}
	}
	return false
}

func errorHint(code string) string {
	switch code {
	case "VALIDATION":
		return "Run the command with --help to review required flags and accepted values."
	case "AUTHORIZATION":
		return "Check the active actor, profile, role, and granted scopes."
	case "CONFLICT", "STALE_PRECONDITION":
		return "Refresh the current project state, then retry against the latest sequence."
	case "OFFLINE", "UNAVAILABLE":
		return "Check runtime connectivity and retry."
	case "NOT_A_PROJECT":
		return "Run `outbuild init` here to start a new project, or run this command from an existing one."
	default:
		return "Run the command with --help or use --verbose for more operational context."
	}
}

// projectScope classifies how much project context a command's
// PersistentPreRunE must establish before RunE. See RFC 0027 section 12.
type projectScope int

const (
	projectRequired projectScope = iota // an initialized project is mandatory; a missing one is an error
	projectOptional                     // use the project when the cwd has one; otherwise run degraded with c.svc == nil
	projectUserOnly                     // never touch a project; user-installation reconcile only
	projectExempt                       // touch nothing (servers, init, version, completion, project upgrade)
)

func classifyProjectScope(cmd *cobra.Command) projectScope {
	name := cmd.Name()
	path := cmd.CommandPath()
	switch {
	case name == "version", name == "init", name == "completion", name == "command-catalog",
		path == "outbuild skill list", path == "outbuild skill show",
		strings.HasPrefix(path, "outbuild project upgrade"),
		strings.HasPrefix(path, "outbuild profile owner"),
		path == "outbuild daemon serve",
		cmd.HasParent() && cmd.Parent() == cmd.Root() && removedCommandGroups[name] != "",
		path == "outbuild message resolve":
		return projectExempt
	case path == "outbuild update",
		path == "outbuild profile list", path == "outbuild profile use",
		path == "outbuild profile relocate", path == "outbuild profile remove-project":
		return projectUserOnly
	case name == "config", name == "doctor", name == "agent-instructions", name == "whoami",
		path == "outbuild profile current":
		return projectOptional
	default:
		return projectRequired
	}
}

func (c *cli) root() *cobra.Command {
	r := &cobra.Command{
		SuggestionsMinimumDistance: 2,
		Use:                        "outbuild",
		Short:                      "Governed coordination for concurrent agents",
		Long: "OutBuild coordinates agents through signed project state, explicit ownership, and auditable transitions.\n\n" +
			"Output contracts: --output human|plain|json|jsonl. Human is TTY-aware; plain is stable text; JSON preserves the versioned envelope; JSONL is available only for natural streams.\n\n" +
			"Run `outbuild` or its short alias `ob`.",
		Example: "  outbuild status\n" +
			"  outbuild task list --output plain\n" +
			"  outbuild watch --output jsonl\n" +
			"  outbuild message post --id m1 --kind ACTION --to builder --subject \"Run tests\" --body \"...\" --json",
		Version: Version, PersistentPreRunE: func(cmd *cobra.Command, args []string) error {
			c.cmd = cmd.CommandPath()
			if cmd.Flags().Changed("prompt-protocol") {
				session, err := openPromptSession(cmd, c.promptProtocol, c.json)
				if err != nil {
					return err
				}
				c.prompts = session
			}
			if c.json && cmd.Flags().Changed("output") && c.output != string(cliui.ModeJSON) {
				return errors.New("conflicting output modes: --json requires --output json")
			}
			switch c.output {
			case "", string(cliui.ModeHuman), string(cliui.ModePlain):
			case string(cliui.ModeJSON):
				c.json = true
			case string(cliui.ModeJSONL):
				if cmd.CommandPath() != "outbuild watch" {
					return errors.New("--output jsonl is not supported by this command")
				}
				c.jsonl = true
			default:
				return fmt.Errorf("invalid output mode %q (expected human, plain, json, or jsonl)", c.output)
			}
			scope := classifyProjectScope(cmd)
			if scope == projectExempt {
				return nil
			}
			if scope == projectUserOnly {
				// `update` is about to replace this executable, so
				// reconciling projects here would do it with the binary on
				// its way out. That is not merely wasted work: a project
				// whose recorded minimum toolkit is already the incoming
				// version is refused by the outgoing one
				// (projectlifecycle.Inspect), and the resulting "skipped
				// lifecycle inspection ... requires toolkit X, running Y"
				// warnings are flushed at the end of the command -- after
				// the update succeeded -- reading as though reconciliation
				// failed when it had not yet been attempted.
				//
				// update does its own reconciliation properly, by re-execing
				// the freshly installed binary (handoffProjectUpgrade runs
				// `<installed> project upgrade --all-known`). Skipping here
				// leaves exactly one reconcile pass, performed by the
				// version that will actually be running afterwards.
				if cmd.CommandPath() == "outbuild update" {
					return nil
				}
				warnings, e := c.reconcileUserInstallation(cmd.Context(), "")
				c.pendingWarnings = append(c.pendingWarnings, warnings...)
				return e
			}
			root := c.project
			if root == "" {
				var e error
				root, e = os.Getwd()
				if e != nil {
					return e
				}
			}
			if scope == projectRequired {
				if absoluteRoot, absErr := filepath.Abs(root); absErr == nil {
					root = absoluteRoot
				}
				if cmd.CommandPath() == "outbuild agent join" {
					if e := c.prepareTeamJoin(cmd, root); e != nil {
						return e
					}
				}
				if !initializedProject(root) {
					return &projectlifecycle.Error{
						Code:    projectlifecycle.CodeNotAProject,
						Message: fmt.Sprintf("%s is not an OutBuild project", root),
					}
				}
			}
			if cmd.CommandPath() == "outbuild skill install" {
				// Skill files are local. Checking or installing them does
				// not start a daemon or reconcile other registered projects.
				c.svc = service.NewTolerant(root)
				return nil
			}
			// projectOptional commands run project-less when the current
			// directory has no initialized project. They set c.svc to nil
			// and each RunE checks for it -- see RFC 0027 section 12.
			if scope == projectOptional {
				if _, ok := currentInitializedProject(root); !ok {
					warnings, e := c.reconcileUserInstallation(cmd.Context(), "")
					c.pendingWarnings = append(c.pendingWarnings, warnings...)
					c.svc = nil
					return e
				}
			}
			applyLifecycle := scope == projectRequired && cmd.Name() != "doctor"
			if applyLifecycle {
				warnings, e := c.reconcileUserInstallation(cmd.Context(), root)
				c.pendingWarnings = append(c.pendingWarnings, warnings...)
				if e != nil {
					return e
				}
			}
			if _, e := projectlifecycle.Reconcile(cmd.Context(), projectlifecycle.Options{
				Root: root, Version: Version, BuildID: buildinfo.ResolvedBuildID(),
				Apply: applyLifecycle, Timeout: c.timeout, StopDaemon: applyLifecycle,
			}); e != nil {
				return e
			}
			if scope == projectOptional || cmd.Name() == "doctor" {
				c.svc = service.NewTolerant(root)
			} else {
				c.svc = service.New(root)
			}
			switch cmd.Name() {
			case "mcp":
				c.svc.PassphrasePrompt = nonInteractivePassphrasePrompt("an MCP connection")
			case "tui":
				c.svc.PassphrasePrompt = nonInteractivePassphrasePrompt("the TUI")
			default:
				c.svc.PassphrasePrompt = promptPassphrase
				if c.prompts != nil {
					c.svc.Signing = c.prompts
				}
			}
			cfg, e := c.svc.Store.Config()
			if e != nil {
				return fmt.Errorf("open project runtime: %w", e)
			}
			if e = c.svc.Store.EnsureRuntimeHidden(); e != nil {
				return e
			}
			binding, e := identity.LaunchBindingFromEnvironment()
			if e != nil {
				return e
			}
			// Repairing stale profile paths rewrites the user's profile index,
			// which only a human terminal may change (RFC 0051).
			if !binding.Bound() && identity.AgentMarker() == "" {
				autoRelocateStaleProfiles(cfg.ProjectID, root)
			}
			c.svc.Store.LockTimeout = c.timeout
			c.svc.SetRemoteRecovery(func() error { return ensureDaemon(root, cfg) })
			if scope == projectRequired && cmd.Name() != "doctor" && (cfg.RuntimeMode == "service" || cfg.RuntimeMode == "personal") {
				if e = ensureDaemon(root, cfg); e != nil {
					return e
				}
			}
			if binding.Deprecated {
				fmt.Fprintln(c.err, "warning: OUTBUILD_AGENT_ID is deprecated; set OUTBUILD_ACTOR instead (see `outbuild agent env`)")
			}
			if c.profile != "" && !binding.Bound() {
				fmt.Fprintln(c.err, "warning: --profile is deprecated; use --actor")
			}
			explicitActor := strings.TrimSpace(c.actor)
			userConfig := identity.UserConfig{Profiles: map[string]identity.Profile{}}
			if !binding.Bound() && explicitActor == "" {
				if userConfig, e = identity.LoadUserConfig(); e != nil {
					return fmt.Errorf("load identity profiles: %w", e)
				}
				for _, warning := range userConfig.Warnings {
					fmt.Fprintln(c.err, "warning: "+warning)
				}
			}
			// RFC 0039 section 4: --actor may name a principal by display
			// name. Resolved here, against project state, rather than in
			// identity.ResolveActor. A reference that resolves to nothing is
			// left alone so the "unknown actor" paths report it; an
			// ambiguous one stops the command and names the candidates.
			if explicitActor != "" {
				named := explicitActor
				if state, stateErr := c.svc.StateSelection("", "agents"); stateErr == nil {
					resolved, resolveErr := model.ResolvePrincipal(state.Agents, explicitActor)
					var ambiguous *model.AmbiguousPrincipalError
					switch {
					case resolveErr == nil:
						named = resolved
					case errors.As(resolveErr, &ambiguous):
						return resolveErr
					}
				}
				explicitActor = named
			}
			c.actorResolution, e = identity.ResolveActor(identity.ActorResolutionRequest{
				ProjectID: cfg.ProjectID, ProjectOwner: cfg.Owner,
				Binding: binding, ExplicitActor: explicitActor, ExplicitProfile: c.profile,
				UserConfig: userConfig,
			})
			if e != nil {
				return &controlplane.Error{Code: controlplane.CodeAuthorization, Message: e.Error()}
			}
			c.actor = c.actorResolution.Actor
			if !binding.Bound() && explicitActor == "" {
				if e = c.reconcileProfiles(cfg, &userConfig); e != nil {
					return e
				}
			}
			c.configureSigner(cfg, binding, cmd.Name())
			return nil
		}}
	r.AddGroup(
		&cobra.Group{ID: "start", Title: "Getting started"},
		&cobra.Group{ID: "coordinate", Title: "Coordination"},
		&cobra.Group{ID: "identity", Title: "Identity and runtimes"},
		&cobra.Group{ID: "knowledge", Title: "Knowledge and state"},
		&cobra.Group{ID: "operations", Title: "Operations and integrations"},
	)
	f := r.PersistentFlags()
	f.StringVar(&c.project, "project", "", "target project root")
	f.StringVar(&c.profile, "profile", "", "deprecated: use --actor")
	f.StringVar(&c.actor, "actor", "", "confirm the owner or launch-bound agent ID")
	f.BoolVar(&c.json, "json", false, "emit a versioned JSON envelope")
	f.StringVar(&c.output, "output", "human", "output format: human, plain, json, or jsonl")
	f.BoolVar(&c.nonInteractive, "non-interactive", false, "never prompt")
	f.IntVar(&c.promptProtocol, "prompt-protocol", 0, "write structured prompts to the terminal on standard input")
	_ = f.MarkHidden("prompt-protocol")
	f.DurationVar(&c.timeout, "timeout", 10*time.Second, "transaction lock timeout")
	f.BoolVar(&c.noColor, "no-color", false, "disable ANSI color")
	f.BoolVarP(&c.quiet, "quiet", "q", false, "suppress non-essential output")
	f.BoolVarP(&c.verbose, "verbose", "v", false, "show operational metadata in human output")
	f.BoolVar(&c.details, "details", false, "show secondary and nested fields in human output")
	profile := c.profileCmd()
	current, _, _ := profile.Find([]string{"current"})
	r.AddCommand(&cobra.Command{
		Use: "whoami", Short: "Show which identity this process signs as", Args: cobra.NoArgs,
		RunE: current.RunE,
	})
	r.AddCommand(c.versionCmd(), c.initCmd(), c.projectCmd(), c.doctorCmd(), c.verifyCmd(), c.statusCmd(), c.workspaceCmd(), c.attentionCmd(), c.historyCmd(), c.agentCmd(), c.taskCmd(), c.messageCmd(), c.approvalCmd(), c.artifactCmd(), c.documentCmd(), c.providerCmd(), c.draftCmd(), c.archiveCmd(), c.exportCmd(), profile, c.configCmd(), c.updateCmd(), c.completionCmd(r), c.agentInstructionsCmd(), c.skillCmd(), c.mcpCmd(), c.watchCmd(), c.tuiCmd(), c.daemonCmd())
	r.AddCommand(c.commandCatalogCmd())
	for name := range removedCommandGroups {
		r.AddCommand(removedCommand(name, removedCommandGroups[name]))
	}
	configureRootHelp(r)
	return r
}

func configureRootHelp(root *cobra.Command) {
	groups := map[string]string{
		"version": "start", "init": "start", "status": "start", "doctor": "start", "verify": "start", "tui": "start",
		"task": "coordinate", "message": "coordinate", "approval": "coordinate", "attention": "coordinate", "workspace": "coordinate",
		"agent": "identity", "profile": "identity", "whoami": "identity",
		"artifact": "knowledge", "document": "knowledge", "draft": "knowledge", "archive": "knowledge", "history": "knowledge",
		"project": "operations", "config": "operations", "update": "operations", "watch": "operations", "export": "operations", "agent-instructions": "operations", "completion": "operations", "mcp": "operations",
		"skill": "start",
	}
	descriptions := map[string]string{
		"agent": "Manage governed identities, roles, scopes, and keys", "approval": "Request and resolve governed approvals",
		"archive": "Archive eligible completed project state", "artifact": "Store, inspect, and verify content-addressed artifacts",
		"attention":  "List everything currently needing operator intervention",
		"completion": "Generate shell completion source", "config": "Inspect and set user and project configuration",
		"doctor":   "Diagnose project health and actionable findings",
		"document": "Create and manage governed project documents",
		"export":   "Export project history as JSONL or Markdown", "history": "Inspect and search the signed event timeline",
		"message": "Post messages and manage recipient obligations", "mcp": "Serve the protocol-only MCP stdio interface",
		"profile": "Inspect and select local signing profiles",
		"skill":   "List, show and install OutBuild's agent skills",
		"status":  "Show a concise project operational summary",
		"task":    "Coordinate ownership, leases, handoffs, and task lifecycle", "tui": "Open the full-screen control room",
		"update": "Check for and install verified OutBuild releases", "verify": "Verify the signed project event chain",
		"version": "Show binary, schema, and project format versions", "watch": "Stream changes that require operator attention",
	}
	for _, command := range root.Commands() {
		command.GroupID = groups[command.Name()]
		if command.Short == "" {
			command.Short = descriptions[command.Name()]
		}
	}
}

// errorCode/exitCode delegate entirely to internal/failure's shared
// classifier -- the same one MCP's rpcFail uses -- so
// *projectlifecycle.Error and every other classified error type is
// unwrapped in exactly one place, not duplicated per interface.
func errorCode(e error) string {
	return failure.Code(e)
}

// errorDetails surfaces failure.Details(e) as ErrorBody.Details, so an
// error carrying machine-readable partial-outcome facts (see
// projectlifecycle.Error.Details) exposes them as real JSON instead of
// only inside the human-readable Message string.
func errorDetails(e error) any {
	return failure.Details(e)
}
func exitCode(e error) int {
	return failure.ExitStatus(e)
}

// autoRelocateStaleProfiles updates locally saved profiles for projectID when
// the project is opened at root and every recorded old ProjectRoot for that
// project no longer hosts an initialized copy of the same project.
func autoRelocateStaleProfiles(projectID, root string) {
	canonicalRoot := canonicalProjectRoot(root)
	if projectID == "" || canonicalRoot == "" {
		return
	}
	userConfig, err := identity.LoadUserConfig()
	if err != nil {
		return
	}
	hasStale := false
	for _, p := range userConfig.Profiles {
		if p.ProjectID != projectID {
			continue
		}
		oldRoot := canonicalProjectRoot(p.ProjectRoot)
		if oldRoot == canonicalRoot {
			continue
		}
		if oldRoot != "" {
			if oldCfg, cfgErr := store.Open(oldRoot).Config(); cfgErr == nil && oldCfg.ProjectID == projectID {
				return
			}
		}
		hasStale = true
	}
	if !hasStale {
		return
	}
	_ = identity.UpdateUserConfig(func(u *identity.UserConfig) error {
		*u, _ = u.RelocateProject(projectID, canonicalRoot)
		return nil
	})
}

// removedCommandGroups are the command groups restructure R4 (2026-12-11)
// deleted, each with what to do instead. They stay as hidden stubs so an
// agent or script with an old habit gets a pointed answer rather than a
// generic "unknown command".
var removedCommandGroups = map[string]string{
	"invocation": "ask for work with `message post --kind ACTION` and own it as a task",
	"runtime":    "an active agent identity is all an agent needs; there are no runtimes",
	"live":       "OutBuild no longer serves or attaches to provider sessions",
	"env":        "keep configuration in the repository or in a project document",
}

func removedCommand(name, instead string) *cobra.Command {
	return &cobra.Command{
		Use: name, Hidden: true, DisableFlagParsing: true, Args: cobra.ArbitraryArgs,
		RunE: func(*cobra.Command, []string) error {
			return &controlplane.Error{Code: controlplane.CodeValidation,
				Message: fmt.Sprintf("`outbuild %s` was removed: %s", name, instead)}
		},
	}
}
