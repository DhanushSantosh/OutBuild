package personalauthority

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"maps"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/identity"
	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/DhanushSantosh/OutBuild/internal/projection"
	"github.com/DhanushSantosh/OutBuild/internal/protocol"
	_ "modernc.org/sqlite"
)

const schema = `
PRAGMA journal_mode=WAL;
PRAGMA synchronous=FULL;
PRAGMA foreign_keys=ON;
PRAGMA busy_timeout=5000;

CREATE TABLE IF NOT EXISTS projects (
    project_id TEXT PRIMARY KEY,
    owner_id TEXT NOT NULL,
    head_sequence INTEGER NOT NULL DEFAULT 0,
    head_hash TEXT NOT NULL DEFAULT '',
    state_json BLOB NOT NULL,
	    updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS events (
    project_id TEXT NOT NULL,
    sequence INTEGER NOT NULL,
    event_id TEXT NOT NULL,
    idempotency_key TEXT NOT NULL,
    intent_hash TEXT NOT NULL,
    event_json BLOB NOT NULL,
    receipt_json BLOB NOT NULL,
	    actor_signature TEXT NOT NULL,
    PRIMARY KEY (project_id, sequence),
    UNIQUE (project_id, event_id),
    UNIQUE (project_id, idempotency_key),
    FOREIGN KEY (project_id) REFERENCES projects(project_id)
);

`

// SchemaVersion is the personal authority database version. It must equal
// projectlifecycle.PersonalAuthoritySchemaVersion.
const SchemaVersion = 3

type Engine struct {
	db     *sql.DB
	signer *controlplane.Signer
	now    func() time.Time
}

func Open(path string, signer *controlplane.Signer) (*Engine, error) {
	if strings.TrimSpace(path) == "" {
		return nil, errors.New("personal authority database path is required")
	}
	if signer == nil {
		return nil, errors.New("personal authority signer is required")
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return nil, err
	}
	db, err := sql.Open("sqlite", path)
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1)
	db.SetMaxIdleConns(1)
	// Fail closed on an older database. Only project reconciliation may
	// rebuild the projection and advance the on-disk schema version.
	// Wait for locks before the first read, as the schema below also does: a
	// daemon being replaced can still hold the database for a moment, and
	// without this the version read fails at once with SQLITE_BUSY.
	if _, err = db.Exec(`PRAGMA busy_timeout=5000`); err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("configure personal authority: %w", err)
	}
	var currentVersion int
	if err = db.QueryRow(`PRAGMA user_version`).Scan(&currentVersion); err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("read personal authority schema version: %w", err)
	}
	if currentVersion != 0 && currentVersion != SchemaVersion {
		_ = db.Close()
		return nil, fmt.Errorf(
			"personal authority schema is version %d, this binary expects %d; run `outbuild project upgrade`",
			currentVersion, SchemaVersion)
	}
	if _, err = db.Exec(schema + projectionSchema); err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("initialize personal authority: %w", err)
	}
	if _, err = db.Exec(fmt.Sprintf("PRAGMA user_version=%d", SchemaVersion)); err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("stamp personal authority schema version: %w", err)
	}
	for _, databaseFile := range []string{path, path + "-wal", path + "-shm"} {
		if chmodErr := os.Chmod(databaseFile, 0o600); chmodErr != nil && !os.IsNotExist(chmodErr) {
			_ = db.Close()
			return nil, fmt.Errorf("secure personal authority database: %w", chmodErr)
		}
	}
	return &Engine{db: db, signer: signer, now: func() time.Time { return time.Now().UTC() }}, nil
}

func (e *Engine) Close() error {
	_, _ = e.db.Exec(`PRAGMA wal_checkpoint(TRUNCATE)`)
	return e.db.Close()
}

func (e *Engine) Healthy(ctx context.Context) error {
	return e.db.PingContext(ctx)
}

func (e *Engine) CreateProject(ctx context.Context, projectID, ownerID string) error {
	if strings.TrimSpace(projectID) == "" || strings.TrimSpace(ownerID) == "" {
		return controlError(controlplane.CodeValidation, "project and owner are required")
	}
	_, err := e.db.ExecContext(ctx, `INSERT INTO projects
		(project_id,owner_id,state_json,updated_at) VALUES (?,?,?,?)
		ON CONFLICT(project_id) DO NOTHING`,
		projectID, ownerID, "{}", e.now().Format(time.RFC3339Nano))
	return err
}

