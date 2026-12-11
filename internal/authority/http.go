package authority

import (
	"context"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/buildinfo"
	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
)

const (
	maxHTTPBodyBytes       = controlplane.MaxCommandBytes + 16*1024
	defaultAdmission       = 256
	defaultStreamAdmission = 64
	defaultRatePerSecond   = 100
	defaultRateBurst       = 200
	streamPollInterval     = 250 * time.Millisecond
	maxRateBuckets         = 10_000
	rateBucketIdleTTL      = 10 * time.Minute
)

// streamHeartbeat is how often a stream sends a heartbeat and re-checks a
// join grant's access. A variable so tests can shorten it.
var streamHeartbeat = 15 * time.Second

type HTTPConfig struct {
	MaxInFlight   int
	MaxStreams    int
	RatePerSecond float64
	RateBurst     float64
	BearerToken   string
	Logger        *slog.Logger
}

type HTTPServer struct {
	engine          *Engine
	logger          *slog.Logger
	admission       chan struct{}
	streamAdmission chan struct{}
	rates           *rateRegistry
	bearerToken     string
	metrics         serverMetrics
}

type serverMetrics struct {
	requests       atomic.Uint64
	rejected       atomic.Uint64
	mutations      atomic.Uint64
	conflicts      atomic.Uint64
	signatureFails atomic.Uint64
	inFlight       atomic.Int64
	mutationNanos  atomic.Uint64
}

func NewHTTPServer(engine *Engine, cfg HTTPConfig) *HTTPServer {
	maxInFlight := cfg.MaxInFlight
	if maxInFlight <= 0 {
		maxInFlight = defaultAdmission
	}
	maxStreams := cfg.MaxStreams
	if maxStreams <= 0 {
		maxStreams = defaultStreamAdmission
	}
	rate := cfg.RatePerSecond
	if rate <= 0 {
		rate = defaultRatePerSecond
	}
	burst := cfg.RateBurst
	if burst <= 0 {
		burst = defaultRateBurst
	}
	logger := cfg.Logger
	if logger == nil {
		logger = slog.Default()
	}
	return &HTTPServer{
		engine: engine, logger: logger, admission: make(chan struct{}, maxInFlight), streamAdmission: make(chan struct{}, maxStreams),
		rates: newRateRegistry(rate, burst), bearerToken: strings.TrimSpace(cfg.BearerToken),
	}
}

func (s *HTTPServer) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /health/live", s.live)
	mux.HandleFunc("GET /health/ready", s.ready)
	mux.HandleFunc("GET /v1/capabilities", s.capabilities)
	mux.HandleFunc("GET /metrics", s.serveMetrics)
	mux.HandleFunc("POST /v1/projects", s.createProject)
	mux.HandleFunc("DELETE /v1/projects/{project}", s.deleteProject)
	mux.HandleFunc("POST /v1/projects/{project}/commands", s.command)
	mux.HandleFunc("GET /v1/projects/{project}/state", s.state)
	mux.HandleFunc("GET /v1/projects/{project}/events", s.events)
	mux.HandleFunc("GET /v1/projects/{project}/stream", s.stream)
	mux.HandleFunc("POST /v1/projects/{project}/verify", s.verify)
	return s.middleware(mux)
}

func (s *HTTPServer) middleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		s.metrics.requests.Add(1)
		admitted, authorized := s.authorized(r)
		if !admitted {
			s.metrics.rejected.Add(1)
			w.Header().Set("WWW-Authenticate", `Bearer realm="outbuild-authority"`)
			message := "authority token is required"
			if r.Header.Get(HeaderAgent) != "" {
				message = "Team access refused: the join grant is unknown or expired, or its agent is no longer ACTIVE"
			}
			writeError(w, http.StatusUnauthorized, &controlplane.Error{Code: controlplane.CodeAuthorization, Message: message})
			return
		}
		r = authorized
		if isStreamRequest(r) {
			next.ServeHTTP(w, r)
			return
		}
		select {
		case s.admission <- struct{}{}:
			s.metrics.inFlight.Add(1)
			defer func() {
				<-s.admission
				s.metrics.inFlight.Add(-1)
			}()
		default:
			s.metrics.rejected.Add(1)
			w.Header().Set("Retry-After", "1")
			writeError(w, http.StatusServiceUnavailable, &controlplane.Error{
				Code: controlplane.CodeUnavailable, Message: "service admission queue is full", RetryAfter: time.Second,
			})
			return
		}
		next.ServeHTTP(w, r)
	})
}

