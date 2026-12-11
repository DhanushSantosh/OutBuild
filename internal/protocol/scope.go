package protocol

import (
	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/model"
)

// StateKey names one projection row: an entity of Kind ("agents", "tasks",
// "messages", "approvals", "documents", "artifacts", "providers", "grants")
// with ID, or the project settings when Kind is "settings" and ID is empty.
type StateKey struct {
	Kind string
	ID   string
}

// MutationScope lists every projection row that ValidateTransition and
// projection.ApplyEvent read or write for one command, so an authority can
// load only those rows rather than the whole project (R1 D3). It returns nil
// when the command needs the whole state: claims and takes scan other tasks
// for overlapping leases, takeovers and approvals search approvals, and
// governance reads several principals.
//
// This declaration must change whenever those functions start reading
// another entity for one of these types. The differential tests in both
// authorities (bounded_projection_test.go) fail if it falls behind.
func MutationScope(typ, actor, entityID string, payload any) []StateKey {
	var keys []StateKey
	switch typ {
	case "document.create", "document.update", "document.patch", "document.edit", "document.supersede":
		keys = append(keys, StateKey{"documents", entityID})
		if document, ok := payload.(model.DocumentPayload); ok && document.ReplacementID != "" {
			keys = append(keys, StateKey{"documents", document.ReplacementID})
		}
	case "task.create", "task.start", "task.complete", "task.block", "task.cancel",
		"task.release", "task.renew", "task.review", "task.handoff", "task.handoff.accept":
		keys = append(keys, StateKey{"tasks", entityID}, StateKey{"settings", ""})
		if status, ok := payload.(model.TaskStatus); ok && status.Reviewer != "" {
			keys = append(keys, StateKey{"agents", status.Reviewer})
		}
	case "message.ack", "message.reject", "message.complete":
		keys = append(keys, StateKey{"messages", entityID})
	case "message.post":
		message, ok := payload.(model.MessagePosted)
		if !ok || message.Kind == "CONTRACT" || len(message.To) > controlplane.MaxRecipients {
			return nil
		}
		keys = append(keys, StateKey{"messages", entityID})
		if message.TaskID != "" {
			keys = append(keys, StateKey{"tasks", message.TaskID}, StateKey{"settings", ""})
		}
		for _, recipient := range message.To {
			keys = append(keys, StateKey{"agents", recipient})
		}
	default:
		return nil
	}
	return append(keys, StateKey{"agents", actor})
}
