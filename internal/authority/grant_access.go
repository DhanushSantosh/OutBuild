package authority

import (
	"context"
	"crypto/sha256"
	"crypto/subtle"
	"database/sql"
	"encoding/hex"
	"strings"

	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/DhanushSantosh/OutBuild/internal/protocol"
)

// Grant access headers (R1 L8). A client that holds a join grant's token
// sends it as the bearer token together with these two headers instead of
// the shared authority token.
const (
	HeaderProject = "OutBuild-Project"
	HeaderAgent   = "OutBuild-Agent"
)

// GrantAdmits reports whether token is the join token of agent's grant in
// projectID, and the grant still admits requests: it is unused and
// unexpired, or it was redeemed and the agent it registered is ACTIVE.
// Suspending or revoking the agent ends that access. Only the token's hash
// is stored, and the comparison is constant-time.
func (e *Engine) GrantAdmits(ctx context.Context, projectID, agent, token string) (bool, error) {
	if projectID == "" || agent == "" || strings.TrimSpace(token) == "" {
		return false, nil
	}
	tx, err := e.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true, Isolation: sql.LevelRepeatableRead})
	if err != nil {
		return false, unavailable(err)
	}
	defer tx.Rollback()
	state, err := loadScopedState(ctx, tx, projectID, []protocol.StateKey{{Kind: "grants", ID: agent}, {Kind: "agents", ID: agent}})
	if err != nil {
		return false, err
	}
	grant, ok := state.Grants[agent]
	if !ok {
		return false, nil
	}
	sum := sha256.Sum256([]byte(token))
	presented := hex.EncodeToString(sum[:])
	if subtle.ConstantTimeCompare([]byte(presented), []byte(grant.SecretHash)) != 1 {
		return false, nil
	}
	if grant.Usable(e.now()) {
		return true, nil
	}
	joined, exists := state.Agents[agent]
	return grant.Status == model.GrantStatusUsed && exists && joined.Status == "ACTIVE", nil
}
