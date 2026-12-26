package service

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"mime"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/daemonclient"
	"github.com/DhanushSantosh/OutBuild/internal/identity"
	"github.com/DhanushSantosh/OutBuild/internal/localcache"
	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/DhanushSantosh/OutBuild/internal/projectlifecycle"
	"github.com/DhanushSantosh/OutBuild/internal/protocol"
	"github.com/DhanushSantosh/OutBuild/internal/remote"
	"github.com/DhanushSantosh/OutBuild/internal/store"
	"github.com/google/uuid"
)

type Service struct {
	Store         *store.Store
	remote        *daemonclient.Client
	remoteErr     error
	recoverRemote func() error
	// PassphrasePrompt supplies the passphrase to decrypt an actor's
	// elevated credential (identity.ElevatedActor) when a transition
	// requires it (protocol.RequiresElevatedKey) and one is registered. nil
	// (the default) means no interactive prompt is wired up; those
	// transitions then fail with a clear error rather than silently
	// falling back to the actor's unprotected primary key.
	PassphrasePrompt func(actor string) (string, error)
	// Signing, when set, replaces PassphrasePrompt and is told what each
	// request is for (RFC 0054).
	Signing SigningSession
	// CheckSigner authorizes the caller context before any signing key is loaded.
	CheckSigner func(actor string, registering model.PrincipalType) error
	// Draft writes bypass signed events but still require a valid session.
	CheckDraftWrite func() error
}

func New(root string) *Service {
	instance := &Service{Store: store.Open(root)}
	cfg, err := instance.Store.ConfigStrict()
	return configure(instance, cfg, err)
}

func NewTolerant(root string) *Service {
	instance := &Service{Store: store.Open(root)}
	cfg, err := instance.Store.Config()
	return configure(instance, cfg, err)
}

func configure(instance *Service, cfg store.Config, err error) *Service {
	if err != nil {
		instance.remoteErr = err
		return instance
	}
	if cfg.RuntimeMode != "service" && cfg.RuntimeMode != "personal" {
		instance.remoteErr = errors.New("unsupported runtime mode; initialize a personal or service project")
		return instance
	}
	if cfg.DaemonEndpoint == "" {
		instance.remoteErr = errors.New("service runtime is missing daemon endpoint")
		return instance
	}
	instance.remote, instance.remoteErr = daemonclient.New(cfg.DaemonEndpoint, controlplane.DefaultRequestTimeout)
	return instance
}

// NewWithRemote constructs a Service around an already-open Store and an
// already-built daemon client, bypassing the on-disk config read and
// real-socket dial that New/NewTolerant perform via configure. Its only real
// caller is the WASM demo entrypoint, which builds both projectStore and
// remote itself against an in-process daemon -- no real filesystem or
// network involved -- so there is no store.Config to read here and nothing
// for configure to validate. remoteErr is left nil (remote is assumed
// already valid), and recoverRemote/PassphrasePrompt are left
// at their zero values exactly as New/NewTolerant leave them on their own
// success path -- those are populated later by whichever caller needs them
// (SetRemoteRecovery, internal/app's PersistentPreRunE), never by the
// constructor itself. Every other real caller keeps using New/NewTolerant
// unchanged.
func NewWithRemote(projectStore *store.Store, remote *daemonclient.Client) *Service {
	return &Service{Store: projectStore, remote: remote}
}

func (s *Service) SetRemoteRecovery(recoverRemote func() error) {
	s.recoverRemote = recoverRemote
}
func (s *Service) State() (model.State, error) {
	return s.StateSelection("")
}

// StateSelection loads the requested collections, optionally for a single
// entity. Reads retain the same synchronization and integrity metadata.
func (s *Service) StateSelection(id string, kinds ...string) (model.State, error) {
	if s.remoteErr != nil {
		return model.State{}, s.remoteErr
	}
	cfg, err := s.Store.Config()
	if err != nil {
		return model.State{}, err
	}
	ctx, cancel := context.WithTimeout(context.Background(), controlplane.DefaultRequestTimeout)
	defer cancel()
	var state model.State
	var metadata controlplane.ResultMetadata
	if err := s.retryOnDaemonOffline(ctx, func() error {
		var stateErr error
		state, metadata, stateErr = s.remote.StateSelection(ctx, cfg.ProjectID, kinds, id)
		return stateErr
	}); err != nil {
		return state, err
	}
	state.Integrity.Consistency = metadata.Consistency
	state.Integrity.ServerSequence = metadata.ServerSequence
	state.Integrity.CacheSequence = metadata.CacheSequence
	state.Integrity.Connectivity = metadata.Connectivity
	return state, nil
}

// View reads one bounded page of a list view for actor (R1 D14).
func (s *Service) View(actor string, request model.ViewRequest) (model.ViewPage, error) {
	if s.remoteErr != nil {
		return model.ViewPage{}, s.remoteErr
	}
	cfg, err := s.Store.Config()
	if err != nil {
		return model.ViewPage{}, err
	}
	request.Actor = actor
	ctx, cancel := context.WithTimeout(context.Background(), controlplane.DefaultRequestTimeout)
	defer cancel()
	var page model.ViewPage
	err = s.retryOnDaemonOffline(ctx, func() error {
		var viewErr error
		page, _, viewErr = s.remote.View(ctx, cfg.ProjectID, request)
		return viewErr
	})
	return page, err
}

// RequestApprovalForOperation creates an approval whose digest is derived
// from the exact operation clients will later submit. Callers never handle
// approval digests directly.
func (s *Service) RequestApprovalForOperation(actor, approvalID, tier, typ, id string, payload any, reason string, ttl time.Duration) (model.Event, error) {
	if ttl <= 0 {
		return model.Event{}, errors.New("approval TTL must be positive")
	}
	tier = strings.ToUpper(strings.TrimSpace(tier))
	action := ""
	affected := []string{}
	subject := payload
	switch typ {
	case "message.post":
		message, ok := payload.(model.MessagePosted)
		if !ok || message.Kind != "CONTRACT" {
			return model.Event{}, errors.New("payload-bound message approval requires a CONTRACT message")
		}
		action = "contract:" + id
		affected = append(affected, message.To...)
	default:
		return model.Event{}, errors.New("operation does not support payload-bound approval")
	}
	expires := time.Now().UTC().Add(ttl)
	subjectJSON := protocol.ApprovalSubjectJSON(actor, typ, id, subject)
	return s.Execute(actor, "approval.request", approvalID, model.ApprovalRequested{
		Tier: tier, Action: action, SubjectDigest: protocol.ApprovalSubjectDigestFromJSON(subjectJSON), Subject: subjectJSON,
		Reason: reason, Affected: affected, ExpiresAt: &expires,
	})
}

