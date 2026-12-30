package app

import (
	"github.com/DhanushSantosh/OutBuild/internal/cliui"
	"github.com/DhanushSantosh/OutBuild/internal/identity"
	"github.com/spf13/cobra"
)

// profileOwnerCmd manages the owner that new projects use (RFC 0055).
func (c *cli) profileOwnerCmd() *cobra.Command {
	root := &cobra.Command{Use: "owner", Short: "Show or set the owner that new projects use"}

	show := &cobra.Command{Use: "show", Args: cobra.NoArgs, Short: "Show the default owner for new projects", RunE: func(cmd *cobra.Command, args []string) error {
		u, err := identity.LoadUserConfig()
		if err != nil {
			return err
		}
		return c.emitDefaultOwner("profile.owner.show", "Default owner", cliui.StatusInfo, u.DefaultOwner)
	}}

	var id, displayName string
	set := &cobra.Command{Use: "set", Args: cobra.NoArgs, Short: "Set the default owner for new projects", RunE: func(cmd *cobra.Command, args []string) error {
		if err := refuseInAgentProcess("set the default owner"); err != nil {
			return err
		}
		owner, err := identity.NewDefaultOwner(id, displayName)
		if err != nil {
			return err
		}
		if err = identity.UpdateUserConfig(func(u *identity.UserConfig) error {
			u.DefaultOwner = &owner
			return nil
		}); err != nil {
			return err
		}
		return c.emitDefaultOwner("profile.owner.set", "Default owner saved", cliui.StatusSuccess, &owner)
	}}
	set.Flags().StringVar(&id, "id", "", "owner principal ID for new projects")
	set.Flags().StringVar(&displayName, "display-name", "", "name shown for the owner (defaults to the ID)")

	clearOwner := &cobra.Command{Use: "clear", Args: cobra.NoArgs, Short: "Remove the default owner", RunE: func(cmd *cobra.Command, args []string) error {
		if err := refuseInAgentProcess("clear the default owner"); err != nil {
			return err
		}
		if err := identity.UpdateUserConfig(func(u *identity.UserConfig) error {
			u.DefaultOwner = nil
			return nil
		}); err != nil {
			return err
		}
		return c.emitDefaultOwner("profile.owner.clear", "Default owner removed", cliui.StatusSuccess, nil)
	}}

	root.AddCommand(show, set, clearOwner)
	return root
}

func (c *cli) emitDefaultOwner(operation, title string, status cliui.Status, owner *identity.DefaultOwner) error {
	document := cliui.Document{Title: title, Status: status, Hint: "Existing projects keep their owner."}
	if owner == nil {
		document.Fields = []cliui.Field{{Label: "Owner", Value: "not set"}}
		document.Hint = "Set one with outbuild profile owner set --id <id>."
	} else {
		document.Fields = []cliui.Field{{Label: "Owner", Value: owner.ID}, {Label: "Name", Value: owner.DisplayName}}
	}
	return c.emitDocument(operation, map[string]any{"default_owner": owner}, document)
}
