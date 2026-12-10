package app

import (
	"io"
	"sort"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/cliui"
	"github.com/spf13/cobra"
	"github.com/spf13/pflag"
)

// CommandDocument is a stable, execution-free description of one visible CLI
// command. It exists so the product documentation can be generated from the
// same Cobra tree users execute instead of maintaining a second command list.
type CommandDocument struct {
	Path        string         `json:"path"`
	Use         string         `json:"use"`
	Summary     string         `json:"summary"`
	Description string         `json:"description,omitempty"`
	Example     string         `json:"example,omitempty"`
	Flags       []FlagDocument `json:"flags"`
}

// FlagDocument describes one local, persistent, or inherited command flag.
type FlagDocument struct {
	Name      string `json:"name"`
	Shorthand string `json:"shorthand,omitempty"`
	Usage     string `json:"usage"`
	Default   string `json:"default"`
	Type      string `json:"type"`
}

// CommandDocumentation returns the visible CLI surface without executing
// pre-run hooks, opening a project, or starting a daemon.
func CommandDocumentation() []CommandDocument {
	commandLine := &cli{out: io.Discard, err: io.Discard, timeout: 10 * time.Second}
	root := commandLine.root()
	documents := make([]CommandDocument, 0)
	collectCommandDocumentation(root, &documents)
	sort.Slice(documents, func(left, right int) bool {
		return documents[left].Path < documents[right].Path
	})
	return documents
}

func collectCommandDocumentation(command *cobra.Command, documents *[]CommandDocument) {
	if command.Hidden {
		return
	}
	*documents = append(*documents, describeCommand(command))
	for _, child := range command.Commands() {
		collectCommandDocumentation(child, documents)
	}
}

func describeCommand(command *cobra.Command) CommandDocument {
	return CommandDocument{
		Path:        command.CommandPath(),
		Use:         command.UseLine(),
		Summary:     command.Short,
		Description: command.Long,
		Example:     command.Example,
		Flags:       documentedFlags(command),
	}
}

type catalogEntry struct {
	CommandDocument
	Runnable         bool     `json:"runnable"`
	RequiresProject  bool     `json:"requires_project"`
	RequiresTerminal bool     `json:"requires_terminal"`
	LocalActorFlag   bool     `json:"local_actor_flag"`
	RequiredFlags    []string `json:"required_flags,omitempty"`
}

// commandCatalogCmd is the desktop discovery endpoint. It uses the installed
// binary's public command tree, including runnable commands that have children.
func (c *cli) commandCatalogCmd() *cobra.Command {
	return &cobra.Command{
		Use:    "command-catalog",
		Hidden: true,
		Args:   cobra.NoArgs,
		RunE: func(cmd *cobra.Command, _ []string) error {
			var entries []catalogEntry
			collectCatalog(cmd.Root(), &entries)
			return c.emitDocument("command-catalog", entries, cliui.Document{Title: "OutBuild command catalog"})
		},
	}
}

func collectCatalog(cmd *cobra.Command, entries *[]catalogEntry) {
	if cmd.Hidden || cmd.Name() == "help" {
		return
	}
	path := cmd.CommandPath()
	var requiredFlags []string
	cmd.NonInheritedFlags().VisitAll(func(flag *pflag.Flag) {
		if annotation := flag.Annotations[cobra.BashCompOneRequiredFlag]; len(annotation) != 0 && annotation[0] == "true" {
			requiredFlags = append(requiredFlags, flag.Name)
		}
	})
	requiresTerminal := false
	switch path {
	case "outbuild agent elevate-key", "outbuild agent rotate-key", "outbuild agent revoke", "outbuild agent activate",
		"outbuild approval approve", "outbuild project delete", "outbuild tui", "outbuild watch", "outbuild mcp",
		"outbuild invocation listen", "outbuild live attach", "outbuild live serve",
		"outbuild runtime worker", "outbuild runtime interactive-serve":
		requiresTerminal = true
	}
	*entries = append(*entries, catalogEntry{
		CommandDocument:  describeCommand(cmd),
		Runnable:         cmd.Runnable(),
		RequiresProject:  classifyProjectScope(cmd) == projectRequired,
		RequiresTerminal: requiresTerminal,
		LocalActorFlag:   cmd.NonInheritedFlags().Lookup("actor") != nil && cmd.HasParent(),
		RequiredFlags:    requiredFlags,
	})
	for _, child := range cmd.Commands() {
		collectCatalog(child, entries)
	}
}

func documentedFlags(command *cobra.Command) []FlagDocument {
	flagsByName := make(map[string]FlagDocument)
	addFlags := func(flagSet *pflag.FlagSet) {
		flagSet.VisitAll(func(flag *pflag.Flag) {
			if flag.Hidden {
				return
			}
			flagsByName[flag.Name] = FlagDocument{
				Name: flag.Name, Shorthand: flag.Shorthand, Usage: flag.Usage,
				Default: flag.DefValue, Type: flag.Value.Type(),
			}
		})
	}
	addFlags(command.NonInheritedFlags())
	addFlags(command.InheritedFlags())
	flags := make([]FlagDocument, 0, len(flagsByName))
	for _, flag := range flagsByName {
		flags = append(flags, flag)
	}
	sort.Slice(flags, func(left, right int) bool {
		return flags[left].Name < flags[right].Name
	})
	return flags
}