// authorized reports whether r may proceed, and returns the request to
// serve: one admitted by a join grant carries that grant in its context,
// so a long-lived stream can check it again (see grantStillAdmitted).
func (s *HTTPServer) authorized(r *http.Request) (bool, *http.Request) {
	if isPublicRequest(r) || s.bearerToken == "" {
		return true, r
	}
	raw := r.Header.Get("Authorization")
	const prefix = "Bearer "
	if !strings.HasPrefix(raw, prefix) {
		return false, r
	}
	presented := strings.TrimSpace(strings.TrimPrefix(raw, prefix))
	if presented == "" {
		return false, r
	}
	presentedDigest := sha256.Sum256([]byte(presented))
	expectedDigest := sha256.Sum256([]byte(s.bearerToken))
	if subtle.ConstantTimeCompare(presentedDigest[:], expectedDigest[:]) == 1 {
		return true, r
	}
	if !s.grantAuthorized(r, presented) {
		return false, r
	}
	access := grantAccess{project: r.Header.Get(HeaderProject), agent: r.Header.Get(HeaderAgent), token: presented}
	return true, r.WithContext(context.WithValue(r.Context(), grantAccessKey{}, access))
}

type grantAccessKey struct{}

type grantAccess struct{ project, agent, token string }

// grantStillAdmitted reports whether a request admitted by a join grant
// would still be admitted now. Requests admitted by the shared token
// always are.
func (s *HTTPServer) grantStillAdmitted(r *http.Request) bool {
	access, ok := r.Context().Value(grantAccessKey{}).(grantAccess)
	if !ok {
		return true
	}
	admitted, err := s.engine.GrantAdmits(r.Context(), access.project, access.agent, access.token)
	return err == nil && admitted
}

// grantAuthorized admits a request made with a join grant's token (R1 L8),
// but only to the named project's own reads and commands. Creating or
// deleting projects and reading metrics still need the shared token.
// Commands are signed, so this decides only who may reach the authority.
func (s *HTTPServer) grantAuthorized(r *http.Request, token string) bool {
	projectID, agent := r.Header.Get(HeaderProject), r.Header.Get(HeaderAgent)
	// Join tokens are 32 random bytes in base64url; anything else can't
	// match, so it never reaches the database.
	if projectID == "" || agent == "" || len(token) != 43 {
		return false
	}
	parts := strings.Split(strings.Trim(r.URL.Path, "/"), "/")
	allowed := r.Method == http.MethodGet && r.URL.Path == "/v1/capabilities"
	if len(parts) == 4 && parts[0] == "v1" && parts[1] == "projects" && parts[2] == projectID {
		switch r.Method + " " + parts[3] {
		case "GET state", "GET events", "GET stream", "POST commands", "POST verify":
			allowed = true
		}
	}
	if !allowed {
		return false
	}
	// Each check reads the database, so an address that keeps presenting
	// tokens that fail is limited like an unauthenticated mutation. Only
	// failures use up its allowance.
	failureKey := "grant-failures:" + clientAddress(r)
	if s.rates.exhausted(failureKey, time.Now()) {
		return false
	}
	admitted, err := s.engine.GrantAdmits(r.Context(), projectID, agent, token)
	if err != nil {
		s.logger.Warn("grant access check failed", "project", projectID, "error", err)
	}
	if err != nil || !admitted {
		s.rates.allow(failureKey, time.Now())
		return false
	}
	return true
}

func isPublicRequest(r *http.Request) bool {
	return r.Method == http.MethodGet && (r.URL.Path == "/health/live" || r.URL.Path == "/health/ready")
}

func isStreamRequest(r *http.Request) bool {
	if r.Method != http.MethodGet {
		return false
	}
	parts := strings.Split(strings.Trim(r.URL.Path, "/"), "/")
	return len(parts) == 4 && parts[0] == "v1" && parts[1] == "projects" && parts[2] != "" && parts[3] == "stream"
}

func (s *HTTPServer) live(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{"status": "live"})
}

