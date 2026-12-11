package app

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DhanushSantosh/OutBuild/internal/identity"
	"github.com/DhanushSantosh/OutBuild/internal/store"
)

// TestAgentIdentityIsolation proves RFC 0051's guarantees end to end:
// launch-bound agents sign only as themselves, never as each other or the
// owner; an unbound agent process must name its identity; and no agent can
// change the human's primary profile.
func TestAgentIdentityIsolation(t *testing.T) {
	project := t.TempDir()
	cleanupProjectDaemon(t, project)
	userDir := filepath.Join(project, "user")
	t.Setenv("OUTBUILD_CONFIG_DIR", userDir)
	t.Setenv("OUTBUILD_CREDENTIAL_DIR", filepath.Join(project, "credentials"))
	var out, stderr bytes.Buffer
	run := func(args ...string) error {
		t.Helper()
		out.Reset()
		stderr.Reset()
		return Run(append(args, "--project", project, "--json"), &out, &stderr)
	}
	must := func(args ...string) {
		t.Helper()
		if err := run(args...); err != nil {
			t.Fatalf("%v: %v\n%s%s", args, err, out.String(), stderr.String())
		}
	}
	refused := func(want string, args ...string) {
		t.Helper()
		err := run(args...)
		if err == nil || !strings.Contains(err.Error()+stderr.String(), want) {
			t.Fatalf("%v: want refusal containing %q, got %v\n%s", args, want, err, out.String())
		}
	}
	signedBy := func(actor string, args ...string) {
		t.Helper()
		must(args...)
		if !strings.Contains(out.String(), `"actor":"`+actor+`"`) {
			t.Fatalf("%v: want signer %s, got %s", args, actor, out.String())
		}
	}
	bind := func(actor, projectID string) {
		t.Setenv("OUTBUILD_ACTOR", actor)
		t.Setenv("OUTBUILD_PROJECT_ID", projectID)
	}
	post := func(id string) []string {
		return []string{"message", "post", "--id", id, "--to", "owner", "--subject", id}
	}

	// A human terminal sets the project up.
	must("init", "--non-interactive", "--owner", "owner", "--mode", "personal")
	for _, agent := range []string{"codex-one", "codex-two"} {
		must("agent", "register", "--actor", "owner", "--id", agent)
		must("agent", "activate", "--actor", "owner", "--id", agent, "--role", "AGENT", "--scope", "src")
	}
	must("approval", "request", "--actor", "owner", "--id", "human-review", "--tier", "HUMAN", "--action", "review fixture")
	cfg, err := store.Open(project).Config()
	if err != nil {
		t.Fatal(err)
	}
	configPath := filepath.Join(userDir, "config.json")
	configBefore, err := os.ReadFile(configPath)
	if err != nil {
		t.Fatal(err)
	}

	// Two launch-bound agents in the same project.
	for _, pair := range [][2]string{{"codex-one", "codex-two"}, {"codex-two", "codex-one"}} {
		self, other := pair[0], pair[1]
		bind(self, cfg.ProjectID)
		signedBy(self, post("from-"+self)...)
		signedBy(self, append(post("explicit-"+self), "--actor", self)...)
		refused("launch-bound", append(post("as-other-"+self), "--actor", other)...)
		refused("launch-bound", append(post("as-owner-"+self), "--actor", "owner")...)
		refused("launch-bound", append(post("by-profile-"+self), "--profile", cfg.ProjectID+":"+other)...)
		refused("launch-bound", "approval", "approve", "--actor", "owner", "--id", "human-review")
		refused("launch-bound", "profile", "use", cfg.ProjectID+":owner")
		refused("launch-bound", "profile", "remove-project", "--project-id", cfg.ProjectID)
		refused("launch-bound", "profile", "relocate", "--project-id", cfg.ProjectID, "--path", project)
		must("profile", "current")
		if !strings.Contains(out.String(), `"actor":"`+self+`"`) || !strings.Contains(out.String(), identity.ActorSourceLaunchBinding) {
			t.Fatalf("a bound process must read as itself: %s", out.String())
		}
	}
	configAfter, err := os.ReadFile(configPath)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(configBefore, configAfter) {
		t.Fatal("launch-bound processes must never change the shared profile config")
	}

	// Codex's R5 review repro: an agent bound to another project must not
	// remove this project's profiles, primary included.
	bind("codex-one", "some-other-project")
	refused("launch-bound", "profile", "remove-project", "--project-id", cfg.ProjectID)
	if user, loadErr := identity.LoadUserConfig(); loadErr != nil || len(user.Profiles) == 0 {
		t.Fatalf("profiles must survive a refused removal: %+v, %v", user, loadErr)
	}

	// A bound actor must be a registered agent, in the bound project.
	bind("codex-ghost", cfg.ProjectID)
	refused("registered agent", post("ghost")...)
	bind("owner", cfg.ProjectID)
	refused("registered agent", post("bound-owner")...)
	bind("codex-one", "some-other-project")
	refused("launch-bound to project", post("wrong-project")...)

	// A bound agent can register itself, then sign once activated.
	bind("codex-three", cfg.ProjectID)
	must("agent", "register", "--id", "codex-three", "--principal-type", "AGENT")
	bind("", "")
	must("agent", "activate", "--actor", "owner", "--id", "codex-three", "--role", "AGENT", "--scope", "src")
	bind("codex-three", cfg.ProjectID)
	signedBy("codex-three", post("from-codex-three")...)

	// The deprecated spelling still binds, with a warning.
	bind("", "")
	t.Setenv("OUTBUILD_AGENT_ID", "codex-one")
	t.Setenv("OUTBUILD_PROJECT_ID", cfg.ProjectID)
	signedBy("codex-one", post("legacy-binding")...)
	if !strings.Contains(stderr.String(), "OUTBUILD_AGENT_ID is deprecated") {
		t.Fatalf("expected a deprecation warning, got %q", stderr.String())
	}
	refused("launch-bound", append(post("legacy-other"), "--actor", "codex-two")...)
	t.Setenv("OUTBUILD_AGENT_ID", "")
	t.Setenv("OUTBUILD_PROJECT_ID", "")

	// A binding without its project is refused outright, so one actor ID
	// can't be carried into other projects.
	t.Setenv("OUTBUILD_ACTOR", "codex-one")
	refused("needs both OUTBUILD_ACTOR and OUTBUILD_PROJECT_ID", post("actor-only")...)
	t.Setenv("OUTBUILD_ACTOR", "")

	// Unbound agent processes must name an agent identity.
	for _, marker := range []string{"CODEX_THREAD_ID", "OPENCODE", "AI_AGENT"} {
		t.Setenv(marker, "1")
		refused("must name its own identity", post("unnamed-"+marker)...)
		refused("registered agent", append(post("owner-"+marker), "--actor", "owner")...)
		refused("agent process", "profile", "use", cfg.ProjectID+":owner")
		refused("agent process", "profile", "remove-project", "--project-id", cfg.ProjectID)
		signedBy("codex-two", append(post("named-"+marker), "--actor", "codex-two")...)
		t.Setenv(marker, "")
	}

	// The human terminal: owner by default, and only a human can be primary.
	signedBy("owner", post("human-default")...)
	refused("only a human", "profile", "use", cfg.ProjectID+":codex-one")
	must("profile", "use", cfg.ProjectID+":owner")
	must("approval", "approve", "--id", "human-review")

	// A pre-R5 config naming an agent as primary falls back to the owner,
	// is cleaned up, and says so.
	user, err := identity.LoadUserConfig()
	if err != nil {
		t.Fatal(err)
	}
	agentProfile := user.Profiles[cfg.ProjectID+":codex-one"]
	agentProfile.PrincipalType = ""
	user.Profiles[cfg.ProjectID+":codex-one"] = agentProfile
	user.ActiveProfile = cfg.ProjectID + ":codex-one"
	if err = identity.SaveUserConfig(user); err != nil {
		t.Fatal(err)
	}
	signedBy("owner", post("after-agent-primary")...)
	if !strings.Contains(stderr.String(), "only a human can be the primary profile") {
		t.Fatalf("expected a warning about the agent primary profile, got %q", stderr.String())
	}
	if user, err = identity.LoadUserConfig(); err != nil || user.ActiveProfile != "" ||
		user.Profiles[cfg.ProjectID+":codex-one"].PrincipalType != identity.PrincipalTypeAgent {
		t.Fatalf("agent primary profile not cleaned up: %+v, %v", user, err)
	}
	must("verify")
}

