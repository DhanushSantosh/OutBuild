package app

import (
	"errors"
	"fmt"

	"github.com/DhanushSantosh/OutBuild/internal/cliui"
	"github.com/DhanushSantosh/OutBuild/internal/identity"
	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/spf13/cobra"
)

func (c *cli) protectCmd() *cobra.Command {
	var check bool
	cmd := &cobra.Command{
		Use: "protect", Short: "Require your macOS Keychain password to read your own signing key", Args: cobra.NoArgs,
		RunE: func(cmd *cobra.Command, args []string) error {
			if !check {
				// Agents sign unattended. Locking an agent's key would make
				// every one of its writes wait for a person at the Mac.
				state, err := c.svc.State()
				if err != nil {
					return err
				}
				if principal, ok := state.Agents[c.actor]; !ok || principal.PrincipalType != model.PrincipalHuman {
					return fmt.Errorf("only a person's signing key can be protected; %q signs unattended", c.actor)
				}
				if c.nonInteractive {
					return errors.New("run profile protect interactively to authorize the Keychain change")
				}
				if err := c.svc.CheckSigner(c.actor, ""); err != nil {
					return err
				}
			}
			protected, err := identity.ProtectSigningKey(c.svc.Store.Credentials, c.actorResolution.ProjectID, c.actor, !check)
			if err != nil {
				return err
			}
			if !protected {
				return fmt.Errorf("signing key for %q permits access without a Keychain password. Run outbuild profile protect in that identity's session", c.actor)
			}
			return c.emitDocument("profile.protect", map[string]any{"actor": c.actor, "project_id": c.actorResolution.ProjectID, "protected": true}, cliui.Document{
				Title: "Keychain password required", Status: cliui.StatusSuccess,
				Fields: []cliui.Field{{Label: "Actor", Value: c.actor}, {Label: "Project", Value: c.actorResolution.ProjectID}},
				Hint:   "Approve only expected signing requests. Choose Allow once. Never select Always Allow.",
			})
		},
	}
	cmd.Flags().BoolVar(&check, "check", false, "inspect access without reading the key or changing permissions")
	return cmd
}
