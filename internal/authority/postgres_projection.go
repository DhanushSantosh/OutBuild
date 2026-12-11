package authority

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"reflect"

	"github.com/DhanushSantosh/OutBuild/internal/identity"
	"github.com/DhanushSantosh/OutBuild/internal/model"
)

// Postgres projection state: rebuilding model.State from the per-table
// projection rows (loadState / loadProjection) and writing State deltas
// back (persist*Changes). Split out of postgres.go.

// cloneState deep-copies state. An error is returned, never a partial
// copy: the diff against a partial "before" would rewrite every row (R1 D8).
func cloneState(state model.State) (model.State, error) {
	raw, err := json.Marshal(state)
	if err != nil {
		return model.State{}, fmt.Errorf("copy project state: %w", err)
	}
	var clone model.State
	if err = json.Unmarshal(raw, &clone); err != nil {
		return model.State{}, fmt.Errorf("copy project state: %w", err)
	}
	return clone, nil
}

func loadState(ctx context.Context, tx *sql.Tx, projectID string) (model.State, error) {
	state := model.EmptyState()
	loaders := []func() error{
		func() error {
			return loadProjection(ctx, tx, "agents", "agent_id", projectID, func(id string, raw []byte) error {
				var v model.Agent
				if err := json.Unmarshal(raw, &v); err != nil {
					return err
				}
				state.Agents[id] = v
				return nil
			})
		},
		func() error {
			return loadProjection(ctx, tx, "tasks", "task_id", projectID, func(id string, raw []byte) error {
				var v model.Task
				if err := json.Unmarshal(raw, &v); err != nil {
					return err
				}
				state.Tasks[id] = v
				return nil
			})
		},
		func() error {
			return loadProjection(ctx, tx, "messages", "message_id", projectID, func(id string, raw []byte) error {
				var v model.Message
				if err := json.Unmarshal(raw, &v); err != nil {
					return err
				}
				state.Messages[id] = v
				return nil
			})
		},
		func() error {
			return loadProjection(ctx, tx, "approvals", "approval_id", projectID, func(id string, raw []byte) error {
				var v model.Approval
				if err := json.Unmarshal(raw, &v); err != nil {
					return err
				}
				state.Approvals[id] = v
				return nil
			})
		},
		func() error {
			return loadProjection(ctx, tx, "documents", "document_id", projectID, func(id string, raw []byte) error {
				var v model.Document
				if err := json.Unmarshal(raw, &v); err != nil {
					return err
				}
				state.Documents[id] = v
				return nil
			})
		},
		func() error {
			return loadProjection(ctx, tx, "artifacts", "sha256", projectID, func(id string, raw []byte) error {
				var v model.Artifact
				if err := json.Unmarshal(raw, &v); err != nil {
					return err
				}
				state.Artifacts[id] = v
				return nil
			})
		},
		func() error {
			return loadProjection(ctx, tx, "providers", "provider_name", projectID, func(id string, raw []byte) error {
				var v model.Provider
				if err := json.Unmarshal(raw, &v); err != nil {
					return err
				}
				state.Providers[id] = v
				return nil
			})
		},
		func() error {
			return loadProjection(ctx, tx, "grants", "agent_id", projectID, func(id string, raw []byte) error {
				var v model.Grant
				if err := json.Unmarshal(raw, &v); err != nil {
					return err
				}
				state.Grants[id] = v
				return nil
			})
		},
	}
	for _, load := range loaders {
		if err := load(); err != nil {
			return state, unavailable(err)
		}
	}
	var settingsRaw []byte
	err := tx.QueryRowContext(ctx, "SELECT state FROM project_settings WHERE project_id=$1", projectID).Scan(&settingsRaw)
	if err == nil {
		if err = json.Unmarshal(settingsRaw, &state.ProjectSettings); err != nil {
			return state, unavailable(err)
		}
	} else if !errors.Is(err, sql.ErrNoRows) {
		return state, unavailable(err)
	}
	return state, nil
}

func loadProjection(ctx context.Context, tx *sql.Tx, table, idColumn, projectID string, accept func(string, []byte) error) error {
	allowed := map[string]bool{
		"agents.agent_id": true, "tasks.task_id": true, "messages.message_id": true,
		"approvals.approval_id": true,
		"documents.document_id": true, "artifacts.sha256": true,
		"providers.provider_name": true,
		"grants.agent_id":         true,
	}
	if !allowed[table+"."+idColumn] {
		return errors.New("invalid projection query")
	}
	rows, err := tx.QueryContext(ctx, fmt.Sprintf("SELECT %s, state FROM %s WHERE project_id=$1", idColumn, table), projectID)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var id string
		var raw []byte
		if err = rows.Scan(&id, &raw); err != nil {
			return err
		}
		if err = accept(id, raw); err != nil {
			return err
		}
	}
	return rows.Err()
}