func (e *Engine) Mutate(ctx context.Context, command controlplane.Command) (controlplane.Event, controlplane.Receipt, error) {
	tx, err := e.db.BeginTx(ctx, nil)
	if err != nil {
		return controlplane.Event{}, controlplane.Receipt{}, unavailable(err)
	}
	defer func() { _ = tx.Rollback() }()

	var owner, previousHash string
	var sequence uint64
	if err = tx.QueryRowContext(ctx, `SELECT owner_id,head_sequence,head_hash
			FROM projects WHERE project_id=?`, command.ProjectID).
		Scan(&owner, &sequence, &previousHash); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return controlplane.Event{}, controlplane.Receipt{}, controlError(controlplane.CodeValidation, "project not found")
		}
		return controlplane.Event{}, controlplane.Receipt{}, unavailable(err)
	}
	intentHash, err := command.IntentHash()
	if err != nil {
		return controlplane.Event{}, controlplane.Receipt{}, controlError(controlplane.CodeValidation, err.Error())
	}
	if event, receipt, found, replayErr := replay(ctx, tx, command.ProjectID, command.IdempotencyKey, intentHash); replayErr != nil {
		return event, receipt, replayErr
	} else if found {
		if err = tx.Commit(); err != nil {
			return controlplane.Event{}, controlplane.Receipt{}, unavailable(err)
		}
		return event, receipt, nil
	}
	now := e.now().Truncate(time.Microsecond)
	if err = command.Validate(now); err != nil {
		return controlplane.Event{}, controlplane.Receipt{}, err
	}
	// Payload is decoded before signature verification (not after, as
	// originally ordered) because commandPublicKey needs to inspect it:
	// RequiresElevatedKey classifies the most consequential identity and
	// HUMAN-approval transitions as needing the actor's elevated key
	// instead of its everyday one, and that classification depends on the
	// decoded payload/target state, not just the command type. decodePayload
	// is pure (no side effects), so reordering it ahead of Verify is safe.
	payload, err := model.DecodePayloadValue(command.Type, command.Payload)
	if err != nil {
		return controlplane.Event{}, controlplane.Receipt{}, controlError(controlplane.CodeValidation, err.Error())
	}
	state, err := readProjection(ctx, tx, command.ProjectID, protocol.MutationScope(command.Type, command.Actor, command.EntityID, payload))
	if err != nil {
		return controlplane.Event{}, controlplane.Receipt{}, unavailable(err)
	}
	publicKey, err := commandPublicKey(state, command, payload)
	if err != nil {
		return controlplane.Event{}, controlplane.Receipt{}, err
	}
	if !command.Verify(publicKey) {
		return controlplane.Event{}, controlplane.Receipt{}, controlError(controlplane.CodeIntegrity, "actor command signature is invalid")
	}
	actorKeyFingerprint := identity.Fingerprint(publicKey)
	if command.ExpectedSequence != 0 && command.ExpectedSequence != sequence {
		return controlplane.Event{}, controlplane.Receipt{}, controlError(
			controlplane.CodeStalePrecondition,
			fmt.Sprintf("expected project sequence %d, current sequence is %d", command.ExpectedSequence, sequence),
		)
	}
	if model.SelfRegistration(command.Type) {
		registrationKey, valid := model.RegistrationPublicKey(payload)
		if !valid || registrationKey != command.PublicKey {
			return controlplane.Event{}, controlplane.Receipt{}, controlError(controlplane.CodeIntegrity, "registration payload and command public keys differ")
		}
	}
	if command.Type == "agent.activate" && sequence == 1 && command.Actor == owner && command.EntityID == owner {
		activation, valid := payload.(model.AgentActivated)
		if !valid || activation.Role != model.RoleOwner {
			return controlplane.Event{}, controlplane.Receipt{}, controlError(controlplane.CodeAuthorization, "initial owner activation must assign OWNER")
		}
	} else {
		payload, err = protocol.ValidateTransition(state, command.Actor, command.Type, command.EntityID, payload, now)
		if err != nil {
			return controlplane.Event{}, controlplane.Receipt{}, controlplane.ClassifyValidationError(err)
		}
	}
	normalizedPayload, err := model.EncodePayload(command.Type, payload)
	if err != nil {
		return controlplane.Event{}, controlplane.Receipt{}, controlError(controlplane.CodeValidation, err.Error())
	}
	event := controlplane.Event{
		ProjectID: command.ProjectID, Sequence: sequence + 1,
		ID: fmt.Sprintf("evt-%020d", sequence+1), Time: now, Actor: command.Actor,
		ActorKeyFingerprint: actorKeyFingerprint,
		Type:                command.Type, EntityID: command.EntityID, Payload: normalizedPayload,
		PreviousHash: previousHash, ActorIntentHash: intentHash, IdempotencyKey: command.IdempotencyKey,
	}
	event.Hash, err = controlplane.HashEvent(event)
	if err != nil {
		return controlplane.Event{}, controlplane.Receipt{}, err
	}
	receipt := controlplane.Receipt{
		ProjectID: event.ProjectID, Sequence: event.Sequence, EventID: event.ID,
		EventHash: event.Hash, ActorIntentHash: intentHash, CommittedAt: now,
	}
	if err = e.signer.SignReceipt(&receipt); err != nil {
		return controlplane.Event{}, controlplane.Receipt{}, err
	}
	// ApplyEvent changes map entries. Keep the previous entries so only
	// changed rows are persisted, including additional entities the event
	// touched (for example an approval consumed by a task takeover).
	before := state
	before.Agents = maps.Clone(state.Agents)
	before.Tasks = maps.Clone(state.Tasks)
	before.Messages = maps.Clone(state.Messages)
	before.Approvals = maps.Clone(state.Approvals)
	before.Documents = maps.Clone(state.Documents)
	before.Artifacts = maps.Clone(state.Artifacts)
	before.Providers = maps.Clone(state.Providers)
	before.Grants = maps.Clone(state.Grants)
	for id, task := range before.Tasks {
		task.Offers = append([]model.Offer(nil), task.Offers...)
		before.Tasks[id] = task
	}
	for id, message := range before.Messages {
		message.Recipients = append(message.Recipients[:0:0], message.Recipients...)
		before.Messages[id] = message
	}
	if err = projection.ApplyEvent(&state, model.Event{
		SchemaVersion: model.SchemaVersion, PayloadVersion: 1, ID: event.ID,
		Sequence: event.Sequence, Time: event.Time, Actor: event.Actor, Type: event.Type,
		EntityID: event.EntityID, Data: event.Payload, PreviousHash: event.PreviousHash, Hash: event.Hash,
	}); err != nil {
		return controlplane.Event{}, controlplane.Receipt{}, err
	}
	eventJSON, err := json.Marshal(event)
	if err != nil {
		return controlplane.Event{}, controlplane.Receipt{}, err
	}
	receiptJSON, err := json.Marshal(receipt)
	if err != nil {
		return controlplane.Event{}, controlplane.Receipt{}, err
	}
	if err = writeProjection(ctx, tx, event.ProjectID, before, state); err != nil {
		return controlplane.Event{}, controlplane.Receipt{}, unavailable(err)
	}
	if _, err = tx.ExecContext(ctx, `INSERT INTO events
		(project_id,sequence,event_id,idempotency_key,intent_hash,event_json,receipt_json,actor_signature)
		VALUES (?,?,?,?,?,?,?,?)`,
		event.ProjectID, event.Sequence, event.ID, event.IdempotencyKey, intentHash,
		eventJSON, receiptJSON, command.Signature); err != nil {
		return controlplane.Event{}, controlplane.Receipt{}, unavailable(err)
	}
	if _, err = tx.ExecContext(ctx, `UPDATE projects SET
		head_sequence=?,head_hash=?,updated_at=? WHERE project_id=?`,
		event.Sequence, event.Hash, now.Format(time.RFC3339Nano), event.ProjectID); err != nil {
		return controlplane.Event{}, controlplane.Receipt{}, unavailable(err)
	}
	if err = tx.Commit(); err != nil {
		return controlplane.Event{}, controlplane.Receipt{}, unavailable(err)
	}
	return event, receipt, nil
}

