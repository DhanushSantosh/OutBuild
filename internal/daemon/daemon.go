package daemon

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/DhanushSantosh/OutBuild/internal/remote"
)

const (
	maxLocalBodyBytes = controlplane.MaxCommandBytes + 16*1024
	syncPageSize      = controlplane.MaxPageSize
	syncTimeout       = 10 * time.Second
)

type Daemon struct {
	// history answers state, event, and verification reads. In Team mode it
	// is the local cache; in Personal mode it is the authority itself.
	history historyStore
	// cache is the Team-mode mirror that commands and sync write into. It
	// is nil in Personal mode, where there is nothing to mirror.
	cache                cacheStore
	remote               authorityClient
	syncMu               sync.Mutex
	syncing              map[string]*syncState
	personal             bool
	shutdown             func()
	runtimeMode          string
	projectID            string
	projectRoot          string
	productVersion       string
	buildID              string
	projectFormatVersion int
	cacheSchemaVersion   int
	draftSchemaVersion   int
	draftStorage         draftStore
	sessions             signingSessions
}

type authorityClient interface {
	Command(context.Context, controlplane.Command) (controlplane.Event, controlplane.Receipt, error)
	Events(context.Context, string, controlplane.PageRequest) (controlplane.EventPage, error)
}

type draftStore interface {
	SaveDraft(context.Context, controlplane.Draft) error
	Drafts(context.Context, string, int) ([]controlplane.Draft, error)
	DeleteDraft(ctx context.Context, projectID, draftID string) error
}

type historyStore interface {
	VerifyRange(ctx context.Context, projectID string, from, to uint64) error
	State(ctx context.Context, projectID string) (model.State, controlplane.ResultMetadata, error)
	Events(ctx context.Context, projectID string, page controlplane.PageRequest) (controlplane.EventPage, error)
}

type cacheStore interface {
	historyStore
	Apply(ctx context.Context, event controlplane.Event, receipt controlplane.Receipt) error
}

// personalAuthority is the Personal engine: it commits commands and answers
// reads from the same signed history.
type personalAuthority interface {
	authorityClient
	historyStore
}

type syncState struct {
	done chan struct{}
	err  error
}

func New(cache cacheStore, client authorityClient) (*Daemon, error) {
	if cache == nil || client == nil {
		return nil, errors.New("cache and authority client are required")
	}
	return &Daemon{
		history: cache, cache: cache, remote: client, syncing: map[string]*syncState{},
	}, nil
}

// NewPersonal serves a Personal project straight from its authority, with
// no cache in between (R1 D3).
func NewPersonal(authority personalAuthority) (*Daemon, error) {
	if authority == nil {
		return nil, errors.New("personal authority is required")
	}
	return &Daemon{
		history: authority, remote: authority, personal: true, syncing: map[string]*syncState{},
	}, nil
}

func (d *Daemon) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /health/live", func(w http.ResponseWriter, _ *http.Request) {
		payload := map[string]any{
			"status": "live", "runtime_mode": d.runtimeMode, "project_id": d.projectID,
			"protocol_version": controlplane.LocalDaemonProtocolVersion,
			"product_version":  d.productVersion, "build_id": d.buildID,
			"project_format_version": d.projectFormatVersion,
			"cache_schema_version":   d.cacheSchemaVersion,
			"draft_schema_version":   d.draftSchemaVersion,
		}
		if d.projectRoot != "" {
			payload["project_root"] = d.projectRoot
		}
		writeJSON(w, http.StatusOK, payload)
	})
	mux.HandleFunc("POST /v1/admin/shutdown", d.shutdownDaemon)
	mux.HandleFunc("POST /v1/projects/{project}/commands", d.command)
	mux.HandleFunc("GET /v1/projects/{project}/state", d.state)
	mux.HandleFunc("GET /v1/projects/{project}/views/{view}", d.view)
	mux.HandleFunc("GET /v1/projects/{project}/events", d.events)
	mux.HandleFunc("POST /v1/projects/{project}/sync", d.sync)
	mux.HandleFunc("POST /v1/projects/{project}/verify", d.verify)
	mux.HandleFunc("POST /v1/projects/{project}/drafts", d.saveDraft)
	mux.HandleFunc("GET /v1/projects/{project}/drafts", d.drafts)
	mux.HandleFunc("DELETE /v1/projects/{project}/drafts/{draft}", d.deleteDraft)
	mux.HandleFunc("POST /v1/projects/{project}/session/unlock", d.unlockSession)
	mux.HandleFunc("POST /v1/projects/{project}/session/sign", d.signSession)
	mux.HandleFunc("POST /v1/projects/{project}/session/lock", d.lockSession)
	mux.HandleFunc("GET /v1/projects/{project}/session", d.sessionState)
	return mux
}