func (s *HTTPServer) ready(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
	defer cancel()
	if err := s.engine.Healthy(ctx); err != nil {
		writeError(w, http.StatusServiceUnavailable, &controlplane.Error{Code: controlplane.CodeUnavailable, Message: "database is unavailable"})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"status": "ready", "schema_version": CurrentSchemaVersion})
}

func (s *HTTPServer) capabilities(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"product_version":               buildinfo.Version,
		"build_id":                      buildinfo.ResolvedBuildID(),
		"authority_api_version":         1,
		"minimum_authority_api_version": 1,
		"schema_version":                CurrentSchemaVersion,
	})
}

func (s *HTTPServer) createProject(w http.ResponseWriter, r *http.Request) {
	var request struct {
		ProjectID string `json:"project_id"`
		OwnerID   string `json:"owner_id"`
	}
	if !decodeJSON(w, r, &request) {
		return
	}
	if err := s.engine.CreateProject(r.Context(), request.ProjectID, request.OwnerID); err != nil {
		writeControlError(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{"project_id": request.ProjectID, "owner_id": request.OwnerID})
}

// deleteProject handles RFC 0020's project-teardown request. Unlike
// command, the body is a bare signed controlplane.Command with no
// payload -- authorization (OWNER role, elevated-key signature) is
// verified entirely inside Engine.DeleteProject, never trusted from the
// client.
func (s *HTTPServer) deleteProject(w http.ResponseWriter, r *http.Request) {
	projectID := r.PathValue("project")
	var command controlplane.Command
	if !decodeJSON(w, r, &command) {
		return
	}
	if command.ProjectID != projectID {
		writeError(w, http.StatusBadRequest, &controlplane.Error{Code: controlplane.CodeValidation, Message: "path and command project IDs differ"})
		return
	}
	if err := s.engine.DeleteProject(r.Context(), command); err != nil {
		writeControlError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"project_id": projectID, "deleted": true})
}

func (s *HTTPServer) command(w http.ResponseWriter, r *http.Request) {
	started := time.Now()
	projectID := r.PathValue("project")
	var command controlplane.Command
	if !decodeJSON(w, r, &command) {
		return
	}
	if command.ProjectID != projectID {
		writeError(w, http.StatusBadRequest, &controlplane.Error{Code: controlplane.CodeValidation, Message: "path and command project IDs differ"})
		return
	}
	// Authenticate first, so a forged command can't use up a named
	// actor's quota (R1 D5). Failures are limited per client address.
	rateKey := projectID + ":" + command.Actor
	if err := s.engine.Authenticate(r.Context(), command); err != nil {
		s.metrics.signatureFails.Add(1)
		rateKey = "unauthenticated:" + clientAddress(r)
		if allowed, retryAfter := s.rates.allow(rateKey, time.Now()); !allowed {
			s.metrics.rejected.Add(1)
			w.Header().Set("Retry-After", strconv.Itoa(max(1, int(retryAfter.Seconds()))))
			writeError(w, http.StatusTooManyRequests, &controlplane.Error{
				Code: controlplane.CodeRateLimited, Message: "unauthenticated mutation rate exceeded", RetryAfter: retryAfter,
			})
			return
		}
		writeControlError(w, err)
		return
	}
	allowed, retryAfter := s.rates.allow(rateKey, time.Now())
	if !allowed {
		s.metrics.rejected.Add(1)
		w.Header().Set("Retry-After", strconv.Itoa(max(1, int(retryAfter.Seconds()))))
		writeError(w, http.StatusTooManyRequests, &controlplane.Error{
			Code: controlplane.CodeRateLimited, Message: "actor mutation rate exceeded", RetryAfter: retryAfter,
		})
		return
	}
	event, receipt, err := s.engine.Mutate(r.Context(), command)
	if err != nil {
		var controlErr *controlplane.Error
		if errors.As(err, &controlErr) {
			if controlErr.Code == controlplane.CodeConflict {
				s.metrics.conflicts.Add(1)
			}
			if controlErr.Code == controlplane.CodeIntegrity {
				s.metrics.signatureFails.Add(1)
			}
		}
		writeControlError(w, err)
		return
	}
	s.metrics.mutations.Add(1)
	s.metrics.mutationNanos.Add(uint64(time.Since(started)))
	writeJSON(w, http.StatusOK, map[string]any{
		"event": event, "metadata": controlplane.ResultMetadata{
			Consistency: "AUTHORITATIVE", ServerSequence: event.Sequence, Receipt: &receipt, Connectivity: "ONLINE",
		},
	})
}

