package app

import (
	"fmt"

	"github.com/DhanushSantosh/OutBuild/internal/identity"
	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/DhanushSantosh/OutBuild/internal/store"
)

// configureSigner pins governed writes to the selected project and any known
// runtime/session identity. These local bindings prevent accidental signer
// selection. The authority still verifies the key and authorizes each action.
func (c *cli) configureSigner(cfg store.Config, profiles identity.UserConfig, session, host, managedActor, managedProject string, mcp bool) {
	source := c.actorResolution.Source
	if session == "" && managedActor == "" && managedProject == "" && !mcp {
		// An ordinary terminal may intentionally select a human signer.
		// A host label alone only constrains implicit actor selection.
		if host == "" || source == identity.ActorSourceFlag || source == identity.ActorSourceProfileFlag {
			return
		}
	}

	sessionProfile, hasSessionProfile := profiles.Profiles[profiles.ActiveProfileFor(session, cfg.ProjectID)]
	hasSessionProfile = session != "" && hasSessionProfile
	hostProfiles := identity.ProfilesByProjectAndHost(profiles.Profiles, cfg.ProjectID, host)
	resolvedActor := c.actor
	state := c.svc.State
	c.svc.CheckSigner = func(actor string, registering model.PrincipalType) error {
		switch {
		case managedActor != "" || managedProject != "":
			if managedProject != cfg.ProjectID || managedActor != actor {
				return fmt.Errorf("refusing to sign as %q: managed runtime identity must match the actor and project", actor)
			}
		case hasSessionProfile:
			if sessionProfile.ProjectID != cfg.ProjectID || sessionProfile.Actor != actor {
				return fmt.Errorf("refusing to sign as %q: provider session is bound to %q in project %s", actor, sessionProfile.Actor, sessionProfile.ProjectID)
			}
		case host != "" && len(hostProfiles) > 0:
			if len(hostProfiles) != 1 || hostProfiles[0].Actor != actor {
				return fmt.Errorf("refusing to sign as %q: host binding must match a single agent in this project", actor)
			}
		default:
			if registering == model.PrincipalAgent && source == identity.ActorSourceProjectOwner && actor != cfg.Owner {
				// First-time onboarding signs only with the new agent's key.
				return nil
			}
			if actor != resolvedActor || source == identity.ActorSourceProjectOwner || source == identity.ActorSourceActiveProfile {
				return fmt.Errorf("refusing to sign as %q: bind an agent profile for this project or select an agent explicitly", actor)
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
			return fmt.Errorf("refusing to sign as %q: agent sessions require a registered agent identity; use a human terminal for human signatures", actor)
		}
		return nil
	}
}