// retryOnDaemonOffline runs op up to 3 times with the same backoff-and-
// recover shape signed writes have always had (originally only in
// executeRemoteWithCredential, now shared): on a retryable daemon error
// (CodeOffline/CodeUnavailable/CodeRateLimited) it calls s.recoverRemote
// (wired to ensureDaemon, internal/app/app.go) once per attempt before
// backing off and trying again. A non-retryable error, or an error
// recoverRemote itself can't fix, returns immediately.
//
// Extracted so plain reads (State) get the same resilience signed writes
// already had -- without it, a single transient "local daemon is
// unavailable" blip failed a read that one retry would have served.
func (s *Service) retryOnDaemonOffline(ctx context.Context, op func() error) error {
	var err error
	for attempt := 0; attempt < 3; attempt++ {
		err = op()
		if err == nil {
			return nil
		}
		var controlErr *controlplane.Error
		if !errors.As(err, &controlErr) ||
			(controlErr.Code != controlplane.CodeOffline && controlErr.Code != controlplane.CodeUnavailable &&
				controlErr.Code != controlplane.CodeRateLimited) {
			return err
		}
		if s.recoverRemote != nil &&
			(controlErr.Code == controlplane.CodeOffline || controlErr.Code == controlplane.CodeUnavailable) {
			if recoveryErr := s.recoverRemote(); recoveryErr != nil {
				return recoveryErr
			}
		}
		delay := time.Duration(50*(1<<attempt)) * time.Millisecond
		if controlErr.RetryAfter > delay {
			delay = controlErr.RetryAfter
		}
		timer := time.NewTimer(delay)
		select {
		case <-ctx.Done():
			timer.Stop()
			return ctx.Err()
		case <-timer.C:
		}
	}
	return err
}

func (s *Service) Verify(from, to uint64) error {
	if s.remoteErr != nil {
		return s.remoteErr
	}
	cfg, err := s.Store.Config()
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), controlplane.DefaultRequestTimeout)
	defer cancel()
	return s.remote.Verify(ctx, cfg.ProjectID, from, to)
}

func (s *Service) History(page controlplane.PageRequest) (controlplane.EventPage, error) {
	if s.remoteErr != nil {
		return controlplane.EventPage{}, s.remoteErr
	}
	cfg, err := s.Store.Config()
	if err != nil {
		return controlplane.EventPage{}, err
	}
	ctx, cancel := context.WithTimeout(context.Background(), controlplane.DefaultRequestTimeout)
	defer cancel()
	return s.remote.Events(ctx, cfg.ProjectID, page)
}

func (s *Service) Sync() (controlplane.ResultMetadata, error) {
	if s.remoteErr != nil {
		return controlplane.ResultMetadata{}, s.remoteErr
	}
	if s.remote == nil {
		return controlplane.ResultMetadata{}, errors.New("authoritative service mode is not active")
	}
	cfg, err := s.Store.Config()
	if err != nil {
		return controlplane.ResultMetadata{}, err
	}
	ctx, cancel := context.WithTimeout(context.Background(), controlplane.DefaultRequestTimeout)
	defer cancel()
	return s.remote.Sync(ctx, cfg.ProjectID)
}

func (s *Service) SaveDraft(id, kind string, body json.RawMessage) error {
	if s.CheckDraftWrite != nil {
		if err := s.CheckDraftWrite(); err != nil {
			return err
		}
	}
	if s.remoteErr != nil {
		return s.remoteErr
	}
	if s.remote == nil {
		return errors.New("drafts require authoritative service mode")
	}
	cfg, err := s.Store.Config()
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), controlplane.DefaultRequestTimeout)
	defer cancel()
	return s.remote.SaveDraft(ctx, controlplane.Draft{ProjectID: cfg.ProjectID, ID: id, Kind: kind, Body: body})
}

func (s *Service) Drafts(limit int) ([]controlplane.Draft, error) {
	if s.remoteErr != nil {
		return nil, s.remoteErr
	}
	if s.remote == nil {
		return nil, errors.New("drafts require authoritative service mode")
	}
	cfg, err := s.Store.Config()
	if err != nil {
		return nil, err
	}
	ctx, cancel := context.WithTimeout(context.Background(), controlplane.DefaultRequestTimeout)
	defer cancel()
	return s.remote.Drafts(ctx, cfg.ProjectID, limit)
}

func (s *Service) DeleteDraft(id string) error {
	if s.CheckDraftWrite != nil {
		if err := s.CheckDraftWrite(); err != nil {
			return err
		}
	}
	if s.remoteErr != nil {
		return s.remoteErr
	}
	if s.remote == nil {
		return errors.New("drafts require authoritative service mode")
	}
	cfg, err := s.Store.Config()
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), controlplane.DefaultRequestTimeout)
	defer cancel()
	return s.remote.DeleteDraft(ctx, cfg.ProjectID, id)
}

func (s *Service) Execute(actor, typ, id string, payload any) (model.Event, error) {
	return s.ExecuteWithPassphrase(actor, typ, id, payload, "")
}

// ExecuteWithPassphrase behaves exactly like Execute, except that when the
// transition actually requires the actor's elevated key
// (protocol.RequiresElevatedKey) and passphrase is non-empty, that value
// decrypts it directly instead of calling PassphrasePrompt. This lets a
// caller that already collected the passphrase through its own UI -- the
// TUI's masked form field, rather than a separate terminal prompt racing
// bubbletea's raw-mode stdin -- supply it inline. An empty passphrase falls
// back to the existing PassphrasePrompt behavior unchanged, so every
// existing caller (CLI, MCP) is unaffected.
func (s *Service) ExecuteWithPassphrase(actor, typ, id string, payload any, passphrase string) (model.Event, error) {
	return s.execute(actor, typ, id, payload, passphrase, 0)
}

func (s *Service) authorizeSigner(actor, typ string) error {
	if s.CheckSigner != nil {
		return s.CheckSigner(actor, "")
	}
	return nil
}