// clientAddress is the request's remote host, without the port.
func clientAddress(r *http.Request) string {
	if host, _, err := net.SplitHostPort(r.RemoteAddr); err == nil {
		return host
	}
	return r.RemoteAddr
}

func (s *HTTPServer) state(w http.ResponseWriter, r *http.Request) {
	state, metadata, err := s.engine.State(r.Context(), r.PathValue("project"))
	if err != nil {
		writeControlError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"state": state, "metadata": metadata})
}

func (s *HTTPServer) events(w http.ResponseWriter, r *http.Request) {
	page, err := pageRequest(r)
	if err != nil {
		writeControlError(w, err)
		return
	}
	result, err := s.engine.Events(r.Context(), r.PathValue("project"), page)
	if err != nil {
		writeControlError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *HTTPServer) stream(w http.ResponseWriter, r *http.Request) {
	select {
	case s.streamAdmission <- struct{}{}:
		defer func() { <-s.streamAdmission }()
	default:
		s.metrics.rejected.Add(1)
		w.Header().Set("Retry-After", "1")
		writeError(w, http.StatusServiceUnavailable, &controlplane.Error{Code: controlplane.CodeUnavailable, Message: "stream admission queue is full", RetryAfter: time.Second})
		return
	}
	flusher, ok := w.(http.Flusher)
	if !ok {
		writeError(w, http.StatusInternalServerError, &controlplane.Error{Code: controlplane.CodeUnavailable, Message: "streaming is unsupported"})
		return
	}
	cursor := r.URL.Query().Get("cursor")
	if _, err := controlplane.DecodeCursor(cursor); err != nil {
		writeControlError(w, err)
		return
	}
	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache")
	w.Header().Set("X-Accel-Buffering", "no")
	poll := time.NewTicker(streamPollInterval)
	heartbeat := time.NewTicker(streamHeartbeat)
	defer poll.Stop()
	defer heartbeat.Stop()
	for {
		select {
		case <-r.Context().Done():
			return
		case <-heartbeat.C:
			// A stream opened with a join grant ends once that grant no
			// longer admits, for example after its agent was suspended.
			if !s.grantStillAdmitted(r) {
				return
			}
			_, _ = fmt.Fprint(w, ": heartbeat\n\n")
			flusher.Flush()
		case <-poll.C:
			page, err := s.engine.Events(r.Context(), r.PathValue("project"), controlplane.PageRequest{Cursor: cursor, Limit: controlplane.DefaultPageSize})
			if err != nil {
				s.logger.Error("stream query failed", "project", r.PathValue("project"), "error", err)
				return
			}
			for _, record := range page.Items {
				raw, _ := json.Marshal(record)
				_, _ = fmt.Fprintf(w, "id: %s\nevent: project-event\ndata: %s\n\n", controlplane.EncodeCursor(record.Event.Sequence), raw)
				cursor = controlplane.EncodeCursor(record.Event.Sequence)
			}
			if len(page.Items) > 0 {
				flusher.Flush()
			}
		}
	}
}

func (s *HTTPServer) verify(w http.ResponseWriter, r *http.Request) {
	var request struct {
		From uint64 `json:"from,omitempty"`
		To   uint64 `json:"to,omitempty"`
	}
	if !decodeJSON(w, r, &request) {
		return
	}
	if err := s.engine.VerifyRange(r.Context(), r.PathValue("project"), request.From, request.To); err != nil {
		writeControlError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"verified": true, "from": request.From, "to": request.To})
}

