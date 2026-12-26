package service

import (
	"errors"
	"fmt"
	"path/filepath"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/identity"
	"github.com/DhanushSantosh/OutBuild/internal/store"
)

// SigningContext says exactly what one signature is for.
type SigningContext struct {
	ProjectID string
	Actor     string
	Action    string
	Target    string
}

// SigningSession lets a trusted caller, such as the Mac app, collect
// passphrases and follow a request without reading prompt text (RFC 0054).
type SigningSession interface {
	// Passphrase returns the passphrase of the elevated key for request.
	Passphrase(request SigningContext) (string, error)
	// Submitting runs after a request is signed and before it is sent. An
	// error stops the request, so nothing is sent that the caller cannot
	// look up afterwards.
	Submitting(request SigningContext, idempotencyKey string) error
}

func (s *Service) announce(command controlplane.Command) error {
	if s.Signing == nil {
		return nil
	}
	if err := s.Signing.Submitting(SigningContext{
		ProjectID: command.ProjectID, Actor: command.Actor, Action: command.Type, Target: command.EntityID,
	}, command.IdempotencyKey); err != nil {
		return &notSentError{err}
	}
	return nil
}

// notSentError reports that a signed request was stopped before it was sent.
type notSentError struct{ err error }

func (e *notSentError) Error() string { return "nothing was sent: " + e.err.Error() }
func (e *notSentError) Unwrap() error { return e.err }

// pendingKeyWindow is how long an unanswered key request could still commit.
// The authority refuses a command issued more than CommandClockSkew before its
// own clock, and that clock may itself run behind by as much.
const pendingKeyWindow = 2 * controlplane.CommandClockSkew

// elevatedCredential returns actor's elevated key. If an earlier enrollment or
// replacement committed without finishing here, its pending key is the current
// one: it is returned, and moved into place when possible.
func (s *Service) elevatedCredential(projectID, actor string) (identity.Credential, error) {
	current, err := s.Store.Credentials.Get(projectID, identity.ElevatedActor(actor))
	pending, pendingErr := s.Store.Credentials.Get(projectID, identity.PendingElevatedActor(actor))
	if pendingErr != nil {
		return current, err
	}
	state, stateErr := s.State()
	if stateErr != nil || pending.PublicKey == "" || state.Agents[actor].ElevatedPublicKey != pending.PublicKey {
		return current, err
	}
	unlock, lockErr := identity.LockCredential(projectID, actor)
	if lockErr != nil {
		return promoted(pending, actor), nil
	}
	defer unlock()
	// Another command may have finished the job while this one waited.
	if again, getErr := s.Store.Credentials.Get(projectID, identity.PendingElevatedActor(actor)); getErr == nil && again.PublicKey == pending.PublicKey {
		_ = s.promotePendingElevatedKey(projectID, actor, pending)
	}
	return promoted(pending, actor), nil
}

func promoted(pending identity.Credential, actor string) identity.Credential {
	pending.Actor = identity.ElevatedActor(actor)
	pending.CreatedAt = time.Time{}
	return pending
}

// promotePendingElevatedKey makes pending the current key. The pending copy is
// removed only once the current one is stored. The caller holds actor's lock.
func (s *Service) promotePendingElevatedKey(projectID, actor string, pending identity.Credential) error {
	if err := s.Store.Credentials.Put(promoted(pending, actor)); err != nil {
		return err
	}
	_ = s.Store.Credentials.Delete(projectID, identity.PendingElevatedActor(actor))
	return nil
}

// savePendingElevatedKey stores next before its request is sent. registered is
// the public key the project had when this command started. The caller holds
// actor's lock.
func (s *Service) savePendingElevatedKey(actor, registered string, next identity.Credential) error {
	state, err := s.State()
	if err != nil {
		return err
	}
	if state.Agents[actor].ElevatedPublicKey != registered {
		return &controlplane.Error{Code: controlplane.CodeConflict,
			Message: "the elevated key changed while this command was waiting; nothing was sent, start again"}
	}
	earlier, err := s.Store.Credentials.Get(next.ProjectID, identity.PendingElevatedActor(actor))
	switch {
	case err == nil && registered != "" && earlier.PublicKey == registered:
		if err = s.promotePendingElevatedKey(next.ProjectID, actor, earlier); err != nil {
			return fmt.Errorf("finish the earlier key setup first: %w", err)
		}
	case err == nil:
		// The earlier request had no answer. Its key must survive until that
		// request can no longer commit and a fresh read shows that it did not.
		if wait := pendingKeyWindow - time.Since(earlier.CreatedAt); wait > 0 {
			return &controlplane.Error{Code: controlplane.CodeConflict,
				Message: fmt.Sprintf("an earlier key setup may still finish; nothing was sent, try again in %s", wait.Round(time.Second))}
		}
		if state.Integrity.Consistency == "CACHED" {
			return &controlplane.Error{Code: controlplane.CodeOffline,
				Message: "an earlier key setup is unresolved and the authority is offline; nothing was sent"}
		}
	case !identity.IsMissingCredential(err):
		return fmt.Errorf("read %s's pending key: %w", actor, err)
	}
	next.Actor = identity.PendingElevatedActor(actor)
	next.CreatedAt = time.Now().UTC()
	if err = s.Store.Credentials.Put(next); err != nil {
		return fmt.Errorf("could not store %s's new elevated key, so nothing was sent: %w", actor, err)
	}
	return nil
}

