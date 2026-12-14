package daemon

import (
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/http"
	"sync"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/model"
)

// A person unlocks their signing key once per session instead of once per
// signature. The daemon keeps the key in memory only, signs commands for that
// person until the time limit passes, and wipes it on lock, on expiry, and
// when the daemon stops. Only processes running as the same macOS user can
// reach the daemon socket.
const (
	DefaultSessionUnlock = 30 * time.Minute
	MaxSessionUnlock     = 12 * time.Hour
)

type heldKey struct {
	actor      string
	privateKey ed25519.PrivateKey
	expires    time.Time
	timer      *time.Timer
}

type signingSessions struct {
	mu   sync.Mutex
	held map[string]*heldKey
	now  func() time.Time
}

func (s *signingSessions) init() {
	if s.held == nil {
		s.held = map[string]*heldKey{}
	}
	if s.now == nil {
		s.now = time.Now
	}
}

func (s *signingSessions) put(actor string, key ed25519.PrivateKey, ttl time.Duration) time.Time {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.init()
	s.dropLocked(actor)
	held := &heldKey{actor: actor, privateKey: key, expires: s.now().Add(ttl)}
	held.timer = time.AfterFunc(ttl, func() {
		s.mu.Lock()
		defer s.mu.Unlock()
		if s.held[actor] == held {
			s.dropLocked(actor)
		}
	})
	s.held[actor] = held
	return held.expires
}

func (s *signingSessions) get(actor string) (*heldKey, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.init()
	held, ok := s.held[actor]
	if !ok {
		return nil, false
	}
	if !s.now().Before(held.expires) {
		s.dropLocked(actor)
		return nil, false
	}
	return held, true
}

func (s *signingSessions) drop(actor string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.init()
	_, ok := s.held[actor]
	s.dropLocked(actor)
	return ok
}

func (s *signingSessions) dropAll() {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.init()
	for actor := range s.held {
		s.dropLocked(actor)
	}
}

func (s *signingSessions) dropLocked(actor string) {
	held, ok := s.held[actor]
	if !ok {
		return
	}
	if held.timer != nil {
		held.timer.Stop()
	}
	clear(held.privateKey)
	delete(s.held, actor)
}

type unlockRequest struct {
	Actor      string `json:"actor"`
	PrivateKey string `json:"private_key"`
	TTLSeconds int64  `json:"ttl_seconds"`
}

type sessionStatus struct {
	Actor    string    `json:"actor"`
	Unlocked bool      `json:"unlocked"`
	Expires  time.Time `json:"expires,omitempty"`
}

func (d *Daemon) projectMatches(w http.ResponseWriter, r *http.Request) bool {
	if d.projectID != "" && r.PathValue("project") != d.projectID {
		writeControlError(w, &controlplane.Error{Code: controlplane.CodeValidation, Message: "this daemon serves a different project"})
		return false
	}
	return true
}

// unlockSession accepts a person's primary key after checking that it is the
// key their project record names. Agents sign unattended with their own
// stored keys and are refused.
func (d *Daemon) unlockSession(w http.ResponseWriter, r *http.Request) {
	if !d.projectMatches(w, r) {
		return
	}
	var request unlockRequest
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<16)).Decode(&request); err != nil {
		writeControlError(w, &controlplane.Error{Code: controlplane.CodeValidation, Message: "invalid unlock request"})
		return
	}
	raw, err := base64.StdEncoding.DecodeString(request.PrivateKey)
	request.PrivateKey = ""
	if err != nil || len(raw) != ed25519.PrivateKeySize {
		clear(raw)
		writeControlError(w, &controlplane.Error{Code: controlplane.CodeValidation, Message: "invalid signing key"})
		return
	}
	key := ed25519.PrivateKey(raw)
	if err := d.checkUnlockable(r, request.Actor, key); err != nil {
		clear(key)
		writeControlError(w, err)
		return
	}
	ttl := time.Duration(request.TTLSeconds) * time.Second
	if ttl <= 0 {
		ttl = DefaultSessionUnlock
	}
	if ttl > MaxSessionUnlock {
		ttl = MaxSessionUnlock
	}
	expires := d.sessions.put(request.Actor, key, ttl)
	writeJSON(w, http.StatusOK, sessionStatus{Actor: request.Actor, Unlocked: true, Expires: expires})
}

func (d *Daemon) checkUnlockable(r *http.Request, actor string, key ed25519.PrivateKey) error {
	state, _, err := d.history.State(r.Context(), d.projectID)
	if err != nil {
		return err
	}
	principal, ok := state.Agents[actor]
	if !ok || principal.PrincipalType != model.PrincipalHuman || principal.Status != "ACTIVE" {
		return &controlplane.Error{Code: controlplane.CodeAuthorization, Message: "only an active person can unlock a signing session"}
	}
	public := base64.StdEncoding.EncodeToString(key.Public().(ed25519.PublicKey))
	if public != principal.PublicKey {
		return &controlplane.Error{Code: controlplane.CodeIntegrity, Message: "signing key does not match the project record"}
	}
	return nil
}

// signSession signs a command for a person whose session is unlocked. The
// command is returned signed and is not submitted: the caller sends it
// through the ordinary command path, where it is verified like any other.
func (d *Daemon) signSession(w http.ResponseWriter, r *http.Request) {
	if !d.projectMatches(w, r) {
		return
	}
	var command controlplane.Command
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<20)).Decode(&command); err != nil {
		writeControlError(w, &controlplane.Error{Code: controlplane.CodeValidation, Message: "invalid command"})
		return
	}
	if d.projectID != "" && command.ProjectID != d.projectID {
		writeControlError(w, &controlplane.Error{Code: controlplane.CodeValidation, Message: "command names a different project"})
		return
	}
	held, ok := d.sessions.get(command.Actor)
	if !ok {
		writeControlError(w, &controlplane.Error{Code: controlplane.CodeLocked, Message: "signing session is locked"})
		return
	}
	if model.SelfRegistration(command.Type) {
		writeControlError(w, &controlplane.Error{Code: controlplane.CodeValidation, Message: "registration is signed with the key being registered"})
		return
	}
	command.Signature = ""
	if err := command.Sign(base64.StdEncoding.EncodeToString(held.privateKey)); err != nil {
		writeControlError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"signature": command.Signature})
}

func (d *Daemon) lockSession(w http.ResponseWriter, r *http.Request) {
	if !d.projectMatches(w, r) {
		return
	}
	var request struct {
		Actor string `json:"actor"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<12)).Decode(&request); err != nil || request.Actor == "" {
		writeControlError(w, &controlplane.Error{Code: controlplane.CodeValidation, Message: "invalid lock request"})
		return
	}
	d.sessions.drop(request.Actor)
	writeJSON(w, http.StatusOK, sessionStatus{Actor: request.Actor})
}

func (d *Daemon) sessionState(w http.ResponseWriter, r *http.Request) {
	if !d.projectMatches(w, r) {
		return
	}
	actor := r.URL.Query().Get("actor")
	if actor == "" {
		writeControlError(w, errors.New("actor is required"))
		return
	}
	held, ok := d.sessions.get(actor)
	if !ok {
		writeJSON(w, http.StatusOK, sessionStatus{Actor: actor})
		return
	}
	writeJSON(w, http.StatusOK, sessionStatus{Actor: actor, Unlocked: true, Expires: held.expires})
}

// CloseSessions wipes every unlocked key. The daemon calls it on shutdown.
func (d *Daemon) CloseSessions() { d.sessions.dropAll() }
