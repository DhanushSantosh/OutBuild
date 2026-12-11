package app

import (
	"errors"
	"fmt"
	"github.com/DhanushSantosh/OutBuild/internal/skills"
	"os"
	"strings"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/cliui"
	"github.com/DhanushSantosh/OutBuild/internal/identity"
	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/DhanushSantosh/OutBuild/internal/runtimeinit"
	"github.com/DhanushSantosh/OutBuild/internal/service"
	"github.com/DhanushSantosh/OutBuild/internal/store"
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
		// A Team grant carries the authority's address and key, so the
		// agent can join from a new machine without the shared authority
		// token (R1 L8). The grant's token admits it to this project only.
		joinValue, hint := token, "Run the line below in the agent's terminal before starting it; then the agent runs `outbuild agent join`."
		if cfg.RuntimeMode == "service" {
			joinValue = identity.TeamJoinGrant{
				AuthorityURL: cfg.AuthorityURL, ServicePublicKey: cfg.ServicePublicKey,
				ProjectID: cfg.ProjectID, Owner: cfg.Owner, Agent: id, Token: token,
			}.Encode()
			hint = "Run the line below in the agent's terminal, in its checkout of the repository, before starting it; then the agent runs `outbuild agent join`. It needs no authority token."
		}
		env := append(identity.LaunchEnvironment(cfg.ProjectID, id), identity.JoinTokenVariable+"="+joinValue)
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
		if joinValue != token {
			result["join_grant"] = joinValue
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
			Hint: hint + " Anyone with this line can join as " + id + " until it is used or expires.",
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
		if grant, team, err := identity.ParseJoinGrant(token); err != nil {
			return err
		} else if team {
			// prepareTeamJoin already connected the checkout.
			token = grant.Token
		}
		event, fresh, err := c.svc.Join(id, display, token)
		// Once the join is confirmed, its access stays even if saving the
		// profile or writing the output fails; the error is still reported.
		var profileErr *service.JoinProfileError
		if err == nil || errors.As(err, &profileErr) {
			c.restoreTeamAccess = nil
		}
		if err != nil {
			return err
		}
		// The agent learns the workflow from the project's skills (RFC 0053).
		// A failure here doesn't undo the join; it is reported.
		var warnings []string
		if _, skillErr := skills.Install(c.svc.Store.Root, false); skillErr != nil {
			warnings = append(warnings, "could not install OutBuild skills: "+skillErr.Error()+"; run `outbuild skill install`")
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
			Hint: "The grant is used up. Keep OUTBUILD_ACTOR and OUTBUILD_PROJECT_ID set for this agent's whole run; the join token can be unset. Next: the outbuild-core-workflow skill, or `outbuild attention`.",
		}, warnings...)
	}}
	cmd.Flags().StringVar(&id, "id", "", "agent ID (default: the launch-bound OUTBUILD_ACTOR)")
	cmd.Flags().StringVar(&token, "token", "", "join token (default: "+identity.JoinTokenVariable+")")
	cmd.Flags().StringVar(&display, "display-name", "", "display name")
	return cmd
}

// prepareTeamJoin runs before `agent join` opens the project. When the join
// token is a Team grant it connects a checkout that has no OutBuild runtime
// yet, and adds the grant's access so the project daemon can reach the
// authority without the shared token (R1 L8). Access already stored for
// other agents in this checkout is kept.
func (c *cli) prepareTeamJoin(cmd *cobra.Command, root string) error {
	value, _ := cmd.Flags().GetString("token")
	if strings.TrimSpace(value) == "" {
		value = os.Getenv(identity.JoinTokenVariable)
	}
	grant, team, err := identity.ParseJoinGrant(value)
	if err != nil || !team {
		return err
	}
	agent, _ := cmd.Flags().GetString("id")
	if agent = strings.TrimSpace(agent); agent == "" {
		agent = strings.TrimSpace(os.Getenv("OUTBUILD_ACTOR"))
	}
	if agent != "" && agent != grant.Agent {
		return fmt.Errorf("agent join: this grant is for %q, not %q", grant.Agent, agent)
	}
	if !initializedProject(root) {
		if _, err = runtimeinit.Connect(root, grant); err != nil {
			return fmt.Errorf("agent join: connect this checkout: %w", err)
		}
	}
	cfg, err := store.Open(root).Config()
	if err != nil {
		return err
	}
	if cfg.ProjectID != grant.ProjectID || cfg.RuntimeMode != "service" {
		return fmt.Errorf("agent join: this grant is for Team project %s, but this checkout is %s project %s", grant.ProjectID, cfg.RuntimeMode, cfg.ProjectID)
	}
	c.restoreTeamAccess, err = identity.AddAuthorityAccess(identity.DefaultStore(), grant.ProjectID, grant.Agent, grant.Token)
	return err
}