func (s *Service) execute(actor, typ, id string, payload any, passphrase string, expectedSequence uint64) (model.Event, error) {
	if err := s.authorizeSigner(actor, typ); err != nil {
		return model.Event{}, err
	}
	if s.remoteErr != nil {
		return model.Event{}, s.remoteErr
	}
	cfg, err := s.Store.Config()
	if err != nil {
		return model.Event{}, err
	}
	credential, err := identity.ResolveCredential(s.Store.Credentials, cfg.ProjectID, actor)
	if err != nil {
		return model.Event{}, fmt.Errorf("credential for %s: %w", actor, err)
	}
	credential, err = s.elevateCredentialIfNeeded(cfg, actor, typ, id, payload, credential, passphrase)
	if err != nil {
		return model.Event{}, err
	}
	return s.executeRemoteWithCredential(cfg, actor, typ, id, payload, credential, expectedSequence)
}

// elevateCredentialIfNeeded swaps in actor's elevated credential when
// protocol.RequiresElevatedKey classifies typ/id/payload as needing it and
// one is registered for actor -- the identical classification server-side
// verification applies (internal/personalauthority, internal/authority), so
// client and server never disagree about which key a transition needed.
// Falls back to primary, unchanged, whenever no elevated key is registered:
// backward compatible with every existing single-key setup. A read failure
// resolving the elevated credential also falls back to primary rather than
// hard-failing here -- if the server actually requires the elevated key
// (agent.ElevatedPublicKey set on the agent record), a primary-signed
// command still gets rejected there with an integrity error, never silently
// accepted with weaker protection than the record calls for.
func (s *Service) elevateCredentialIfNeeded(
	cfg store.Config, actor, typ, id string, payload any, primary identity.Credential, overridePassphrase string,
) (identity.Credential, error) {
	switch typ {
	case "agent.elevate-key", "agent.grant", "agent.grant-revoke", "agent.activate", "agent.switch-role", "agent.suspend", "agent.rename",
		"agent.rotate-key", "agent.revoke", "agent.delete", "approval.approve",
		"project.settings.update", "provider.register", "provider.retire":
	default:
		return primary, nil
	}
	// st stays the zero-value model.State{} for agent.activate and
	// agent.switch-role, whose RequiresElevatedKey branches read only the
	// payload, never state -- see the invariant documented on
	// RequiresElevatedKey itself (and mirrored
	// by internal/authority/postgres.go's scopedElevationState, which makes
	// the same per-type assumption via targeted SQL instead of a full
	// fetch). Only fetch state for the transition types that actually need it.
	var st model.State
	if typ == "approval.approve" || typ == "agent.delete" {
		fetched, err := s.State()
		if err != nil {
			return identity.Credential{}, err
		}
		st = fetched
	}
	if !protocol.RequiresElevatedKey(st, actor, typ, id, payload) {
		return primary, nil
	}
	elevated, err := s.elevatedCredential(cfg.ProjectID, actor)
	if err != nil {
		return primary, nil
	}
	return s.decryptElevatedKey(elevated, SigningContext{ProjectID: cfg.ProjectID, Actor: actor, Action: typ, Target: id}, fmt.Sprintf("%s for %s", typ, actor), overridePassphrase)
}

// decryptElevatedKey decrypts an already-resolved elevated credential --
// shared by elevateCredentialIfNeeded above (which falls back to the
// actor's primary key when no elevated key is registered at all) and
// DeleteProject below (which requires one to already be registered -- see
// RFC 0020), so there is exactly one implementation of "decrypt with
// whatever passphrase source is available," not two that could drift.
// context names the caller's own action for the "no passphrase prompt
// available" error (e.g. "agent.activate for builder", "deleting project
// acme"). overridePassphrase, when non-empty, decrypts directly instead of
// calling s.PassphrasePrompt -- see ExecuteWithPassphrase's own doc for why
// (a caller that already collected it through its own UI, e.g. the TUI's
// masked form field, rather than a separate terminal prompt racing
// bubbletea's raw-mode stdin).
func (s *Service) decryptElevatedKey(elevated identity.Credential, request SigningContext, context, overridePassphrase string) (identity.Credential, error) {
	if !elevated.Encrypted {
		return elevated, nil
	}
	if overridePassphrase != "" {
		return elevated.Decrypted(overridePassphrase)
	}
	if s.Signing != nil {
		passphrase, err := s.Signing.Passphrase(request)
		if err != nil {
			return identity.Credential{}, err
		}
		return elevated.Decrypted(passphrase)
	}
	if s.PassphrasePrompt == nil {
		return identity.Credential{}, fmt.Errorf("%s requires the elevated key, but no passphrase prompt is available in this context", context)
	}
	passphrase, err := s.PassphrasePrompt(request.Actor)
	if err != nil {
		return identity.Credential{}, err
	}
	return elevated.Decrypted(passphrase)
}

func (s *Service) executeRemoteWithCredential(
	cfg store.Config,
	actor, typ, id string,
	payload any,
	credential identity.Credential,
	expectedSequence uint64,
) (model.Event, error) {
	raw, err := model.EncodePayload(typ, payload)
	if err != nil {
		return model.Event{}, err
	}
	command := controlplane.Command{
		ProjectID: cfg.ProjectID, Actor: actor, Type: typ, EntityID: id,
		Payload: raw, IdempotencyKey: uuid.NewString(), IssuedAt: time.Now().UTC(),
		ExpectedSequence: expectedSequence,
	}
	if model.SelfRegistration(typ) {
		command.PublicKey = credential.PublicKey
	}
	if err = command.Sign(credential.PrivateKey); err != nil {
		return model.Event{}, err
	}
	if err = s.announce(command); err != nil {
		return model.Event{}, err
	}
	ctx, cancel := context.WithTimeout(context.Background(), controlplane.DefaultRequestTimeout)
	defer cancel()
	var event controlplane.Event
	var metadata controlplane.ResultMetadata
	if err := s.retryOnDaemonOffline(ctx, func() error {
		var commandErr error
		event, metadata, commandErr = s.remote.Command(ctx, command)
		return commandErr
	}); err != nil {
		return model.Event{}, err
	}
	return model.Event{
		SchemaVersion: model.SchemaVersion, PayloadVersion: 1, ID: event.ID,
		Sequence: event.Sequence, Time: event.Time, Actor: event.Actor, Type: event.Type,
		EntityID: event.EntityID, Data: event.Payload, PreviousHash: event.PreviousHash,
		Hash: event.Hash, Signature: command.Signature,
		KeyFingerprint: event.ActorKeyFingerprint,
		ServerReceipt:  metadata.Receipt, Consistency: metadata.Consistency,
		Connectivity: metadata.Connectivity,
	}, nil
}

