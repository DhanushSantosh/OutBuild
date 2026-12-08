package app

import (
	"strconv"

	"github.com/DhanushSantosh/OutBuild/internal/cliui"
	"github.com/spf13/cobra"
)

func (c *cli) workspaceCmd() *cobra.Command {
	return &cobra.Command{
		Use: "workspace", Short: "Read the project workspace for the selected identity", Args: cobra.NoArgs,
		RunE: func(_ *cobra.Command, _ []string) error {
			view, err := c.svc.Workspace(c.actor)
			if err != nil {
				return err
			}
			return c.emitDocument("workspace", view, cliui.Document{
				Title: "Project workspace",
				Fields: []cliui.Field{
					{Label: "Actor", Value: view.ActingAs.Actor},
					{Label: "Project", Value: view.ActingAs.ProjectRoot},
					{Label: "Connection", Value: view.Integrity.Connectivity},
					{Label: "Active work", Value: strconv.Itoa(len(view.Tasks))},
					{Label: "Open ACTIONs", Value: strconv.Itoa(len(view.OpenActions))},
					{Label: "Pending approvals", Value: strconv.Itoa(len(view.Approvals))},
				},
			})
		},
	}
}