func (d *Daemon) shutdownDaemon(w http.ResponseWriter, _ *http.Request) {
	if d.shutdown == nil {
		writeControlError(w, &controlplane.Error{Code: controlplane.CodeUnavailable, Message: "daemon shutdown is unavailable"})
		return
	}
	writeJSON(w, http.StatusAccepted, map[string]bool{"shutting_down": true})
	go d.shutdown()
}

func (d *Daemon) SetPersonalMode(personal bool) {
	d.personal = personal
}

func (d *Daemon) SetShutdown(shutdown func()) {
	d.shutdown = shutdown
}

func (d *Daemon) SetIdentity(runtimeMode, projectID string) {
	d.runtimeMode = runtimeMode
	d.projectID = projectID
}

func (d *Daemon) SetProjectRoot(projectRoot string) {
	d.projectRoot = strings.TrimSpace(projectRoot)
}

func (d *Daemon) SetCompatibility(productVersion, buildID string, projectFormat, cacheSchema, draftSchema int) {
	d.productVersion = productVersion
	d.buildID = buildID
	d.projectFormatVersion = projectFormat
	d.cacheSchemaVersion = cacheSchema
	d.draftSchemaVersion = draftSchema
}

// SetDraftStore installs the store behind the draft routes. Without one they
// refuse every request.
func (d *Daemon) SetDraftStore(store draftStore) {
	d.draftStorage = store
}

// requireDraftStore returns the installed draft store, or writes an error and
// returns nil when there is none.
func (d *Daemon) requireDraftStore(w http.ResponseWriter) draftStore {
	if d.draftStorage == nil {
		writeControlError(w, &controlplane.Error{Code: controlplane.CodeUnavailable, Message: "drafts are not available from this daemon"})
	}
	return d.draftStorage
}

func (d *Daemon) metadata(sequence uint64, receipt *controlplane.Receipt) controlplane.ResultMetadata {
	if d.personal {
		return controlplane.ResultMetadata{
			Consistency: "PERSONAL_AUTHORITATIVE", ServerSequence: sequence,
			CacheSequence: sequence, Receipt: receipt, Connectivity: "LOCAL",
		}
	}
	return controlplane.ResultMetadata{
		Consistency: "AUTHORITATIVE", ServerSequence: sequence,
		CacheSequence: sequence, Receipt: receipt, Connectivity: "ONLINE",
	}
}

func (d *Daemon) verify(w http.ResponseWriter, r *http.Request) {
	var request struct {
		From uint64 `json:"from,omitempty"`
		To   uint64 `json:"to,omitempty"`
	}
	if !decodeJSON(w, r, &request) {
		return
	}
	if err := d.history.VerifyRange(r.Context(), r.PathValue("project"), request.From, request.To); err != nil {
		writeControlError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"verified": true, "from": request.From, "to": request.To})
}

func (d *Daemon) command(w http.ResponseWriter, r *http.Request) {
	var command controlplane.Command
	if !decodeJSON(w, r, &command) {
		return
	}
	if command.ProjectID != r.PathValue("project") {
		writeControlError(w, &controlplane.Error{Code: controlplane.CodeValidation, Message: "path and command project IDs differ"})
		return
	}
	event, receipt, err := d.remote.Command(r.Context(), command)
	if err != nil {
		writeControlError(w, err)
		return
	}
	// In Personal mode there is no cache: reads come from the authority that
	// just committed the event.
	if d.cache != nil {
		err = d.cache.Apply(r.Context(), event, receipt)
	}
	if err != nil {
		if syncErr := d.Sync(r.Context(), command.ProjectID); syncErr != nil {
			writeControlError(w, &controlplane.Error{
				Code: controlplane.CodeUnavailable,
				Message: "command committed authoritatively but local cache recovery failed: " +
					err.Error() + "; sync: " + syncErr.Error(),
			})
			return
		}
	}
	response := map[string]any{
		"event": event, "metadata": d.metadata(event.Sequence, &receipt),
	}
	writeJSON(w, http.StatusOK, response)
}