// Register generates the principal credential and records the registration
// through the configured authoritative daemon.
func (s *Service) Register(actor, display string, pt model.PrincipalType) (model.Event, error) {
	if s.CheckSigner != nil {
		if err := s.CheckSigner(actor, pt); err != nil {
			return model.Event{}, err
		}
	}
	cfg, e := s.Store.Config()
	if e != nil {
		return model.Event{}, e
	}
	cred, e := identity.Generate(cfg.ProjectID, actor)
	if e != nil {
		return model.Event{}, e
	}
	payload := model.AgentRegistered{PublicKey: cred.PublicKey, PrincipalType: pt, DisplayName: display}

	st, stateErr := s.State()
	if stateErr != nil {
		return model.Event{}, stateErr
	}
	if _, exists := st.Agents[actor]; exists {
		return model.Event{}, errors.New("principal already exists")
	}
	event, e := s.executeRemoteWithCredential(cfg, actor, "agent.register", actor, payload, cred, 0)
	if e != nil {
		return model.Event{}, e
	}

	return event, s.saveNewPrincipal(cfg, cred, pt)
}

// saveNewPrincipal stores a just-registered principal's key and records its
// local profile, without selecting it.
func (s *Service) saveNewPrincipal(cfg store.Config, cred identity.Credential, pt model.PrincipalType) error {
	if e := s.Store.Credentials.Put(cred); e != nil {
		return fmt.Errorf("registration recorded but credential could not be stored: %w", e)
	}
	return s.saveProfile(cfg, cred.Actor, pt)
}

// saveProfile records actor's local profile without selecting it.
func (s *Service) saveProfile(cfg store.Config, actor string, pt model.PrincipalType) error {
	name := cfg.ProjectID + ":" + actor
	// Registration never selects the new profile: an agent signs only
	// through its launch binding or --actor (RFC 0051).
	if e := identity.UpdateUserConfig(func(user *identity.UserConfig) error {
		user.Profiles[name] = identity.Profile{Name: name, ProjectID: cfg.ProjectID, Actor: actor, ProjectRoot: s.Store.Root, PrincipalType: string(pt)}
		return nil
	}); e != nil {
		// The registration itself is already durably recorded above --
		// only the local profile-registry entry failed to save. Surface
		// this rather than discarding it silently: the whole managed
		// project lifecycle upgrade system (outbuild update apply,
		// project upgrade --all-known) depends on this registry to know
		// which projects exist at all, so a silently-lost entry here means
		// this project would never be reconciled automatically.
		return fmt.Errorf("registration recorded but could not save the identity profile registry entry: %w", e)
	}
	return nil
}

// DefaultGrantLifetime is how long a join grant stays redeemable unless the
// owner picks otherwise (RFC 0052).
const DefaultGrantLifetime = 30 * time.Minute

// Grant issues a single-use join grant for agent id and returns the join
// token to hand to that agent. Only the token's hash is recorded.
func (s *Service) Grant(actor, id string, role model.Role, scopes []string, lifetime time.Duration) (model.Event, string, error) {
	secret := make([]byte, 32)
	if _, err := rand.Read(secret); err != nil {
		return model.Event{}, "", err
	}
	token := base64.RawURLEncoding.EncodeToString(secret)
	sum := sha256.Sum256([]byte(token))
	payload := model.AgentGranted{
		Role: model.Role(strings.TrimSpace(string(role))), Scopes: scopes,
		SecretHash: hex.EncodeToString(sum[:]), ExpiresAt: time.Now().UTC().Add(lifetime).Truncate(time.Second),
	}
	event, err := s.Execute(actor, "agent.grant", id, payload)
	if err != nil {
		return model.Event{}, "", err
	}
	return event, token, nil
}

// Join redeems the grant for actor with token: it signs one agent.join
// event with actor's own key, which registers and activates actor with the
// grant's role and scope. It never reads another principal's credential,
// so the owner's key is never loaded (RFC 0052).
//
// The key is created or reused under a per-agent cross-process lock and
// stored before the event is sent, so concurrent joins share one key and a
// commit can never leave an agent whose private key was lost. A retry
// after a join that committed without reporting back is recognized only
// when actor is an AGENT registered by redeeming its grant with this very
// key; joined is then false.
func (s *Service) Join(actor, display, token string) (event model.Event, joined bool, err error) {
	if s.CheckSigner != nil {
		if err = s.CheckSigner(actor, model.PrincipalAgent); err != nil {
			return model.Event{}, false, err
		}
	}
	cfg, err := s.Store.Config()
	if err != nil {
		return model.Event{}, false, err
	}
	state, err := s.State()
	if err != nil {
		return model.Event{}, false, err
	}
	if _, exists := state.Agents[actor]; exists {
		// Only an agent that joined through its own grant can be a join to
		// recover; anyone else (the owner, a human, an agent registered
		// without a grant) is refused before any credential is read.
		if !joinedThroughGrant(state, actor) {
			return model.Event{}, false, errors.New("principal already exists")
		}
		cred, getErr := s.Store.Credentials.Get(cfg.ProjectID, actor)
		if getErr != nil || cred.PublicKey != state.Agents[actor].PublicKey {
			return model.Event{}, false, errors.New("principal already exists")
		}
		return model.Event{}, false, s.saveJoinedProfile(cfg, actor)
	}
	if strings.TrimSpace(token) == "" {
		return model.Event{}, false, errors.New("a join token is required; the owner prints it with `outbuild agent grant`")
	}
	cred, err := s.joinCredential(cfg.ProjectID, actor)
	if err != nil {
		return model.Event{}, false, err
	}
	payload := model.AgentJoined{PublicKey: cred.PublicKey, DisplayName: display, Secret: strings.TrimSpace(token)}
	event, err = s.executeRemoteWithCredential(cfg, actor, "agent.join", actor, payload, cred, 0)
	if err != nil {
		// A concurrent join with the same key may have committed first.
		if after, stateErr := s.State(); stateErr == nil && joinedThroughGrant(after, actor) && after.Agents[actor].PublicKey == cred.PublicKey {
			return model.Event{}, false, s.saveJoinedProfile(cfg, actor)
		}
		return model.Event{}, false, err
	}
	return event, true, s.saveJoinedProfile(cfg, actor)
}

