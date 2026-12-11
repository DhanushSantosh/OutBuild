package personalauthority

import (
	"context"
	"database/sql"
	"encoding/json"
	"fmt"
	"reflect"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/model"
)

const projectionSchema = `
CREATE TABLE IF NOT EXISTS projections (
    project_id TEXT NOT NULL REFERENCES projects(project_id),
    kind TEXT NOT NULL,
    entity_id TEXT NOT NULL,
    body TEXT NOT NULL,
    PRIMARY KEY (project_id, kind, entity_id)
);
`

// MigrateProjectionRows converts verified V2 snapshots into independently
// addressable rows. The event log and project head are never rewritten.
func MigrateProjectionRows(ctx context.Context, db *sql.DB) error {
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	var current int
	if err := tx.QueryRowContext(ctx, "PRAGMA user_version").Scan(&current); err != nil {
		return err
	}
	if current == SchemaVersion {
		return nil
	}
	if current != 2 {
		return fmt.Errorf("expected Personal authority schema 2 before splitting its projection, found %d", current)
	}
	if _, err = tx.ExecContext(ctx, projectionSchema); err != nil {
		return err
	}
	if _, err = tx.ExecContext(ctx, "DELETE FROM projections"); err != nil {
		return err
	}
	for _, kind := range []string{"agents", "tasks", "messages", "approvals", "documents", "artifacts", "providers", "grants"} {
		if _, err = tx.ExecContext(ctx, `INSERT INTO projections (project_id, kind, entity_id, body)
			SELECT p.project_id, ?, entity.key, entity.value FROM projects p,
			json_each(CAST(p.state_json AS TEXT), ?) entity`, kind, "$."+kind); err != nil {
			return err
		}
	}
	if _, err = tx.ExecContext(ctx, `INSERT INTO projections (project_id, kind, entity_id, body)
		SELECT project_id, 'settings', '', json_extract(CAST(state_json AS TEXT), '$.project_settings')
		FROM projects WHERE json_type(CAST(state_json AS TEXT), '$.project_settings') = 'object'`); err != nil {
		return err
	}
	// Leave the column in place for the old snapshot rebuild tooling but do
	// not retain a second copy. The schema version gates older readers.
	if _, err = tx.ExecContext(ctx, `UPDATE projects SET state_json='{}'`); err != nil {
		return err
	}
	if _, err = tx.ExecContext(ctx, fmt.Sprintf("PRAGMA user_version=%d", SchemaVersion)); err != nil {
		return err
	}
	return tx.Commit()
}

type projectionKey struct {
	kind string
	id   string
}

// The bounded paths declare exactly the state the shared validator and
// projector use. Commands with cross-entity rules use the full projection.
func mutationProjection(command controlplane.Command, payload any) []projectionKey {
	var keys []projectionKey
	switch command.Type {
	case "document.create", "document.update", "document.patch", "document.supersede":
		keys = append(keys, projectionKey{"documents", command.EntityID})
		if document, ok := payload.(model.DocumentPayload); ok && document.ReplacementID != "" {
			keys = append(keys, projectionKey{"documents", document.ReplacementID})
		}
	case "task.create", "task.start", "task.complete", "task.block", "task.cancel",
		"task.release", "task.renew", "task.review", "task.handoff", "task.handoff.accept":
		keys = append(keys, projectionKey{"tasks", command.EntityID}, projectionKey{"settings", ""})
		if status, ok := payload.(model.TaskStatus); ok && status.Reviewer != "" {
			keys = append(keys, projectionKey{"agents", status.Reviewer})
		}
	case "message.ack", "message.reject", "message.complete":
		keys = append(keys, projectionKey{"messages", command.EntityID})
	case "message.post":
		message, ok := payload.(model.MessagePosted)
		if !ok || message.Kind == "CONTRACT" || len(message.To) > controlplane.MaxRecipients {
			return nil
		}
		keys = append(keys, projectionKey{"messages", command.EntityID})
		if message.TaskID != "" {
			keys = append(keys, projectionKey{"tasks", message.TaskID}, projectionKey{"settings", ""})
		}
		for _, recipient := range message.To {
			keys = append(keys, projectionKey{"agents", recipient})
		}
	default:
		return nil
	}
	return append(keys, projectionKey{"agents", command.Actor})
}