func persistProjectionChanges(ctx context.Context, tx *sql.Tx, projectID string, sequence uint64, before, after model.State) error {
	if !reflect.DeepEqual(before.ProjectSettings, after.ProjectSettings) {
		raw, err := json.Marshal(after.ProjectSettings)
		if err != nil {
			return err
		}
		if _, err = tx.ExecContext(ctx, `INSERT INTO project_settings (project_id,state,updated_sequence)
			VALUES ($1,$2,$3) ON CONFLICT (project_id) DO UPDATE SET
			state=EXCLUDED.state,updated_sequence=EXCLUDED.updated_sequence`, projectID, raw, sequence); err != nil {
			return err
		}
	}
	for id, value := range after.Agents {
		if reflect.DeepEqual(before.Agents[id], value) {
			continue
		}
		if err := upsertAgent(ctx, tx, projectID, sequence, value); err != nil {
			return err
		}
	}
	for id := range before.Agents {
		if _, exists := after.Agents[id]; exists {
			continue
		}
		if _, err := tx.ExecContext(ctx, `DELETE FROM agents WHERE project_id=$1 AND agent_id=$2`, projectID, id); err != nil {
			return err
		}
	}
	for id, value := range after.Tasks {
		if reflect.DeepEqual(before.Tasks[id], value) {
			continue
		}
		if err := upsertTask(ctx, tx, projectID, sequence, value); err != nil {
			return err
		}
	}
	if err := persistSimpleChanges(ctx, tx, projectID, sequence, "messages", "message_id", before.Messages, after.Messages); err != nil {
		return err
	}
	if err := persistSimpleChanges(ctx, tx, projectID, sequence, "approvals", "approval_id", before.Approvals, after.Approvals); err != nil {
		return err
	}
	if err := persistSimpleChanges(ctx, tx, projectID, sequence, "documents", "document_id", before.Documents, after.Documents); err != nil {
		return err
	}
	if err := persistSimpleChanges(ctx, tx, projectID, sequence, "artifacts", "sha256", before.Artifacts, after.Artifacts); err != nil {
		return err
	}
	if err := persistSimpleChanges(ctx, tx, projectID, sequence, "providers", "provider_name", before.Providers, after.Providers); err != nil {
		return err
	}
	return persistSimpleChanges(ctx, tx, projectID, sequence, "grants", "agent_id", before.Grants, after.Grants)
}

func upsertAgent(ctx context.Context, tx *sql.Tx, projectID string, sequence uint64, agent model.Agent) error {
	raw, err := json.Marshal(agent)
	if err != nil {
		return err
	}
	_, err = tx.ExecContext(ctx, `INSERT INTO agents (project_id,agent_id,state,updated_sequence) VALUES ($1,$2,$3,$4)
		ON CONFLICT (project_id,agent_id) DO UPDATE SET state=EXCLUDED.state,updated_sequence=EXCLUDED.updated_sequence`,
		projectID, agent.ID, raw, sequence)
	if err != nil {
		return err
	}
	if agent.PublicKey != "" {
		_, err = tx.ExecContext(ctx, `INSERT INTO actor_keys (project_id,actor_id,fingerprint,public_key,valid_from_sequence)
			VALUES ($1,$2,$3,$4,$5) ON CONFLICT DO NOTHING`,
			projectID, agent.ID, identity.Fingerprint(agent.PublicKey), agent.PublicKey, sequence)
	}
	return err
}