// JoinProfileError reports that a join is confirmed, recorded by the
// authority or recovered as already enrolled, but this machine's profile
// entry could not be saved. Callers must keep anything the join depends
// on, such as stored Team access, and still report the error.
type JoinProfileError struct{ Err error }

func (e *JoinProfileError) Error() string { return e.Err.Error() }
func (e *JoinProfileError) Unwrap() error { return e.Err }

func (s *Service) saveJoinedProfile(cfg store.Config, actor string) error {
	if err := s.saveProfile(cfg, actor, model.PrincipalAgent); err != nil {
		return &JoinProfileError{Err: err}
	}
	return nil
}

// joinedThroughGrant reports whether actor is an AGENT whose grant was
// redeemed. It reads only project state, never a credential.
func joinedThroughGrant(state model.State, actor string) bool {
	agent, ok := state.Agents[actor]
	grant, granted := state.Grants[actor]
	return ok && granted && agent.PublicKey != "" &&
		agent.PrincipalType == model.PrincipalAgent && grant.Status == model.GrantStatusUsed
}

// joinCredential returns actor's stored key, creating and storing one if
// there is none, under the per-agent lock so concurrent joins agree.
func (s *Service) joinCredential(projectID, actor string) (identity.Credential, error) {
	unlock, err := identity.LockCredential(projectID, actor)
	if err != nil {
		return identity.Credential{}, fmt.Errorf("lock %s's key: %w", actor, err)
	}
	defer unlock()
	cred, err := s.Store.Credentials.Get(projectID, actor)
	if err == nil && cred.PublicKey != "" && cred.PrivateKey != "" {
		return cred, nil
	}
	if err != nil && !identity.IsMissingCredential(err) {
		return identity.Credential{}, fmt.Errorf("read %s's stored key: %w", actor, err)
	}
	if cred, err = identity.Generate(projectID, actor); err != nil {
		return identity.Credential{}, err
	}
	if err = s.Store.Credentials.Put(cred); err != nil {
		return identity.Credential{}, fmt.Errorf("could not store %s's new key, so nothing was sent and the grant is still unused: %w", actor, err)
	}
	return cred, nil
}

// CanSponsorRegistration reports whether actor is authorized to register a
// new agent under a different id on its behalf: an active ORCHESTRATOR-role
// principal, or any active HUMAN principal (which covers the project owner
// by construction — Register at init always creates it as PrincipalHuman).
// Self-registration (id == actor) never needs this check: every principal,
// registered or not, may always bootstrap its own identity.
func (s *Service) CanSponsorRegistration(actor string) (bool, error) {
	state, err := s.State()
	if err != nil {
		return false, err
	}
	principal, ok := state.Agents[actor]
	return ok && principal.Status == "ACTIVE" &&
		(principal.Role == model.RoleOrchestrator || principal.PrincipalType == model.PrincipalHuman), nil
}
func (s *Service) RotateKey(actor string) (model.Event, error) {
	if err := s.authorizeSigner(actor, "agent.rotate-key"); err != nil {
		return model.Event{}, err
	}
	cfg, e := s.Store.Config()
	if e != nil {
		return model.Event{}, e
	}
	old, e := identity.ResolveCredential(s.Store.Credentials, cfg.ProjectID, actor)
	if e != nil {
		return model.Event{}, e
	}
	next, e := identity.Generate(cfg.ProjectID, actor)
	if e != nil {
		return model.Event{}, e
	}
	payload := model.AgentKeyRotated{PublicKey: next.PublicKey, PreviousFingerprint: identity.Fingerprint(old.PublicKey)}
	raw, encodeErr := model.EncodePayload("agent.rotate-key", payload)
	if encodeErr != nil {
		return model.Event{}, encodeErr
	}
	command := controlplane.Command{
		ProjectID: cfg.ProjectID, Actor: actor, Type: "agent.rotate-key", EntityID: actor,
		Payload: raw, IdempotencyKey: uuid.NewString(), IssuedAt: time.Now().UTC(),
	}
	if encodeErr = command.Sign(old.PrivateKey); encodeErr != nil {
		return model.Event{}, encodeErr
	}
	if encodeErr = s.announce(command); encodeErr != nil {
		return model.Event{}, encodeErr
	}
	ctx, cancel := context.WithTimeout(context.Background(), controlplane.DefaultRequestTimeout)
	defer cancel()
	remoteEvent, metadata, remoteErr := s.remote.Command(ctx, command)
	if remoteErr != nil {
		return model.Event{}, remoteErr
	}
	ev := model.Event{
		SchemaVersion: model.SchemaVersion, PayloadVersion: 1, ID: remoteEvent.ID,
		Sequence: remoteEvent.Sequence, Time: remoteEvent.Time, Actor: remoteEvent.Actor,
		Type: remoteEvent.Type, EntityID: remoteEvent.EntityID, Data: remoteEvent.Payload,
		PreviousHash: remoteEvent.PreviousHash, Hash: remoteEvent.Hash, Signature: command.Signature,
		KeyFingerprint: remoteEvent.ActorKeyFingerprint, ServerReceipt: metadata.Receipt,
		Consistency: metadata.Consistency, Connectivity: metadata.Connectivity,
	}
	if e = s.Store.Credentials.Put(next); e != nil {
		return ev, fmt.Errorf("key rotation recorded but new credential could not be stored: %w", e)
	}
	return ev, nil
}

