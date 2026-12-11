package app

import (
	"fmt"
	"os"
	"strings"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/cliui"
	"github.com/DhanushSantosh/OutBuild/internal/identity"
	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/DhanushSantosh/OutBuild/internal/service"
	"github.com/spf13/cobra"
)

// agentGrantCmd issues or withdraws an RFC 0052 join grant. The token it
// prints is the only copy; the log keeps its hash.
func (c *cli) agentGrantCmd() *cobra.Command {
	var id, role string
	var scopes []string
	var expires time.Duration
	var revoke bool
	cmd := &cobra.Command{Use: "grant", Args: cobra.NoArgs, Short: "Invite a new agent to join with a fixed role and scope (single use, expires)", RunE: func(cmd *cobra.Command, args []string) error {
		id = strings.TrimSpace(id)
		if revoke {
			event, err := c.svc.Execute(c.actor, "agent.grant-revoke", id, model.AgentGrantRevoked{})
			if err != nil {
				return err
			}
			return c.emitDocument("agent.grant-revoke", event, cliui.Document{
				Title: "Grant withdrawn", Status: cliui.StatusSuccess,
				Fields: []cliui.Field{{Label: "Agent", Value: id}, {Label: "Withdrawn by", Value: c.actor}, {Label: "Sequence", Value: fmt.Sprint(event.Sequence)}},
			})
		}
		if strings.TrimSpace(role) == "" {
			return fmt.Errorf("agent grant: --role is required")
		}
		cfg, err := c.svc.Store.Config()
		if err != nil {
			return err
		}
		event, token, err := c.svc.Grant(c.actor, id, model.Role(role), scopes, expires)
		if err != nil {
			return err
		}
		env := append(identity.LaunchEnvironment(cfg.ProjectID, id), identity.JoinTokenVariable+"="+token)
		expiresAt := time.Now().Add(expires).UTC()
		if state, stateErr := c.svc.State(); stateErr == nil {
			if grant, ok := state.Grants[id]; ok {
				expiresAt = grant.ExpiresAt
			}
		}
		result := map[string]any{
			"event": event, "agent_id": id, "role": strings.TrimSpace(role), "scopes": scopes,
			"expires_at": expiresAt, "token": token, "env": env,
		}
		if c.json {
			return c.emit("agent.grant", result)
		}
		launch := "export " + strings.Join(env, " ")
		if err := c.emitDocument("agent.grant", result, cliui.Document{
			Title: "Grant issued · single use", Status: cliui.StatusSuccess,
			Fields: []cliui.Field{
				{Label: "Agent", Value: id},
				{Label: "Role", Value: strings.TrimSpace(role)},
				{Label: "Scope", Value: strings.Join(scopes, ", ")},
				{Label: "Expires", Value: expiresAt.Local().Format(time.RFC1123)},
				{Label: "Issued by", Value: c.actor},
			},
			Hint: "Run the line below in the agent's terminal before starting it; then the agent runs `outbuild agent join`. Anyone with this line can join as " + id + " until it is used or expires.",
		}); err != nil {
			return err
		}
		_, err = fmt.Fprintln(c.out, launch)
		return err
	}}
	cmd.Flags().StringVar(&id, "id", "", "the new agent's ID, <provider> or <provider>-<suffix>")
	_ = cmd.MarkFlagRequired("id")
	cmd.Flags().StringVar(&role, "role", "", "role the agent joins with (any label except OWNER and ORCHESTRATOR)")
	cmd.Flags().StringSliceVar(&scopes, "scope", nil, "scope (repeatable or comma-separated)")
	cmd.Flags().DurationVar(&expires, "expires", service.DefaultGrantLifetime, "how long the grant stays usable (at most 24h)")
	cmd.Flags().BoolVar(&revoke, "revoke", false, "withdraw the unused grant for --id instead")
	return cmd
}

// agentJoinCmd redeems a join grant as the agent itself.
func (c *cli) agentJoinCmd() *cobra.Command {
	var id, token, display string
	cmd := &cobra.Command{Use: "join", Args: cobra.NoArgs, Short: "Join the project as a new agent by redeeming the owner's grant", RunE: func(cmd *cobra.Command, args []string) error {
		id = strings.TrimSpace(id)
		if id == "" {
			switch c.actorResolution.Source {
			case identity.ActorSourceLaunchBinding, identity.ActorSourceFlag:
				id = c.actor
			default:
				return fmt.Errorf("agent join: name the agent with --id, or run the launch line `outbuild agent grant` printed")
			}
		}
		if token == "" {
			token = os.Getenv(identity.JoinTokenVariable)
		}
		event, fresh, err := c.svc.Join(id, display, token)
		if err != nil {
			return err
		}
		state, _ := c.svc.State()
		joined := state.Agents[id]
		title := "Joined · ACTIVE"
		var result any = event
		if !fresh {
			// An earlier attempt committed before it could report back.
			title = "Already joined · " + joined.Status
			result = map[string]any{"already_joined": true, "agent": joined}
		}
		return c.emitDocument("agent.join", result, cliui.Document{
			Title: title, Status: cliui.StatusSuccess,
			Fields: []cliui.Field{
				{Label: "Agent", Value: id},
				{Label: "Role", Value: string(joined.Role)},
				{Label: "Scope", Value: strings.Join(joined.Scopes, ", ")},
				{Label: "Key", Value: joined.KeyFingerprint},
				{Label: "Sequence", Value: fmt.Sprint(event.Sequence)},
			},
			Hint: "The grant is used up. Keep OUTBUILD_ACTOR and OUTBUILD_PROJECT_ID set for this agent's whole run; the join token can be unset.",
		})
	}}
	cmd.Flags().StringVar(&id, "id", "", "agent ID (default: the launch-bound OUTBUILD_ACTOR)")
	cmd.Flags().StringVar(&token, "token", "", "join token (default: "+identity.JoinTokenVariable+")")
	cmd.Flags().StringVar(&display, "display-name", "", "display name")
	return cmd
}