func (e *Engine) Command(ctx context.Context, command controlplane.Command) (controlplane.Event, controlplane.Receipt, error) {
	return e.Mutate(ctx, command)
}

func (e *Engine) State(ctx context.Context, projectID string) (model.State, controlplane.ResultMetadata, error) {
	return e.StateSelection(ctx, projectID, nil, "")
}

func (e *Engine) StateSelection(ctx context.Context, projectID string, kinds []string, id string) (model.State, controlplane.ResultMetadata, error) {
	tx, err := e.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return model.State{}, controlplane.ResultMetadata{}, unavailable(err)
	}
	defer func() { _ = tx.Rollback() }()
	var sequence uint64
	var head string
	if err := tx.QueryRowContext(ctx, `SELECT head_sequence,head_hash FROM projects WHERE project_id=?`,
		projectID).Scan(&sequence, &head); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return model.State{}, controlplane.ResultMetadata{}, controlError(controlplane.CodeValidation, "project not found")
		}
		return model.State{}, controlplane.ResultMetadata{}, unavailable(err)
	}
	keys := make([]protocol.StateKey, 0, len(kinds))
	for _, kind := range kinds {
		keys = append(keys, protocol.StateKey{Kind: kind, ID: id})
	}
	state, err := readProjection(ctx, tx, projectID, keys)
	if err != nil {
		return state, controlplane.ResultMetadata{}, unavailable(err)
	}
	state.Integrity = model.Integrity{
		Verified: true, EventCount: int(sequence), Head: head, SyncState: "personal-authoritative",
	}
	return state, controlplane.ResultMetadata{
		Consistency: "PERSONAL_AUTHORITATIVE", ServerSequence: sequence,
		CacheSequence: sequence, Connectivity: "LOCAL",
	}, nil
}