// ElevateKey enrolls a passphrase-protected signing key. The first key is
// authorized by the primary credential. Replacement requires access to the
// currently registered elevated key and its passphrase.
//
// The new key is saved in a pending slot before the request is sent, and the
// current key is replaced only after the event commits (RFC 0054). Both steps
// run under the same per-actor lock as Join.
func (s *Service) ElevateKey(actor, passphrase string) (model.Event, error) {
	if err := s.authorizeSigner(actor, "agent.elevate-key"); err != nil {
		return model.Event{}, err
	}
	cfg, e := s.Store.Config()
	if e != nil {
		return model.Event{}, e
	}
	state, e := s.State()
	if e != nil {
		return model.Event{}, e
	}
	existingKey := state.Agents[actor].ElevatedPublicKey
	var signer identity.Credential
	if existingKey == "" {
		signer, e = identity.ResolveCredential(s.Store.Credentials, cfg.ProjectID, actor)
	} else {
		signer, e = s.elevatedCredential(cfg.ProjectID, actor)
		if e == nil {
			if signer.PublicKey != existingKey {
				return model.Event{}, fmt.Errorf("the stored elevated key for %q does not match this project's current key", actor)
			}
			signer, e = s.decryptElevatedKey(signer, SigningContext{ProjectID: cfg.ProjectID, Actor: actor, Action: "agent.elevate-key", Target: actor}, "replacing the current elevated key", "")
		}
	}
	if e != nil {
		return model.Event{}, e
	}
	elevated, e := identity.GenerateEncrypted(cfg.ProjectID, identity.ElevatedActor(actor), passphrase)
	if e != nil {
		return model.Event{}, e
	}
	unlock, e := identity.LockCredential(cfg.ProjectID, actor)
	if e != nil {
		return model.Event{}, fmt.Errorf("lock %s's key: %w", actor, e)
	}
	defer unlock()
	if e = s.savePendingElevatedKey(actor, existingKey, elevated); e != nil {
		return model.Event{}, e
	}
	payload := model.AgentElevatedKeyRegistered{PublicKey: elevated.PublicKey}
	event, e := s.executeRemoteWithCredential(cfg, actor, "agent.elevate-key", actor, payload, signer, 0)
	if e != nil {
		if definitelyNotCommitted(e) {
			_ = s.Store.Credentials.Delete(cfg.ProjectID, identity.PendingElevatedActor(actor))
		}
		return model.Event{}, e
	}
	return event, s.confirmElevatedKey(cfg.ProjectID, actor, elevated.PublicKey)
}

// DeleteProjectResult reports exactly what DeleteProject did, itemized --
// see RFC 0020. If RemoteDeleted is true but a later step fails, remote
// state is already, correctly, gone (nothing can undo that); the result
// still reports it faithfully alongside whatever local cleanup did or
// didn't finish, rather than presenting a false full success or a false
// full failure.
type DeleteProjectResult struct {
	ProjectID        string   `json:"project_id"`
	RuntimeMode      string   `json:"runtime_mode"`
	RemoteDeleted    bool     `json:"remote_deleted"`
	DaemonStopped    bool     `json:"daemon_stopped"`
	KeyringRemoved   []string `json:"keyring_removed,omitempty"`
	ProfilesRemoved  []string `json:"profiles_removed,omitempty"`
	RuntimeRemoved   bool     `json:"runtime_removed"`
	BootstrapRemoved bool     `json:"bootstrap_removed"`
	Warnings         []string `json:"warnings,omitempty"`
}

// DeleteProject permanently destroys the project this Service is opened
// against -- local runtime state always, and (in service mode) this
// project's entire row set on the shared authority too. See RFC 0020.
// OWNER-only, checked from live state, not just client-side trust;
// requires a registered elevated key; confirmDirectoryName must equal the
// project root's actual directory name (filepath.Base(s.Store.Root)) --
// the CLI/TUI's own typed-confirmation step, enforced here once centrally
// rather than trusted from every call site. Deliberately the directory
// name, not the internal project ID: the ID is an opaque generated UUID
// nobody has memorized, so typing it back would just mean copying it from
// the very screen that already displays it -- brittle to transcribe
// exactly and no more likely to be actually *read* than any other string.
// The directory name is something the human already knows without
// looking anything up (it's the folder they're standing in), and is
// exactly as effective at catching "right person, wrong project" -- the
// one mistake this step exists to catch, distinct from what the
// passphrase below proves. There is no automatic backup: by explicit
// design, this is unrecoverable.
//
// Ordering matters: remote deletion (service mode only) happens first,
// before anything local is touched, because local state is the only
// record that a retry is even needed -- it must never be discarded before
// remote deletion is confirmed. The daemon is stopped next, before any
// local file removal, because the daemon (personal mode especially) may
// still hold the runtime directory's files open.
func ambiguousDeleteResult(err error) bool {
	var controlErr *controlplane.Error
	return errors.As(err, &controlErr) &&
		(controlErr.Code == controlplane.CodeOffline || controlErr.Code == controlplane.CodeUnavailable)
}

