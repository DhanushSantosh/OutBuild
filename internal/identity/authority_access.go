package identity

import (
	"crypto/rand"
	"encoding/hex"
	"strings"
)

// AuthorityAccessActor is the credential-store account holding the Team
// authority access that join grants gave this machine for one project
// (R1 L8). It is not a principal and holds no signing key.
const AuthorityAccessActor = "__authority_access__"

// AuthorityGrant is one agent's join grant token, which admits this
// machine to its project's Team authority while that agent stays ACTIVE.
type AuthorityGrant struct {
	Agent string `json:"agent"`
	Token string `json:"token"`
	// Attempt identifies the join that stored this entry, so a failed
	// attempt's rollback can't remove a later attempt that used the same
	// grant token.
	Attempt string `json:"attempt,omitempty"`
}

// AuthorityAccess returns the grant access stored for projectID, in the
// order it was added. It is empty when there is none.
func AuthorityAccess(store Store, projectID string) ([]AuthorityGrant, error) {
	credential, err := store.Get(projectID, AuthorityAccessActor)
	if IsMissingCredential(err) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	grants := make([]AuthorityGrant, 0, len(credential.Access))
	for _, grant := range credential.Access {
		if grant.Agent = strings.TrimSpace(grant.Agent); grant.Agent != "" && strings.TrimSpace(grant.Token) != "" {
			grants = append(grants, grant)
		}
	}
	return grants, nil
}

// AddAuthorityAccess stores agent's grant token for projectID, replacing an
// earlier token for the same agent and keeping every other agent's. Several
// agents commonly share one checkout, so one agent's suspension must not
// cut the others off.
//
// Every change to the entry happens under a cross-process lock, so joins
// running at the same time can't drop each other's access. restore undoes
// only this call, for a join that then fails: under the same lock it puts
// back this agent's earlier token, or removes the agent, and only while the
// entry is still the one this attempt stored. Other agents' access, and a
// later join by the same agent, are left alone.
func AddAuthorityAccess(store Store, projectID, agent, token string) (restore func() error, err error) {
	agent, token = strings.TrimSpace(agent), strings.TrimSpace(token)
	attemptBytes := make([]byte, 16)
	if _, err = rand.Read(attemptBytes); err != nil {
		return nil, err
	}
	stored := AuthorityGrant{Agent: agent, Token: token, Attempt: hex.EncodeToString(attemptBytes)}
	var earlier *AuthorityGrant
	err = updateAuthorityAccess(store, projectID, func(grants []AuthorityGrant) []AuthorityGrant {
		next := make([]AuthorityGrant, 0, len(grants)+1)
		for _, grant := range grants {
			if grant.Agent == agent {
				kept := grant
				earlier = &kept
				continue
			}
			next = append(next, grant)
		}
		return append(next, stored)
	})
	if err != nil {
		return nil, err
	}
	return func() error {
		return updateAuthorityAccess(store, projectID, func(grants []AuthorityGrant) []AuthorityGrant {
			next := make([]AuthorityGrant, 0, len(grants))
			for _, grant := range grants {
				if grant != stored {
					next = append(next, grant)
				} else if earlier != nil {
					next = append(next, *earlier)
				}
			}
			return next
		})
	}, nil
}

// updateAuthorityAccess applies change to projectID's stored access while
// holding the cross-process lock for that entry. An empty result removes
// the entry.
func updateAuthorityAccess(store Store, projectID string, change func([]AuthorityGrant) []AuthorityGrant) error {
	unlock, err := LockCredential(projectID, AuthorityAccessActor)
	if err != nil {
		return err
	}
	defer unlock()
	current, err := AuthorityAccess(store, projectID)
	if err != nil {
		return err
	}
	next := change(current)
	if len(next) == 0 {
		if err = store.Delete(projectID, AuthorityAccessActor); IsMissingCredential(err) {
			return nil
		}
		return err
	}
	return store.Put(Credential{ProjectID: projectID, Actor: AuthorityAccessActor, Access: next})
}
