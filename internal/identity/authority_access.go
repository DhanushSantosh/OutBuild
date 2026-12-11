package identity

import "strings"

// AuthorityAccessActor is the credential-store account holding the Team
// authority access that join grants gave this machine for one project
// (R1 L8). It is not a principal and holds no signing key.
const AuthorityAccessActor = "__authority_access__"

// AuthorityGrant is one agent's join grant token, which admits this
// machine to its project's Team authority while that agent stays ACTIVE.
type AuthorityGrant struct {
	Agent string `json:"agent"`
	Token string `json:"token"`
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
// cut the others off. restore puts back what was stored before, for a join
// that then fails.
func AddAuthorityAccess(store Store, projectID, agent, token string) (restore func() error, err error) {
	previous, err := AuthorityAccess(store, projectID)
	if err != nil {
		return nil, err
	}
	next := make([]AuthorityGrant, 0, len(previous)+1)
	for _, grant := range previous {
		if grant.Agent != agent {
			next = append(next, grant)
		}
	}
	next = append(next, AuthorityGrant{Agent: agent, Token: strings.TrimSpace(token)})
	if err = putAuthorityAccess(store, projectID, next); err != nil {
		return nil, err
	}
	return func() error {
		if len(previous) == 0 {
			err := store.Delete(projectID, AuthorityAccessActor)
			if IsMissingCredential(err) {
				return nil
			}
			return err
		}
		return putAuthorityAccess(store, projectID, previous)
	}, nil
}

func putAuthorityAccess(store Store, projectID string, grants []AuthorityGrant) error {
	return store.Put(Credential{ProjectID: projectID, Actor: AuthorityAccessActor, Access: grants})
}
