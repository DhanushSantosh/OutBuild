package app

import (
	"fmt"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/cliui"
	"github.com/DhanushSantosh/OutBuild/internal/daemon"
	"github.com/DhanushSantosh/OutBuild/internal/daemonclient"
	"github.com/spf13/cobra"
)

func (c *cli) unlockCmd() *cobra.Command {
	var check bool
	var duration time.Duration
	cmd := &cobra.Command{
		Use: "unlock", Short: "Sign without a Keychain prompt per action for a limited time", Args: cobra.NoArgs,
		RunE: func(cmd *cobra.Command, args []string) error {
			if check {
				status, err := c.svc.SessionStatus(c.actor)
				if err != nil {
					return err
				}
				return c.emitSession(status)
			}
			if duration <= 0 || duration > daemon.MaxSessionUnlock {
				return fmt.Errorf("--for must be between 1s and %s", daemon.MaxSessionUnlock)
			}
			status, err := c.svc.UnlockSession(c.actor, duration)
			if err != nil {
				return err
			}
			return c.emitSession(status)
		},
	}
	cmd.Flags().DurationVar(&duration, "for", daemon.DefaultSessionUnlock, "how long the session stays unlocked (at most 12h)")
	cmd.Flags().BoolVar(&check, "check", false, "report whether a session is unlocked without reading the key")
	return cmd
}

func (c *cli) lockCmd() *cobra.Command {
	return &cobra.Command{
		Use: "lock", Short: "End the signing session so the next signature asks for the Keychain password", Args: cobra.NoArgs,
		RunE: func(cmd *cobra.Command, args []string) error {
			if err := c.svc.LockSession(c.actor); err != nil {
				return err
			}
			return c.emitSession(daemonclient.SessionStatus{Actor: c.actor})
		},
	}
}

func (c *cli) emitSession(status daemonclient.SessionStatus) error {
	if !status.Unlocked {
		return c.emitDocument("profile.session", status, cliui.Document{
			Title: "Signing session locked", Status: cliui.StatusInfo,
			Fields: []cliui.Field{{Label: "Actor", Value: status.Actor}},
			Hint:   "Each signature reads your stored key. Run outbuild profile unlock to sign without a prompt per action.",
		})
	}
	return c.emitDocument("profile.session", status, cliui.Document{
		Title: "Signing session unlocked", Status: cliui.StatusSuccess,
		Fields: []cliui.Field{
			{Label: "Actor", Value: status.Actor},
			{Label: "Until", Value: status.Expires.Local().Format("15:04 Mon 2 Jan")},
		},
		Hint: "The local daemon signs for you until then, or until it stops after 30 minutes without OutBuild activity. Run outbuild profile lock to end it now.",
	})
}
