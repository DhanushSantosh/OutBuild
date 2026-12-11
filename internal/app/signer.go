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
	if c.actorResolution.Source == identity.ActorSourcePrimaryProfile && apply(user) {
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

// configureSigner refuses signatures an agent process must not make (RFC
// 0051). A launch-bound process signs only as its bound actor, in its bound
// project. An unbound process that carries an agent marker, or serves MCP,
// must name its identity with --actor and never falls through to the
// owner. In both cases the signer must be a registered agent. An ordinary
// terminal is unrestricted here; the authority still verifies every key and
// authorizes every action.
func (c *cli) configureSigner(cfg store.Config, binding identity.LaunchBinding, mcp bool) {
	marker := identity.AgentMarker()
	if mcp && marker == "" {
		marker = "an MCP connection"
	}
	if !binding.Bound() && marker == "" {
		return
	}
	source := c.actorResolution.Source
	resolvedActor := c.actor
	state := c.svc.State
	c.svc.CheckSigner = func(actor string, registering model.PrincipalType) error {
		if binding.Bound() {
			if binding.Project != cfg.ProjectID {
				return fmt.Errorf("refusing to sign as %q: this process is launch-bound to project %s, not %s", actor, binding.Project, cfg.ProjectID)
			}
			if actor != binding.Actor {
				return fmt.Errorf("refusing to sign as %q: this process is launch-bound to %q", actor, binding.Actor)
			}
		} else {
			selfRegistration := registering == model.PrincipalAgent && actor != cfg.Owner && source == identity.ActorSourceProjectOwner
			if !selfRegistration && source != identity.ActorSourceFlag && source != identity.ActorSourceProfileFlag {
				return fmt.Errorf("refusing to sign as %q: this is an agent process (%s), so it must name its own identity; launch it with OUTBUILD_ACTOR (see `outbuild agent env`) or pass --actor", actor, marker)
			}
			if !selfRegistration && actor != resolvedActor {
				return fmt.Errorf("refusing to sign as %q: this command resolved %q", actor, resolvedActor)
			}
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
}