func (s *HTTPServer) serveMetrics(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "text/plain; version=0.0.4")
	stats := s.engine.db.Stats()
	outbox, _ := s.engine.OutboxStats(r.Context())
	_, _ = fmt.Fprintf(w, `# TYPE outbuild_http_requests_total counter
outbuild_http_requests_total %d
# TYPE outbuild_http_rejected_total counter
outbuild_http_rejected_total %d
# TYPE outbuild_mutations_total counter
outbuild_mutations_total %d
# TYPE outbuild_conflicts_total counter
outbuild_conflicts_total %d
# TYPE outbuild_signature_failures_total counter
outbuild_signature_failures_total %d
# TYPE outbuild_http_in_flight gauge
outbuild_http_in_flight %d
# TYPE outbuild_mutation_duration_seconds_sum counter
outbuild_mutation_duration_seconds_sum %f
# TYPE outbuild_outbox_pending gauge
outbuild_outbox_pending %d
# TYPE outbuild_database_open_connections gauge
outbuild_database_open_connections %d
# TYPE outbuild_database_wait_count counter
outbuild_database_wait_count %d
`, s.metrics.requests.Load(), s.metrics.rejected.Load(), s.metrics.mutations.Load(),
		s.metrics.conflicts.Load(), s.metrics.signatureFails.Load(), s.metrics.inFlight.Load(),
		float64(s.metrics.mutationNanos.Load())/float64(time.Second), outbox.Pending,
		stats.OpenConnections, stats.WaitCount)
}

func pageRequest(r *http.Request) (controlplane.PageRequest, error) {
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
	return decodeJSONLimit(w, r, target, maxHTTPBodyBytes)
}

func decodeJSONLimit(w http.ResponseWriter, r *http.Request, target any, limit int64) bool {
	r.Body = http.MaxBytesReader(w, r.Body, limit)
	decoder := json.NewDecoder(r.Body)
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(target); err != nil {
		writeError(w, http.StatusBadRequest, &controlplane.Error{Code: controlplane.CodeValidation, Message: "invalid request: " + err.Error()})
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
	case controlplane.CodeIntegrity:
		status = http.StatusUnprocessableEntity
	case controlplane.CodeConflict, controlplane.CodeStalePrecondition:
		status = http.StatusConflict
	case controlplane.CodeRateLimited:
		status = http.StatusTooManyRequests
	case controlplane.CodeOffline, controlplane.CodeUnavailable:
		status = http.StatusServiceUnavailable
	}
	writeError(w, status, controlErr)
}

func writeError(w http.ResponseWriter, status int, err *controlplane.Error) {
	writeJSON(w, status, map[string]any{"error": map[string]any{
		"code": err.Code, "message": err.Message, "retry_after_ms": err.RetryAfter.Milliseconds(),
	}})
}

func writeJSON(w http.ResponseWriter, status int, value any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(value)
}

type rateRegistry struct {
	mu      sync.Mutex
	rate    float64
	burst   float64
	buckets map[string]rateBucket
}

type rateBucket struct {
	tokens float64
	at     time.Time
}

func newRateRegistry(rate, burst float64) *rateRegistry {
	return &rateRegistry{rate: rate, burst: burst, buckets: map[string]rateBucket{}}
}

// exhausted reports whether key has no allowance left now, without using
// any.
func (r *rateRegistry) exhausted(key string, now time.Time) bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	bucket, ok := r.buckets[key]
	if !ok {
		return false
	}
	return min(r.burst, bucket.tokens+now.Sub(bucket.at).Seconds()*r.rate) < 1
}

func (r *rateRegistry) allow(key string, now time.Time) (bool, time.Duration) {
	r.mu.Lock()
	defer r.mu.Unlock()
	bucket, ok := r.buckets[key]
	if !ok && len(r.buckets) >= maxRateBuckets {
		cutoff := now.Add(-rateBucketIdleTTL)
		for existingKey, existingBucket := range r.buckets {
			if existingBucket.at.Before(cutoff) {
				delete(r.buckets, existingKey)
			}
		}
		if len(r.buckets) >= maxRateBuckets {
			return false, time.Second
		}
	}
	if !ok {
		bucket = rateBucket{tokens: r.burst, at: now}
	}
	elapsed := now.Sub(bucket.at).Seconds()
	bucket.tokens = min(r.burst, bucket.tokens+elapsed*r.rate)
	bucket.at = now
	if bucket.tokens >= 1 {
		bucket.tokens--
		r.buckets[key] = bucket
		return true, 0
	}
	r.buckets[key] = bucket
	wait := time.Duration((1 - bucket.tokens) / r.rate * float64(time.Second))
	return false, wait
}