func upsertTask(ctx context.Context, tx *sql.Tx, projectID string, sequence uint64, task model.Task) error {
	raw, err := json.Marshal(task)
	if err != nil {
		return err
	}
	_, err = tx.ExecContext(ctx, `INSERT INTO tasks
		(project_id,task_id,status,owner_id,worktree,lease_until,archived,state,updated_sequence)
		VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9)
		ON CONFLICT (project_id,task_id) DO UPDATE SET status=EXCLUDED.status,owner_id=EXCLUDED.owner_id,
		worktree=EXCLUDED.worktree,lease_until=EXCLUDED.lease_until,archived=EXCLUDED.archived,
		state=EXCLUDED.state,updated_sequence=EXCLUDED.updated_sequence`,
		projectID, task.ID, task.Status, task.Owner, task.Worktree, nullableTime(task.LeaseUntil), task.Archived, raw, sequence)
	if err != nil {
		return err
	}
	active := !task.Archived && task.Status != "COMPLETED" && task.Status != "CANCELLED"
	if _, err = tx.ExecContext(ctx, `UPDATE task_resources SET active=$3 WHERE project_id=$1 AND task_id=$2`,
		projectID, task.ID, active); err != nil {
		return err
	}
	for _, resource := range task.Resources {
		if _, err = tx.ExecContext(ctx, `INSERT INTO task_resources (project_id,task_id,resource,active)
			VALUES ($1,$2,$3,$4) ON CONFLICT (project_id,task_id,resource) DO UPDATE SET active=EXCLUDED.active`,
			projectID, task.ID, resource, active); err != nil {
			return err
		}
	}
	return nil
}

func persistSimpleChanges[V any](ctx context.Context, tx *sql.Tx, projectID string, sequence uint64, table, idColumn string, before, after map[string]V) error {
	allowed := map[string]bool{
		"messages.message_id": true, "approvals.approval_id": true,
		"documents.document_id":   true,
		"artifacts.sha256":        true,
		"providers.provider_name": true, "grants.agent_id": true,
	}
	if !allowed[table+"."+idColumn] {
		return errors.New("invalid projection update")
	}
	for id, value := range after {
		if reflect.DeepEqual(before[id], value) {
			continue
		}
		raw, err := json.Marshal(value)
		if err != nil {
			return err
		}
		query := fmt.Sprintf(`INSERT INTO %s (project_id,%s,state,updated_sequence) VALUES ($1,$2,$3,$4)
			ON CONFLICT (project_id,%s) DO UPDATE SET state=EXCLUDED.state,updated_sequence=EXCLUDED.updated_sequence`,
			table, idColumn, idColumn)
		if table == "messages" {
			message := any(value).(model.Message)
			query = `INSERT INTO messages (project_id,message_id,kind,sender_id,status,task_id,state,updated_sequence)
				VALUES ($1,$2,$3,$4,$5,$6,$7,$8) ON CONFLICT (project_id,message_id) DO UPDATE SET
				kind=EXCLUDED.kind,sender_id=EXCLUDED.sender_id,status=EXCLUDED.status,task_id=EXCLUDED.task_id,
				state=EXCLUDED.state,updated_sequence=EXCLUDED.updated_sequence`
			if _, err := tx.ExecContext(ctx, query, projectID, id, message.Kind, message.From, message.Status, message.TaskID, raw, sequence); err != nil {
				return err
			}
			for _, recipient := range message.Recipients {
				if _, err := tx.ExecContext(ctx, `INSERT INTO message_recipients
					(project_id,message_id,principal_id,status,responded_at) VALUES ($1,$2,$3,$4,$5)
					ON CONFLICT (project_id,message_id,principal_id) DO UPDATE SET status=EXCLUDED.status,responded_at=EXCLUDED.responded_at`,
					projectID, id, recipient.Principal, recipient.Status, recipient.At); err != nil {
					return err
				}
			}
			continue
		}
		if table == "approvals" {
			approval := any(value).(model.Approval)
			query = `INSERT INTO approvals (project_id,approval_id,action,status,state,updated_sequence)
				VALUES ($1,$2,$3,$4,$5,$6) ON CONFLICT (project_id,approval_id) DO UPDATE SET
				action=EXCLUDED.action,status=EXCLUDED.status,state=EXCLUDED.state,updated_sequence=EXCLUDED.updated_sequence`
			if _, err := tx.ExecContext(ctx, query, projectID, id, approval.Action, approval.Status, raw, sequence); err != nil {
				return err
			}
			continue
		}
		if table == "documents" {
			document := any(value).(model.Document)
			query = `INSERT INTO documents (project_id,document_id,status,state,updated_sequence)
				VALUES ($1,$2,$3,$4,$5) ON CONFLICT (project_id,document_id) DO UPDATE SET
				status=EXCLUDED.status,state=EXCLUDED.state,updated_sequence=EXCLUDED.updated_sequence`
			if _, err := tx.ExecContext(ctx, query, projectID, id, document.Status, raw, sequence); err != nil {
				return err
			}
			continue
		}
		if _, err := tx.ExecContext(ctx, query, projectID, id, raw, sequence); err != nil {
			return err
		}
	}
	return nil
}
