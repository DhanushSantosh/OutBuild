package identity

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"strings"
)

// teamGrantPrefix marks a Team join grant: everything a new machine needs
// to reach the project's authority and redeem one grant (R1 L8). A Personal
// grant is the bare token, since the agent already shares the checkout.
const teamGrantPrefix = "obg1."

// TeamJoinGrant is what the owner hands a new Team agent. Token admits the
// agent to this project's authority only (see authority.GrantAdmits).
type TeamJoinGrant struct {
	AuthorityURL     string `json:"authority_url"`
	ServicePublicKey string `json:"service_public_key"`
	ProjectID        string `json:"project_id"`
	Owner            string `json:"owner"`
	Agent            string `json:"agent"`
	Token            string `json:"token"`
}

// Encode returns the grant as one copyable string.
func (g TeamJoinGrant) Encode() string {
	raw, _ := json.Marshal(g)
	return teamGrantPrefix + base64.RawURLEncoding.EncodeToString(raw)
}

// ParseJoinGrant reads value as a Team grant. ok is false when value is a
// bare Personal token.
func ParseJoinGrant(value string) (grant TeamJoinGrant, ok bool, err error) {
	value = strings.TrimSpace(value)
	if !strings.HasPrefix(value, teamGrantPrefix) {
		return TeamJoinGrant{}, false, nil
	}
	raw, err := base64.RawURLEncoding.DecodeString(strings.TrimPrefix(value, teamGrantPrefix))
	if err == nil {
		err = json.Unmarshal(raw, &grant)
	}
	if err != nil || grant.AuthorityURL == "" || grant.ServicePublicKey == "" ||
		grant.ProjectID == "" || grant.Owner == "" || grant.Agent == "" || grant.Token == "" {
		return TeamJoinGrant{}, true, errors.New("the Team join grant is damaged; ask the owner for a new one")
	}
	return grant, true, nil
}