func (e *Engine) Events(ctx context.Context, projectID string, page controlplane.PageRequest) (controlplane.EventPage, error) {
	limit, err := page.BoundedLimit()
	if err != nil {
		return controlplane.EventPage{}, err
	}
	after, err := controlplane.DecodeCursor(page.Cursor)
	if err != nil {
		return controlplane.EventPage{}, err
	}
	rows, err := e.db.QueryContext(ctx, `SELECT event_json,receipt_json FROM events
		WHERE project_id=? AND sequence>? ORDER BY sequence LIMIT ?`, projectID, after, limit+1)
	if err != nil {
		return controlplane.EventPage{}, unavailable(err)
	}
	defer rows.Close()
	items := make([]controlplane.EventRecord, 0, limit+1)
	pageBytes, byteCut := 0, false
	for rows.Next() {
		var eventJSON, receiptJSON []byte
		if err = rows.Scan(&eventJSON, &receiptJSON); err != nil {
			return controlplane.EventPage{}, unavailable(err)
		}
		if size := len(eventJSON) + len(receiptJSON); len(items) > 0 && len(items) < limit && pageBytes+size > controlplane.MaxPageBytes {
			byteCut = true
			break
		} else {
			pageBytes += size
		}
		var record controlplane.EventRecord
		if err = json.Unmarshal(eventJSON, &record.Event); err != nil {
			return controlplane.EventPage{}, unavailable(err)
		}
		if err = json.Unmarshal(receiptJSON, &record.Receipt); err != nil {
			return controlplane.EventPage{}, unavailable(err)
		}
		items = append(items, record)
	}
	if err = rows.Err(); err != nil {
		return controlplane.EventPage{}, unavailable(err)
	}
	nextCursor := ""
	if len(items) > limit {
		items = items[:limit]
		nextCursor = controlplane.EncodeCursor(items[len(items)-1].Event.Sequence)
	} else if byteCut {
		nextCursor = controlplane.EncodeCursor(items[len(items)-1].Event.Sequence)
	}
	last := after
	if len(items) > 0 {
		last = items[len(items)-1].Event.Sequence
	}
	return controlplane.EventPage{
		Items: items, NextCursor: nextCursor,
		Metadata: controlplane.ResultMetadata{
			Consistency: "PERSONAL_AUTHORITATIVE", ServerSequence: last,
			CacheSequence: last, Connectivity: "LOCAL",
		},
	}, nil
}

func replay(ctx context.Context, tx *sql.Tx, projectID, idempotencyKey, intentHash string) (controlplane.Event, controlplane.Receipt, bool, error) {
	var eventJSON, receiptJSON []byte
	var storedIntent string
	err := tx.QueryRowContext(ctx, `SELECT intent_hash,event_json,receipt_json FROM events
		WHERE project_id=? AND idempotency_key=?`, projectID, idempotencyKey).
		Scan(&storedIntent, &eventJSON, &receiptJSON)
	if errors.Is(err, sql.ErrNoRows) {
		return controlplane.Event{}, controlplane.Receipt{}, false, nil
	}
	if err != nil {
		return controlplane.Event{}, controlplane.Receipt{}, false, unavailable(err)
	}
	if storedIntent != intentHash {
		return controlplane.Event{}, controlplane.Receipt{}, false,
			controlError(controlplane.CodeConflict, "idempotency key was already used for a different command")
	}
	var event controlplane.Event
	var receipt controlplane.Receipt
	if err = json.Unmarshal(eventJSON, &event); err != nil {
		return event, receipt, false, unavailable(err)
	}
	if err = json.Unmarshal(receiptJSON, &receipt); err != nil {
		return event, receipt, false, unavailable(err)
	}
	return event, receipt, true, nil
}

func commandPublicKey(state model.State, command controlplane.Command, payload any) (string, error) {
	if model.SelfRegistration(command.Type) {
		if command.Actor != command.EntityID || command.PublicKey == "" {
			return "", controlError(controlplane.CodeAuthorization, "registration must be self-signed with a public key")
		}
		return command.PublicKey, nil
	}
	agent, found := state.Agents[command.Actor]
	if !found {
		return "", controlError(controlplane.CodeAuthorization, "actor is not registered")
	}
	if agent.ElevatedPublicKey != "" && protocol.RequiresElevatedKey(state, command.Actor, command.Type, command.EntityID, payload) {
		return agent.ElevatedPublicKey, nil
	}
	return agent.PublicKey, nil
}

func controlError(code controlplane.ErrorCode, message string) error {
	return &controlplane.Error{Code: code, Message: message}
}

func unavailable(err error) error {
	var controlErr *controlplane.Error
	if errors.As(err, &controlErr) {
		return err
	}
	return controlError(controlplane.CodeUnavailable, err.Error())
}
