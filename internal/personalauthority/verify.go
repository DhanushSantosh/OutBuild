package personalauthority

import (
	"context"
	"encoding/json"
	"fmt"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
)

// VerifyRange checks the stored history from sequence from through to (to=0
// means the head): sequences are contiguous, each event links to the hash
// of the one before it, each event hash matches its content, and each
// receipt carries this authority's signature.
func (e *Engine) VerifyRange(ctx context.Context, projectID string, from, to uint64) error {
	if from == 0 {
		from = 1
	}
	if to != 0 && to < from {
		return controlError(controlplane.CodeValidation, "invalid verification range")
	}
	previousHash := ""
	if from > 1 {
		var raw []byte
		if err := e.db.QueryRowContext(ctx, `SELECT event_json FROM events WHERE project_id=? AND sequence=?`,
			projectID, from-1).Scan(&raw); err != nil {
			return controlError(controlplane.CodeIntegrity, "verification range predecessor is missing")
		}
		var previous controlplane.Event
		if err := json.Unmarshal(raw, &previous); err != nil {
			return controlError(controlplane.CodeIntegrity, "verification range predecessor is unreadable")
		}
		previousHash = previous.Hash
	}
	query := `SELECT event_json,receipt_json FROM events WHERE project_id=? AND sequence>=?`
	args := []any{projectID, from}
	if to != 0 {
		query += ` AND sequence<=?`
		args = append(args, to)
	}
	rows, err := e.db.QueryContext(ctx, query+` ORDER BY sequence`, args...)
	if err != nil {
		return unavailable(err)
	}
	defer rows.Close()
	expected := from
	publicKey := e.signer.PublicKey()
	for rows.Next() {
		var eventJSON, receiptJSON []byte
		if err = rows.Scan(&eventJSON, &receiptJSON); err != nil {
			return unavailable(err)
		}
		var event controlplane.Event
		var receipt controlplane.Receipt
		if json.Unmarshal(eventJSON, &event) != nil || json.Unmarshal(receiptJSON, &receipt) != nil {
			return controlError(controlplane.CodeIntegrity, fmt.Sprintf("unreadable event at sequence %d", expected))
		}
		if event.Sequence != expected || event.PreviousHash != previousHash {
			return controlError(controlplane.CodeIntegrity, fmt.Sprintf("chain discontinuity at %s", event.ID))
		}
		if !controlplane.VerifyEventHash(event) {
			return controlError(controlplane.CodeIntegrity, fmt.Sprintf("event hash mismatch at %s", event.ID))
		}
		if receipt.EventID != event.ID || receipt.EventHash != event.Hash || !controlplane.VerifyReceipt(receipt, publicKey) {
			return controlError(controlplane.CodeIntegrity, fmt.Sprintf("receipt signature mismatch at %s", event.ID))
		}
		previousHash = event.Hash
		expected++
	}
	if err = rows.Err(); err != nil {
		return unavailable(err)
	}
	return nil
}