func (s *Service) DeleteProject(actor, passphrase, confirmDirectoryName string, confirmed DeletionTarget) (DeleteProjectResult, error) {
	if err := s.authorizeSigner(actor, "project.delete"); err != nil {
		return DeleteProjectResult{}, err
	}
	cfg, err := s.confirmedConfig(confirmed)
	if err != nil {
		return DeleteProjectResult{}, err
	}
	result := DeleteProjectResult{ProjectID: cfg.ProjectID, RuntimeMode: cfg.RuntimeMode}
	state, err := s.State()
	if err != nil {
		return DeleteProjectResult{}, err
	}
	if state.Agents[actor].Role != model.RoleOwner {
		return DeleteProjectResult{}, fmt.Errorf("project delete: only the project owner can delete a project (actor: %s)", actor)
	}
	directoryName := confirmed.DirectoryName
	if confirmDirectoryName != directoryName {
		return DeleteProjectResult{}, fmt.Errorf("project delete: typed confirmation %q does not match the project directory name %q", confirmDirectoryName, directoryName)
	}
	elevated, err := s.elevatedCredential(cfg.ProjectID, actor)
	if err != nil {
		return DeleteProjectResult{}, fmt.Errorf(
			"project delete: %s has no registered elevated key -- run `outbuild agent elevate-key` first: %w", actor, err)
	}
	credential, err := s.decryptElevatedKey(elevated, SigningContext{ProjectID: cfg.ProjectID, Actor: actor, Action: "project.delete", Target: cfg.ProjectID}, "deleting project "+cfg.ProjectID, passphrase)
	if err != nil {
		return DeleteProjectResult{}, err
	}
	// The passphrase prompt can stay open for minutes, so check again right
	// before signing (RFC 0054). Signing and routing use this checked copy.
	if cfg, err = s.confirmedConfig(confirmed); err != nil {
		return DeleteProjectResult{}, err
	}
	command := controlplane.Command{
		ProjectID: cfg.ProjectID, Actor: actor, Type: "project.delete", EntityID: cfg.ProjectID,
		IdempotencyKey: uuid.NewString(), IssuedAt: time.Now().UTC(),
	}
	if err = command.Sign(credential.PrivateKey); err != nil {
		return DeleteProjectResult{}, err
	}
	ctx, cancel := context.WithTimeout(context.Background(), controlplane.DefaultRequestTimeout)
	defer cancel()
	if cfg.RuntimeMode == "service" {
		client, clientErr := remote.ForProject(cfg.AuthorityURL, controlplane.DefaultRequestTimeout, cfg.ProjectID, strings.TrimSpace(os.Getenv("OUTBUILD_AUTHORITY_TOKEN")), s.Store.Credentials)
		if clientErr != nil {
			return DeleteProjectResult{}, clientErr
		}
		capabilities, capsErr := client.Capabilities(ctx)
		if capsErr != nil {
			return DeleteProjectResult{}, fmt.Errorf("project delete: checking authority capabilities: %w", capsErr)
		}
		if schemaVersion, _ := capabilities["schema_version"].(float64); schemaVersion < 4 {
			return DeleteProjectResult{}, errors.New(
				"project delete: the authority server does not yet support project deletion -- it needs upgrading first")
		}
		if err = s.announce(command); err != nil {
			return DeleteProjectResult{}, err
		}
		deleteErr := client.DeleteProject(ctx, command)
		if schemaVersion, _ := capabilities["schema_version"].(float64); schemaVersion >= 10 && ambiguousDeleteResult(deleteErr) {
			// A disconnected response can hide a committed DELETE. The
			// authority recognizes this exact signed request, so re-send it
			// with a fresh timeout rather than guessing from a missing project.
			retryCtx, retryCancel := context.WithTimeout(context.Background(), controlplane.DefaultRequestTimeout)
			deleteErr = client.DeleteProject(retryCtx, command)
			retryCancel()
		}
		if deleteErr != nil {
			return DeleteProjectResult{}, fmt.Errorf("project delete: %w", deleteErr)
		}
		result.RemoteDeleted = true
	} else if err = s.announce(command); err != nil {
		return DeleteProjectResult{}, err
	}
	// Any shared data is gone. If this folder now belongs to something else,
	// leave everything local alone and say so.
	if current, changedErr := s.confirmedConfig(confirmed); changedErr != nil {
		result.Warnings = append(result.Warnings, "local cleanup stopped: "+changedErr.Error())
		return result, nil
	} else {
		cfg = current
	}

	// Everything below is local cleanup. Remote state (if any) is already
	// gone at this point and cannot be undone -- failures from here on are
	// reported as warnings on a still-successful result, not returned as
	// errors, so a partial local cleanup is never mistaken for "nothing
	// happened, safe to retry the whole thing."
	daemonStopped, stopErr := projectlifecycle.StopDaemon(ctx, cfg)
	if stopErr != nil {
		result.Warnings = append(result.Warnings, "stop daemon: "+stopErr.Error())
	}
	result.DaemonStopped = daemonStopped

	actors := make(map[string]bool)
	for id := range state.Agents {
		actors[id] = true
	}
	var removedProfiles []identity.Profile
	if updateErr := identity.UpdateUserConfig(func(config *identity.UserConfig) error {
		*config, removedProfiles = config.RemoveProfilesForProject(cfg.ProjectID)
		return nil
	}); updateErr != nil {
		result.Warnings = append(result.Warnings, "update local identity profiles: "+updateErr.Error())
	}
	for _, p := range removedProfiles {
		actors[p.Actor] = true
		result.ProfilesRemoved = append(result.ProfilesRemoved, p.Name)
	}
	for id := range actors {
		if deleteErr := s.Store.Credentials.Delete(cfg.ProjectID, id); deleteErr == nil {
			result.KeyringRemoved = append(result.KeyringRemoved, id)
		}
		if deleteErr := s.Store.Credentials.Delete(cfg.ProjectID, identity.ElevatedActor(id)); deleteErr == nil {
			result.KeyringRemoved = append(result.KeyringRemoved, identity.ElevatedActor(id))
		}
		_ = s.Store.Credentials.Delete(cfg.ProjectID, identity.PendingElevatedActor(id))
	}
	for _, account := range []string{identity.PersonalAuthorityActor, identity.AuthorityAccessActor} {
		if deleteErr := s.Store.Credentials.Delete(cfg.ProjectID, account); deleteErr == nil {
			result.KeyringRemoved = append(result.KeyringRemoved, account)
		}
	}
	cachePath := strings.TrimSpace(os.Getenv("OUTBUILD_CACHE_PATH"))
	if cachePath == "" {
		if configDir, cfgErr := identity.ConfigDir(); cfgErr == nil {
			cachePath = filepath.Join(configDir, "cache.db")
		}
	}
	if cachePath != "" {
		if purgeErr := localcache.PurgeProject(cachePath, cfg.ProjectID); purgeErr != nil {
			result.Warnings = append(result.Warnings, "purge local cache: "+purgeErr.Error())
		}
	}
	sort.Strings(result.KeyringRemoved)
	sort.Strings(result.ProfilesRemoved)

	// Files are removed from the confirmed folder itself, never through a path
	// that may have come to point elsewhere since.
	if _, changedErr := s.confirmedConfig(confirmed); changedErr != nil {
		result.Warnings = append(result.Warnings, "local files kept: "+changedErr.Error())
		return result, nil
	}
	if removeErr := removeRuntimeDirectoryWithRetry(filepath.Join(confirmed.Root, store.Runtime)); removeErr != nil {
		result.Warnings = append(result.Warnings, "remove runtime directory: "+removeErr.Error())
	} else {
		result.RuntimeRemoved = true
	}
	if removeErr := os.Remove(filepath.Join(confirmed.Root, store.Bootstrap)); removeErr != nil && !os.IsNotExist(removeErr) {
		result.Warnings = append(result.Warnings, "remove "+store.Bootstrap+": "+removeErr.Error())
	} else {
		result.BootstrapRemoved = true
	}
	// Best-effort: a project deleted before ever reconciling past the
	// ManagedFilesVersion 1->2 migration (RFC 0031) can still be carrying
	// the pre-rename bootstrap file. Deletion must not require every prior
	// migration to have already run, so this tolerates it being absent
	// without affecting result.BootstrapRemoved either way.
	//
	// Codex review, 2026-09-05: this used to run unconditionally for
	// every project regardless of whether it ever actually used
	// LegacyBootstrap -- a project already at the current
	// ManagedFilesVersion that happens to have an unrelated third-party
	// .agents file left by other tooling would have had it silently
	// deleted here. Only remove it when cfg confirms this project's own
	// managed files genuinely predate the rename.
	if legacy := filepath.Join(confirmed.Root, store.LegacyBootstrap); cfg.ManagedFilesVersion < store.LegacyBootstrapManagedFilesVersion {
		// Only a regular file there is the old bootstrap; a .agents
		// directory holds agent skills (RFC 0053).
		if info, err := os.Lstat(legacy); err == nil && info.Mode().IsRegular() {
			_ = os.Remove(legacy)
		}
	}
	return result, nil
}