func (d *Daemon) state(w http.ResponseWriter, r *http.Request) {
	kinds := r.URL.Query()["kind"]
	for _, kind := range kinds {
		switch kind {
		case "agents", "tasks", "messages", "approvals", "documents", "artifacts", "providers", "grants":
		default:
			writeControlError(w, &controlplane.Error{Code: controlplane.CodeValidation, Message: "unknown state collection"})
			return
		}
	}
	state, metadata, err := d.loadSelection(r, r.PathValue("project"), kinds, r.URL.Query().Get("id"))
	if err != nil {
		writeControlError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"state": state, "metadata": metadata})
}

// loadSelection syncs the project, then reads the named collections (all
// of them when kinds is empty). A cached read is served after a failed
// sync; only when both fail is the sync error returned.
func (d *Daemon) loadSelection(r *http.Request, projectID string, kinds []string, id string) (model.State, controlplane.ResultMetadata, error) {
	ctx, cancel := context.WithTimeout(r.Context(), syncTimeout)
	defer cancel()
	syncErr := d.Sync(ctx, projectID)
	var state model.State
	var metadata controlplane.ResultMetadata
	var cacheErr error
	reader, scoped := d.history.(interface {
		StateSelection(context.Context, string, []string, string) (model.State, controlplane.ResultMetadata, error)
	})
	if scoped && len(kinds) > 0 {
		state, metadata, cacheErr = reader.StateSelection(r.Context(), projectID, kinds, id)
	} else {
		state, metadata, cacheErr = d.history.State(r.Context(), projectID)
	}
	if cacheErr != nil {
		if syncErr != nil {
			return state, metadata, syncErr
		}
		return state, metadata, cacheErr
	}
	if syncErr == nil {
		metadata = d.metadata(metadata.CacheSequence, nil)
	}
	return state, metadata, nil
}

// view serves one bounded page of a list view, computed here next to the
// data so the client never receives the whole collection (R1 D14).
func (d *Daemon) view(w http.ResponseWriter, r *http.Request) {
	query := r.URL.Query()
	request := model.ViewRequest{
		View: r.PathValue("view"), Actor: query.Get("actor"), Cursor: query.Get("cursor"),
		Unread: query.Get("unread") == "true", From: query.Get("from"),
		Status: query["status"], Owner: query.Get("owner"),
	}
	if raw := query.Get("limit"); raw != "" {
		limit, err := strconv.Atoi(raw)
		if err != nil {
			writeControlError(w, &controlplane.Error{Code: controlplane.CodeValidation, Message: "limit must be an integer"})
			return
		}
		request.Limit = limit
	}
	kinds, err := request.Kinds()
	if err == nil {
		_, err = request.BoundedLimit()
	}
	if err != nil {
		writeControlError(w, &controlplane.Error{Code: controlplane.CodeValidation, Message: err.Error()})
		return
	}
	state, metadata, err := d.loadSelection(r, r.PathValue("project"), kinds, "")
	if err != nil {
		writeControlError(w, err)
		return
	}
	page, err := request.Compute(state, time.Now().UTC())
	if err != nil {
		writeControlError(w, &controlplane.Error{Code: controlplane.CodeValidation, Message: err.Error()})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"page": page, "metadata": metadata})
}