func readProjection(ctx context.Context, tx *sql.Tx, projectID string, keys []projectionKey) (model.State, error) {
	state := model.EmptyState()
	query := "SELECT kind, entity_id, body FROM projections WHERE project_id=?"
	args := []any{projectID}
	if len(keys) > 0 {
		query += " AND ("
		for i, key := range keys {
			if i > 0 {
				query += " OR "
			}
			if key.id == "" {
				query += "kind=?"
				args = append(args, key.kind)
			} else {
				query += "(kind=? AND entity_id=?)"
				args = append(args, key.kind, key.id)
			}
		}
		query += ")"
	}
	rows, err := tx.QueryContext(ctx, query, args...)
	if err != nil {
		return state, err
	}
	defer rows.Close()
	for rows.Next() {
		var kind, id string
		var data []byte
		if err := rows.Scan(&kind, &id, &data); err != nil {
			return state, err
		}
		switch kind {
		case "agents":
			err = decodeRow(state.Agents, id, data)
		case "tasks":
			err = decodeRow(state.Tasks, id, data)
		case "messages":
			err = decodeRow(state.Messages, id, data)
		case "approvals":
			err = decodeRow(state.Approvals, id, data)
		case "documents":
			err = decodeRow(state.Documents, id, data)
		case "artifacts":
			err = decodeRow(state.Artifacts, id, data)
		case "providers":
			err = decodeRow(state.Providers, id, data)
		case "grants":
			err = decodeRow(state.Grants, id, data)
		case "settings":
			err = json.Unmarshal(data, &state.ProjectSettings)
		default:
			return state, fmt.Errorf("unknown Personal authority projection kind %q", kind)
		}
		if err != nil {
			return state, err
		}
	}
	return state, rows.Err()
}

func decodeRow[T any](values map[string]T, id string, data []byte) error {
	var value T
	if err := json.Unmarshal(data, &value); err != nil {
		return err
	}
	values[id] = value
	return nil
}

func writeProjection(ctx context.Context, tx *sql.Tx, projectID string, before, after model.State) error {
	for _, save := range []func() error{
		func() error { return updateRows(ctx, tx, projectID, "agents", before.Agents, after.Agents) },
		func() error { return updateRows(ctx, tx, projectID, "tasks", before.Tasks, after.Tasks) },
		func() error { return updateRows(ctx, tx, projectID, "messages", before.Messages, after.Messages) },
		func() error { return updateRows(ctx, tx, projectID, "approvals", before.Approvals, after.Approvals) },
		func() error { return updateRows(ctx, tx, projectID, "documents", before.Documents, after.Documents) },
		func() error { return updateRows(ctx, tx, projectID, "artifacts", before.Artifacts, after.Artifacts) },
		func() error { return updateRows(ctx, tx, projectID, "providers", before.Providers, after.Providers) },
		func() error { return updateRows(ctx, tx, projectID, "grants", before.Grants, after.Grants) },
	} {
		if err := save(); err != nil {
			return err
		}
	}
	if before.ProjectSettings != after.ProjectSettings {
		return putRow(ctx, tx, projectID, "settings", "", after.ProjectSettings)
	}
	return nil
}

func updateRows[T any](ctx context.Context, tx *sql.Tx, projectID, kind string, before, after map[string]T) error {
	for id, value := range after {
		if old, ok := before[id]; ok && reflect.DeepEqual(old, value) {
			continue
		}
		if err := putRow(ctx, tx, projectID, kind, id, value); err != nil {
			return err
		}
	}
	for id := range before {
		if _, ok := after[id]; !ok {
			if _, err := tx.ExecContext(ctx, "DELETE FROM projections WHERE project_id=? AND kind=? AND entity_id=?", projectID, kind, id); err != nil {
				return err
			}
		}
	}
	return nil
}

func putRow(ctx context.Context, tx *sql.Tx, projectID, kind, id string, value any) error {
	body, err := json.Marshal(value)
	if err != nil {
		return err
	}
	_, err = tx.ExecContext(ctx, `INSERT INTO projections(project_id, kind, entity_id, body)
		VALUES (?, ?, ?, ?) ON CONFLICT(project_id, kind, entity_id)
		DO UPDATE SET body=excluded.body`, projectID, kind, id, string(body))
	return err
}