// confirmElevatedKey finishes a committed setup and reports whether this
// machine can use the key. A pending key counts: elevatedCredential finds it.
// The caller holds actor's lock.
func (s *Service) confirmElevatedKey(projectID, actor, publicKey string) error {
	pending, err := s.Store.Credentials.Get(projectID, identity.PendingElevatedActor(actor))
	if err == nil && pending.PublicKey == publicKey {
		_ = s.promotePendingElevatedKey(projectID, actor, pending)
	}
	for _, account := range []string{identity.ElevatedActor(actor), identity.PendingElevatedActor(actor)} {
		if stored, getErr := s.Store.Credentials.Get(projectID, account); getErr == nil && stored.PublicKey == publicKey {
			return nil
		}
	}
	return identity.ErrElevatedKeyNotStored
}

// ElevatedKeyStatus says whether the project has an elevated key for an actor and
// whether this machine holds it. PublicKey names the registered key, so a caller
// can tell it from one that replaced it.
type ElevatedKeyStatus struct {
	Registered bool   `json:"registered"`
	Ready      bool   `json:"ready"`
	PublicKey  string `json:"public_key,omitempty"`
}

// ElevatedKeyStatus compares the project's current elevated key for actor with
// the ones stored here. It signs nothing, but it does finish an interrupted
// setup when the pending key turns out to be the registered one.
func (s *Service) ElevatedKeyStatus(actor string) (ElevatedKeyStatus, error) {
	cfg, err := s.Store.Config()
	if err != nil {
		return ElevatedKeyStatus{}, err
	}
	state, err := s.State()
	if err != nil {
		return ElevatedKeyStatus{}, err
	}
	if state.Integrity.Consistency == "CACHED" {
		return ElevatedKeyStatus{}, &controlplane.Error{Code: controlplane.CodeOffline,
			Message: "the authority is offline, so the registered elevated key could not be checked"}
	}
	registered := state.Agents[actor].ElevatedPublicKey
	if registered == "" {
		return ElevatedKeyStatus{}, nil
	}
	stored, err := s.elevatedCredential(cfg.ProjectID, actor)
	if err != nil && !identity.IsMissingCredential(err) {
		return ElevatedKeyStatus{}, fmt.Errorf("read %s's elevated key: %w", actor, err)
	}
	return ElevatedKeyStatus{Registered: true, Ready: err == nil && stored.PublicKey == registered, PublicKey: registered}, nil
}

// definitelyNotCommitted reports that the request was never sent, or that the
// authority answered and refused, so it cannot have taken effect.
func definitelyNotCommitted(err error) bool {
	var notSent *notSentError
	if errors.As(err, &notSent) {
		return true
	}
	var controlErr *controlplane.Error
	if !errors.As(err, &controlErr) {
		return false
	}
	switch controlErr.Code {
	case controlplane.CodeValidation, controlplane.CodeAuthorization, controlplane.CodeConflict,
		controlplane.CodeStalePrecondition, controlplane.CodeIntegrity:
		return true
	}
	return false
}

// DeletionTarget is what a person confirms before deleting a project.
type DeletionTarget struct {
	ProjectID     string
	Root          string
	DirectoryName string
	Owner         string
	RuntimeMode   string
	AuthorityURL  string
}

// DeletionTarget reads the project this Service would delete right now.
func (s *Service) DeletionTarget() (DeletionTarget, error) {
	_, target, err := s.readDeletionTarget()
	return target, err
}

// readDeletionTarget returns the target together with the configuration it was
// built from. The folder is resolved first, so both describe the same one even
// if a symlink moves.
func (s *Service) readDeletionTarget() (store.Config, DeletionTarget, error) {
	root, err := filepath.Abs(s.Store.Root)
	if err != nil {
		return store.Config{}, DeletionTarget{}, err
	}
	name := filepath.Base(root)
	if root, err = filepath.EvalSymlinks(root); err != nil {
		return store.Config{}, DeletionTarget{}, err
	}
	cfg, err := store.Open(root).Config()
	if err != nil {
		return store.Config{}, DeletionTarget{}, err
	}
	return cfg, DeletionTarget{ProjectID: cfg.ProjectID, Root: root, DirectoryName: name, Owner: cfg.Owner,
		RuntimeMode: cfg.RuntimeMode, AuthorityURL: cfg.AuthorityURL}, nil
}

// confirmedConfig reads the configuration once, checks it against what the
// person confirmed, and returns that same copy. Callers must act on the
// returned value and not read the configuration again.
func (s *Service) confirmedConfig(confirmed DeletionTarget) (store.Config, error) {
	cfg, current, err := s.readDeletionTarget()
	if err != nil {
		return store.Config{}, err
	}
	if current != confirmed {
		return store.Config{}, &controlplane.Error{Code: controlplane.CodeConflict,
			Message: "project delete: the project's details changed after it was confirmed; review them and start again"}
	}
	return cfg, nil
}