// removeRuntimeDirectoryWithRetry retries os.RemoveAll briefly instead of
// failing on the first attempt. StopDaemon above confirms the daemon stops
// answering health checks, but that only proves its HTTP listener closed --
// the personal-authority SQLite file underneath (internal/daemon/run.go)
// is closed by a deferred Close() that only runs once Run() itself
// returns, strictly after the health check already started failing. POSIX
// allows unlinking a still-open file outright, so this race never
// surfaces there; Windows refuses to remove a file another process still
// has open at all ("The process cannot access the file because it is
// being used by another process"), confirmed live in CI. The retry
// budget roughly matches internal/daemon's own daemonShutdownTimeout (10s)
// -- generous for the rare slow case, a no-op cost everywhere else since
// it returns on the first successful attempt.
func removeRuntimeDirectoryWithRetry(path string) error {
	var lastErr error
	for attempt := 0; attempt < 40; attempt++ {
		if lastErr = os.RemoveAll(path); lastErr == nil {
			return nil
		}
		time.Sleep(300 * time.Millisecond)
	}
	return lastErr
}

func (s *Service) AddArtifact(actor, path string) (model.Event, error) {
	return s.addArtifact(actor, path, os.Open)
}

// AddProjectArtifact imports a file from this project. An MCP caller can
// supply either a project-relative path or an absolute path inside it.
func (s *Service) AddProjectArtifact(actor, path string) (model.Event, error) {
	if path == "" {
		return model.Event{}, errors.New("artifact path is required")
	}
	root, err := os.OpenRoot(s.Store.Root)
	if err != nil {
		return model.Event{}, err
	}
	defer root.Close()
	if filepath.IsAbs(path) {
		if path, err = filepath.Rel(s.Store.Root, path); err != nil {
			return model.Event{}, err
		}
	}
	if !filepath.IsLocal(path) {
		return model.Event{}, errors.New("artifact path must be inside this project")
	}
	return s.addArtifact(actor, path, root.Open)
}

func (s *Service) addArtifact(actor, path string, open func(string) (*os.File, error)) (model.Event, error) {
	if err := s.authorizeSigner(actor, "artifact.add"); err != nil {
		return model.Event{}, err
	}
	cfg, err := s.Store.Config()
	if err != nil {
		return model.Event{}, err
	}
	file, err := open(path)
	if err != nil {
		return model.Event{}, err
	}
	defer file.Close()
	settings := model.DefaultProjectSettings()
	if state, stateErr := s.State(); stateErr == nil {
		settings = model.EffectiveProjectSettings(state.ProjectSettings)
	} else if cfg.ArtifactLimitBytes > 0 {
		settings.ArtifactLimitBytes = cfg.ArtifactLimitBytes
	}
	limit := settings.ArtifactLimitBytes
	if limit < math.MaxInt64 {
		limit++
	}
	body, err := io.ReadAll(io.LimitReader(file, limit))
	if err != nil {
		return model.Event{}, err
	}
	size := int64(len(body))
	if size > settings.ArtifactLimitBytes {
		return model.Event{}, fmt.Errorf("artifact exceeds the project limit of %d bytes", settings.ArtifactLimitBytes)
	}
	hash := sha256.Sum256(body)
	sum := hex.EncodeToString(hash[:])
	dst := filepath.Join(s.Store.Root, store.Runtime, "artifacts", "sha256", sum)
	if err = os.WriteFile(dst, body, 0600); err != nil {
		return model.Event{}, err
	}
	mediaType := mime.TypeByExtension(filepath.Ext(path))
	if mediaType == "" {
		mediaType = "application/octet-stream"
	}
	return s.Execute(actor, "artifact.add", sum, model.ArtifactAdded{SHA256: sum, Size: size, Name: filepath.Base(path), MediaType: mediaType, Storage: "local"})
}

func (s *Service) Archive(actor string) (model.Event, error) {
	st, e := s.State()
	if e != nil {
		return model.Event{}, e
	}
	before := time.Now().UTC().Add(-7 * 24 * time.Hour)
	ids := []string{}
	for id, t := range st.Tasks {
		if t.CompletedAt != nil && t.CompletedAt.Before(before) && !t.Archived {
			ids = append(ids, id)
		}
	}
	sort.Strings(ids)
	return s.Execute(actor, "archive.run", "archive", model.ArchiveRun{Before: before, TaskIDs: ids})
}
func (s *Service) ExportJSONL(w io.Writer) error {
	if e := s.Verify(0, 0); e != nil {
		return e
	}
	enc := json.NewEncoder(w)
	cursor := ""
	for {
		page, e := s.History(controlplane.PageRequest{Cursor: cursor, Limit: controlplane.MaxPageSize})
		if e != nil {
			return e
		}
		for _, record := range page.Items {
			if e = enc.Encode(record); e != nil {
				return e
			}
		}
		if page.NextCursor == "" {
			return nil
		}
		cursor = page.NextCursor
	}
}
func (s *Service) ExportMarkdown(w io.Writer) error {
	st, e := s.State()
	if e != nil {
		return e
	}
	fmt.Fprintf(w, "# OutBuild audit report\n\nIntegrity: **%t** · Events: %d · Head: `%s`\n\n## Tasks\n\n", st.Integrity.Verified, st.Integrity.EventCount, st.Integrity.Head)
	for _, id := range SortedKeys(st.Tasks) {
		t := st.Tasks[id]
		fmt.Fprintf(w, "- **%s** — %s · owner: %s · resources: %s\n", id, t.Status, t.Owner, strings.Join(t.Resources, ", "))
	}
	fmt.Fprint(w, "\n## Decisions\n\n")
	for _, id := range SortedKeys(st.Documents) {
		d := st.Documents[id]
		isDecision := false
		for _, tag := range d.Tags {
			if tag == "decision" {
				isDecision = true
			}
		}
		if isDecision {
			fmt.Fprintf(w, "- **%s** — %s: %s\n", id, d.Title, d.Body)
		}
	}
	return nil
}
func SortedKeys[V any](m map[string]V) []string {
	o := make([]string, 0, len(m))
	for k := range m {
		o = append(o, k)
	}
	sort.Strings(o)
	return o
}
