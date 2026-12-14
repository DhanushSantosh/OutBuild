package app

import (
	"fmt"

	"github.com/DhanushSantosh/OutBuild/internal/identity"
	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/DhanushSantosh/OutBuild/internal/store"
)

// reconcileProfiles records the principal type of this project's local
// profiles from project state, and refuses an agent as the primary profile
// (RFC 0051). It only reads state when a profile's type is unknown or the
// actor came from the primary profile.
func (c *cli) reconcileProfiles(cfg store.Config, user *identity.UserConfig) error {
	needsState := c.actorResolution.Source == identity.ActorSourcePrimaryProfile
	for _, profile := range user.Profiles {
		if profile.ProjectID == cfg.ProjectID && profile.PrincipalType == "" {
			needsState = true
		}
	}
	if !needsState || c.svc == nil {
		return nil
	}
	state, err := c.svc.State()
	if err != nil {
		return nil // the command itself reports an unreadable project
	}
	learned := map[string]string{}
	for name, profile := range user.Profiles {
		if profile.ProjectID != cfg.ProjectID || profile.PrincipalType != "" {
			continue
		}
		if principal, ok := state.Agents[profile.Actor]; ok && principal.PrincipalType != "" {
			learned[name] = string(principal.PrincipalType)
		}
	}
	if c.actorResolution.Source == identity.ActorSourcePrimaryProfile {
		if principal, ok := state.Agents[c.actor]; ok && principal.PrincipalType == model.PrincipalAgent {
			learned[c.actorResolution.Profile] = identity.PrincipalTypeAgent
		}
	}
	apply := func(u *identity.UserConfig) bool {
		for name, principalType := range learned {
			if profile, ok := u.Profiles[name]; ok && profile.PrincipalType == "" {
				profile.PrincipalType = principalType
				u.Profiles[name] = profile
			}
		}
		return u.ClearAgentPrimary()
	}
	if apply(user) {
		for _, warning := range user.Warnings {
			fmt.Fprintln(c.err, "warning: "+warning)
		}
		c.actorResolution = identity.ActorResolution{Actor: cfg.Owner, Source: identity.ActorSourceProjectOwner, ProjectID: cfg.ProjectID}
		c.actor = cfg.Owner
	}
	// The profile index is the human's: an agent process applies the
	// correction for this command but never writes it back. Otherwise the
	// write re-reads the file under the config lock.
	if len(learned) == 0 || identity.AgentMarker() != "" {
		return nil
	}
	return identity.UpdateUserConfig(func(u *identity.UserConfig) error {
		apply(u)
		return nil
	})
}

// Install the same signing boundary for terminal, desktop, TUI and MCP.
func (c *cli) configureSigner(cfg store.Config, binding identity.LaunchBinding, command string) {
	marker := identity.AgentMarker()
	if command == "mcp" {
		marker = "MCP"
	}
	state := c.svc.State
	sessionActor := c.actor
	c.svc.CheckSigner = func(actor string, registering model.PrincipalType) error {
		if !binding.Bound() {
			if marker != "" {
				return fmt.Errorf("agent process (%s) requires OUTBUILD_ACTOR and OUTBUILD_PROJECT_ID to write (see outbuild agent env)", marker)
			}
			// Owner provisioning generates a fresh key and rejects existing IDs.
			ownerWrite := actor == cfg.Owner && registering == ""
			provisioning := (command == "register" || command == "tui") && registering != "" && actor != cfg.Owner
			if sessionActor == cfg.Owner && (ownerWrite || provisioning) {
				return nil
			}
			return fmt.Errorf("owner sessions cannot sign as %q. Launch agents with OUTBUILD_ACTOR and OUTBUILD_PROJECT_ID", actor)
		}
		if binding.Project != cfg.ProjectID || actor != binding.Actor {
			return fmt.Errorf("this process is launch-bound to %q in project %s", binding.Actor, binding.Project)
		}
		if registering == model.PrincipalAgent && actor != cfg.Owner {
			return nil
		}
		current, err := state()
		if err != nil {
			return err
		}
		principal, exists := current.Agents[actor]
		if registering != "" || actor == cfg.Owner || !exists || principal.PrincipalType != model.PrincipalAgent || principal.Role == model.RoleOwner {
			return fmt.Errorf("refusing to sign as %q: agent processes sign only as a registered agent identity; use a human terminal for human signatures", actor)
		}
		return nil
	}
	c.svc.CheckDraftWrite = func() error { return c.svc.CheckSigner(sessionActor, "") }
}