func TestAgentEnvPrintsTheLaunchBinding(t *testing.T) {
	project := t.TempDir()
	cleanupProjectDaemon(t, project)
	t.Setenv("OUTBUILD_CONFIG_DIR", filepath.Join(project, "user"))
	t.Setenv("OUTBUILD_CREDENTIAL_DIR", filepath.Join(project, "credentials"))
	var out, stderr bytes.Buffer
	run := func(args ...string) error {
		out.Reset()
		stderr.Reset()
		return Run(append(args, "--project", project), &out, &stderr)
	}
	if err := run("init", "--non-interactive", "--owner", "owner", "--mode", "personal"); err != nil {
		t.Fatal(err)
	}
	cfg, err := store.Open(project).Config()
	if err != nil {
		t.Fatal(err)
	}
	if err = run("agent", "env", "--id", "claude-builder"); err != nil {
		t.Fatal(err)
	}
	want := "export OUTBUILD_ACTOR=claude-builder\nexport OUTBUILD_PROJECT_ID=" + cfg.ProjectID + "\n"
	if out.String() != want {
		t.Fatalf("got %q, want %q", out.String(), want)
	}
	if !strings.Contains(stderr.String(), "not registered yet") {
		t.Fatalf("an unregistered agent should get a registration note, got %q", stderr.String())
	}
	if err = run("agent", "env", "--id", "owner"); err == nil || !strings.Contains(err.Error(), "human principal") {
		t.Fatalf("binding a human must be refused, got %v", err)
	}
	if err = run("agent", "env", "--id", "not a valid id"); err == nil {
		t.Fatal("an invalid agent ID must be refused")
	}
}

func TestHumanReceiptShowsIdentitySource(t *testing.T) {
	project := t.TempDir()
	cleanupProjectDaemon(t, project)
	t.Setenv("OUTBUILD_CONFIG_DIR", filepath.Join(project, "user"))
	t.Setenv("OUTBUILD_CREDENTIAL_DIR", filepath.Join(project, "credentials"))
	var out, stderr bytes.Buffer
	run := func(args ...string) {
		t.Helper()
		out.Reset()
		stderr.Reset()
		if err := Run(append(args, "--project", project, "--output", "plain"), &out, &stderr); err != nil {
			t.Fatalf("%v: %v %s", args, err, stderr.String())
		}
	}
	run("init", "--non-interactive", "--owner", "owner", "--mode", "personal")
	run("message", "post", "--id", "default-owner", "--to", "owner", "--subject", "hi")
	if !strings.Contains(out.String(), "project owner (default)") {
		t.Fatalf("receipt must say how the signer was chosen:\n%s", out.String())
	}
	run("message", "post", "--id", "explicit-owner", "--to", "owner", "--subject", "hi", "--actor", "owner")
	if !strings.Contains(out.String(), "explicit --actor") {
		t.Fatalf("receipt must say the signer was explicit:\n%s", out.String())
	}
}