func (d *Daemon) events(w http.ResponseWriter, r *http.Request) {
	projectID := r.PathValue("project")
	page, err := localPageRequest(r)
	if err != nil {
		writeControlError(w, err)
		return
	}
	result, err := d.history.Events(r.Context(), projectID, page)
	if err != nil {
		writeControlError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (d *Daemon) sync(w http.ResponseWriter, r *http.Request) {
	if err := d.Sync(r.Context(), r.PathValue("project")); err != nil {
		writeControlError(w, err)
		return
	}
	_, metadata, err := d.history.State(r.Context(), r.PathValue("project"))
	if err != nil {
		writeControlError(w, err)
		return
	}
	metadata = d.metadata(metadata.CacheSequence, nil)
	writeJSON(w, http.StatusOK, map[string]any{"synced": true, "metadata": metadata})
}

func (d *Daemon) saveDraft(w http.ResponseWriter, r *http.Request) {
	var draft controlplane.Draft
	if !decodeJSON(w, r, &draft) {
		return
	}
	if draft.ProjectID != r.PathValue("project") {
		writeControlError(w, &controlplane.Error{Code: controlplane.CodeValidation, Message: "path and draft project IDs differ"})
		return
	}
	drafts := d.requireDraftStore(w)
	if drafts == nil {
		return
	}
	if err := drafts.SaveDraft(r.Context(), draft); err != nil {
		writeControlError(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{"draft": draft, "authoritative": false})
}

func (d *Daemon) drafts(w http.ResponseWriter, r *http.Request) {
	limit := controlplane.DefaultPageSize
	if raw := r.URL.Query().Get("limit"); raw != "" {
		var err error
		limit, err = strconv.Atoi(raw)
		if err != nil {
			writeControlError(w, &controlplane.Error{Code: controlplane.CodeValidation, Message: "limit must be an integer"})
			return
		}
	}
	store := d.requireDraftStore(w)
	if store == nil {
		return
	}
	drafts, err := store.Drafts(r.Context(), r.PathValue("project"), limit)
	if err != nil {
		writeControlError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"drafts": drafts, "authoritative": false})
}

func (d *Daemon) deleteDraft(w http.ResponseWriter, r *http.Request) {
	drafts := d.requireDraftStore(w)
	if drafts == nil {
		return
	}
	if err := drafts.DeleteDraft(r.Context(), r.PathValue("project"), r.PathValue("draft")); err != nil {
		writeControlError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"deleted": true, "authoritative": false})
}

func (d *Daemon) Sync(ctx context.Context, projectID string) error {
	if d.cache == nil {
		return nil // Personal reads come from the authority itself.
	}
	d.syncMu.Lock()
	if current, exists := d.syncing[projectID]; exists {
		d.syncMu.Unlock()
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-current.done:
			return current.err
		}
	}
	current := &syncState{done: make(chan struct{})}
	d.syncing[projectID] = current
	d.syncMu.Unlock()

	current.err = d.syncProject(ctx, projectID)
	close(current.done)
	d.syncMu.Lock()
	delete(d.syncing, projectID)
	d.syncMu.Unlock()
	return current.err
}

func (d *Daemon) syncProject(ctx context.Context, projectID string) error {
	sequence := uint64(0)
	if _, metadata, err := d.cache.State(ctx, projectID); err == nil {
		sequence = metadata.CacheSequence
	}
	cursor := controlplane.EncodeCursor(sequence)
	limit := syncPageSize
	for {
		page, err := d.remote.Events(ctx, projectID, controlplane.PageRequest{Cursor: cursor, Limit: limit})
		if err != nil {
			// An authority that predates byte-bounded pages can still send
			// a page over the response limit; ask for fewer events rather
			// than failing every sync from here on (R1 D2).
			if limit > 1 && remote.IsResponseTooLarge(err) {
				limit /= 2
				continue
			}
			return err
		}
		for _, record := range page.Items {
			if err = d.cache.Apply(ctx, record.Event, record.Receipt); err != nil {
				return err
			}
		}
		if page.NextCursor == "" {
			return nil
		}
		cursor = page.NextCursor
	}
}

func localPageRequest(r *http.Request) (controlplane.PageRequest, error) {
	page := controlplane.PageRequest{Cursor: r.URL.Query().Get("cursor")}
	if raw := r.URL.Query().Get("limit"); raw != "" {
		limit, err := strconv.Atoi(raw)
		if err != nil {
			return page, &controlplane.Error{Code: controlplane.CodeValidation, Message: "limit must be an integer"}
		}
		page.Limit = limit
	}
	_, err := page.BoundedLimit()
	return page, err
}

func decodeJSON(w http.ResponseWriter, r *http.Request, target any) bool {
	r.Body = http.MaxBytesReader(w, r.Body, maxLocalBodyBytes)
	decoder := json.NewDecoder(r.Body)
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(target); err != nil {
		writeControlError(w, &controlplane.Error{Code: controlplane.CodeValidation, Message: "invalid request: " + err.Error()})
		return false
	}
	return true
}

func writeControlError(w http.ResponseWriter, err error) {
	var controlErr *controlplane.Error
	if !errors.As(err, &controlErr) {
		controlErr = &controlplane.Error{Code: controlplane.CodeUnavailable, Message: err.Error()}
	}
	status := http.StatusBadRequest
	switch controlErr.Code {
	case controlplane.CodeAuthorization:
		status = http.StatusForbidden
	case controlplane.CodeConflict, controlplane.CodeStalePrecondition:
		status = http.StatusConflict
	case controlplane.CodeRateLimited:
		status = http.StatusTooManyRequests
	case controlplane.CodeOffline, controlplane.CodeUnavailable:
		status = http.StatusServiceUnavailable
	}
	writeJSON(w, status, map[string]any{"error": map[string]any{
		"code": controlErr.Code, "message": controlErr.Message,
		"retry_after_ms": controlErr.RetryAfter.Milliseconds(),
	}})
}

func writeJSON(w http.ResponseWriter, status int, value any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(value)
}
