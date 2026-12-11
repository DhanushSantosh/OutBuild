package app

import (
	"fmt"
	"strings"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/skills"
	"github.com/spf13/cobra"
)

// skillCmd lists, shows and installs OutBuild's agent skills (RFC 0053).
func (c *cli) skillCmd() *cobra.Command {
	root := &cobra.Command{Use: "skill", Short: "List, show and install OutBuild's agent skills"}
	list := &cobra.Command{Use: "list", Args: cobra.NoArgs, Short: "List OutBuild's agent skills", RunE: func(cmd *cobra.Command, _ []string) error {
		all, err := skills.All()
		if err != nil {
			return err
		}
		rows := make([][]string, len(all))
		for i, skill := range all {
			rows[i] = []string{skill.Name, skill.Version, skill.Description}
		}
		return c.emitTable("skill.list", all, []string{"Name", "Version", "Use when"}, rows)
	}}
	show := &cobra.Command{Use: "show <name>", Args: cobra.ExactArgs(1), Short: "Print one skill's SKILL.md", RunE: func(cmd *cobra.Command, args []string) error {
		skill, err := skills.Get(args[0])
		if err != nil {
			return err
		}
		if c.json {
			return c.emit("skill.show", map[string]any{"name": skill.Name, "version": skill.Version, "description": skill.Description, "content": skill.Content})
		}
		_, err = fmt.Fprint(c.out, skill.Content)
		return err
	}}
	var check bool
	install := &cobra.Command{Use: "install", Args: cobra.NoArgs, Short: "Install or update the skills in this project's .agents/skills and .claude/skills", RunE: func(cmd *cobra.Command, _ []string) error {
		changes, err := skills.Install(c.svc.Store.Root, check)
		if err != nil {
			return err
		}
		if check && skills.Drifted(changes) {
			paths := make([]string, 0, len(changes))
			for _, change := range changes {
				if change.Action != "skipped" {
					paths = append(paths, change.Path)
				}
			}
			return &controlplane.Error{Code: controlplane.CodeValidation, Message: "OutBuild skills are missing or out of date: " + strings.Join(paths, ", ") + "; run `outbuild skill install`"}
		}
		rows := make([][]string, len(changes))
		for i, change := range changes {
			rows[i] = []string{change.Action, change.Path}
		}
		if changes == nil {
			changes = []skills.Change{}
		}
		return c.emitTableFull("skill.install", map[string]any{"changes": changes, "checked": check}, []string{"Action", "Path"}, nil,
			"Every OutBuild skill is already up to date.", rows)
	}}
	install.Flags().BoolVar(&check, "check", false, "report missing or outdated skills without writing; fails when any are")
	root.AddCommand(list, show, install)
	return root
}

// installProjectSkills runs after init or enrollment is recorded. A local
// skill directory must not prevent using the project or joining its Team.
func installProjectSkills(root string) []string {
	if _, err := skills.Install(root, false); err != nil {
		return []string{"could not install OutBuild skills: " + err.Error() + "; run `outbuild skill install`"}
	}
	return nil
}
