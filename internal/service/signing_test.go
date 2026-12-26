package service_test

import (
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/failure"
	"github.com/DhanushSantosh/OutBuild/internal/identity"
	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/DhanushSantosh/OutBuild/internal/service"
	"github.com/DhanushSantosh/OutBuild/internal/store"
	"github.com/DhanushSantosh/OutBuild/internal/testsupport"
)

// refusingStore fails to save the accounts it is told to.
type refusingStore struct {
	identity.Store
	refuse map[string]bool
}

func (r refusingStore) Put(c identity.Credential) error {
	if r.refuse[c.Actor] {
		return errors.New("credential store is full")
	}
	return r.Store.Put(c)
}

type recordingSession struct {
	passphrase string
	refuse     error
	requests   []service.SigningContext
}

func (r *recordingSession) Passphrase(service.SigningContext) (string, error) {
	return r.passphrase, nil
}

func (r *recordingSession) Submitting(request service.SigningContext, _ string) error {
	r.requests = append(r.requests, request)
	return r.refuse
}

func projectID(t *testing.T, s *service.Service) string {
	t.Helper()
	cfg, err := s.Store.Config()
	if err != nil {
		t.Fatal(err)
	}
	return cfg.ProjectID
}

func registeredKey(t *testing.T, s *service.Service) string {
	t.Helper()
	state, err := s.State()
	if err != nil {
		t.Fatal(err)
	}
	return state.Agents["owner"].ElevatedPublicKey
}

func requireUsable(t *testing.T, s *service.Service, approval, passphrase string) {
	t.Helper()
	must(t, s, "owner", "approval.request", approval, model.ApprovalRequested{Action: "ship", Tier: "HUMAN", Reason: "test", ExpiresAt: inAnHour()})
	if _, err := s.ExecuteWithPassphrase("owner", "approval.approve", approval, model.ApprovalResponse{}, passphrase); err != nil {
		t.Fatalf("the elevated key is not usable: %v", err)
	}
}

func TestElevateKeySendsNothingWhenTheKeyCannotBeSaved(t *testing.T) {
	s := setup(t)
	s.Store.Credentials = refusingStore{s.Store.Credentials, map[string]bool{identity.PendingElevatedActor("owner"): true}}
	if _, err := s.ElevateKey("owner", "first"); err == nil || !strings.Contains(err.Error(), "nothing was sent") {
		t.Fatalf("expected the save failure to stop the request, got %v", err)
	}
	if key := registeredKey(t, s); key != "" {
		t.Fatal("a key was registered that was never saved")
	}
}

// TestElevateKeySurvivesAFailedFinalSave covers the lockout RFC 0054 closes: the
// new key used to be saved only after it was registered, so a failure there left
// the project expecting a key nobody had.
func TestElevateKeySurvivesAFailedFinalSave(t *testing.T) {
	s := setup(t)
	working := s.Store.Credentials
	if _, err := s.ElevateKey("owner", "first"); err != nil {
		t.Fatal(err)
	}
	s.Store.Credentials = refusingStore{working, map[string]bool{identity.ElevatedActor("owner"): true}}
	s.PassphrasePrompt = func(string) (string, error) { return "first", nil }
	if _, err := s.ElevateKey("owner", "second"); err != nil {
		t.Fatalf("the pending key is usable, so the setup succeeded: %v", err)
	}
	requireUsable(t, s, "while-pending", "second")

	s.Store.Credentials = working
	requireUsable(t, s, "after-recovery", "second")
	if _, err := working.Get(projectID(t, s), identity.PendingElevatedActor("owner")); !identity.IsMissingCredential(err) {
		t.Fatalf("recovery must clear the pending key, got %v", err)
	}
	current, err := working.Get(projectID(t, s), identity.ElevatedActor("owner"))
	if err != nil || current.PublicKey != registeredKey(t, s) || !current.CreatedAt.IsZero() {
		t.Fatalf("recovery did not make the pending key current: %+v %v", current.Actor, err)
	}
}

func TestElevateKeyKeepsAnUnresolvedPendingKey(t *testing.T) {
	s := setup(t)
	pending, err := identity.GenerateEncrypted(projectID(t, s), identity.PendingElevatedActor("owner"), "earlier")
	if err != nil {
		t.Fatal(err)
	}
	pending.CreatedAt = time.Now().UTC()
	if err = s.Store.Credentials.Put(pending); err != nil {
		t.Fatal(err)
	}
	if _, err = s.ElevateKey("owner", "next"); err == nil || failure.Code(err) != string(controlplane.CodeConflict) {
		t.Fatalf("a request that may still commit must block another, got %v", err)
	}
	kept, err := s.Store.Credentials.Get(pending.ProjectID, pending.Actor)
	if err != nil || kept.PublicKey != pending.PublicKey {
		t.Fatalf("the pending key was overwritten: %v", err)
	}

	pending.CreatedAt = time.Now().UTC().Add(-3 * controlplane.CommandClockSkew)
	if err = s.Store.Credentials.Put(pending); err != nil {
		t.Fatal(err)
	}
	if _, err = s.ElevateKey("owner", "next"); err != nil {
		t.Fatalf("a request that can no longer commit must not block another: %v", err)
	}
	requireUsable(t, s, "after-expiry", "next")
}

func TestOverlappingEnrollmentsKeepOneUsableKey(t *testing.T) {
	s := setup(t)
	passphrases := []string{"one", "two", "three"}
	results := make([]error, len(passphrases))
	var group sync.WaitGroup
	for index, passphrase := range passphrases {
		group.Add(1)
		go func() {
			defer group.Done()
			_, results[index] = s.ElevateKey("owner", passphrase)
		}()
	}
	group.Wait()
	winner := ""
	for index, err := range results {
		if err == nil && winner == "" {
			winner = passphrases[index]
		} else if err == nil {
			t.Fatal("two first enrollments succeeded")
		}
	}
	if winner == "" {
		t.Fatalf("no enrollment succeeded: %v", results)
	}
	requireUsable(t, s, "after-race", winner)
}

func TestSigningSessionCanStopARequestBeforeItIsSent(t *testing.T) {
	s := setup(t)
	session := &recordingSession{refuse: errors.New("the app went away")}
	s.Signing = session
	if _, err := s.ElevateKey("owner", "first"); err == nil || !strings.Contains(err.Error(), "nothing was sent") {
		t.Fatalf("expected the request to stop, got %v", err)
	}
	if registeredKey(t, s) != "" {
		t.Fatal("the request was sent anyway")
	}
	want := service.SigningContext{ProjectID: projectID(t, s), Actor: "owner", Action: "agent.elevate-key", Target: "owner"}
	if len(session.requests) != 1 || session.requests[0] != want {
		t.Fatalf("unexpected request: %+v", session.requests)
	}
	// Nothing was sent, so the unsent key must not block the next attempt.
	session.refuse = nil
	if _, err := s.ElevateKey("owner", "second"); err != nil {
		t.Fatal(err)
	}
	requireUsable(t, s, "after-stop", "second")
}

func TestWrongPassphraseHasItsOwnCodeAndSendsNothing(t *testing.T) {
	s := setup(t)
	if _, err := s.ElevateKey("owner", "right"); err != nil {
		t.Fatal(err)
	}
	must(t, s, "owner", "approval.request", "a", model.ApprovalRequested{Action: "ship", Tier: "HUMAN", Reason: "test", ExpiresAt: inAnHour()})
	session := &recordingSession{passphrase: "wrong"}
	s.Signing = session
	_, err := s.Execute("owner", "approval.approve", "a", model.ApprovalResponse{})
	if err == nil || failure.Code(err) != failure.CodePassphraseRejected {
		t.Fatalf("expected PASSPHRASE_REJECTED, got %v", err)
	}
	if len(session.requests) != 0 {
		t.Fatal("a request was announced after the passphrase was rejected")
	}
}

func rewriteConfig(t *testing.T, root string, change func(map[string]any)) {
	t.Helper()
	path := filepath.Join(root, store.Runtime, "config.json")
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	config := map[string]any{}
	if err = json.Unmarshal(raw, &config); err != nil {
		t.Fatal(err)
	}
	change(config)
	if raw, err = json.Marshal(config); err != nil {
		t.Fatal(err)
	}
	if err = os.WriteFile(path, raw, 0o600); err != nil {
		t.Fatal(err)
	}
}

func TestDeleteProjectStopsWhenTheProjectChangesAfterConfirmation(t *testing.T) {
	s, root := testsupport.StartPersonalProject(t)
	if _, err := s.ElevateKey("owner", "right"); err != nil {
		t.Fatal(err)
	}
	confirmed := deletionTarget(t, s)
	// The change lands while the passphrase prompt is open.
	s.PassphrasePrompt = func(string) (string, error) {
		rewriteConfig(t, root, func(config map[string]any) { config["owner"] = "someone-else" })
		return "right", nil
	}
	_, err := s.DeleteProject("owner", "", filepath.Base(root), confirmed)
	if err == nil || failure.Code(err) != string(controlplane.CodeConflict) {
		t.Fatalf("expected a conflict, got %v", err)
	}
	requireRuntimeSurvives(t, root)
}

func TestDeleteProjectStopsLocalCleanupWhenTheFolderChangesHands(t *testing.T) {
	s, root := testsupport.StartPersonalProject(t)
	if _, err := s.ElevateKey("owner", "right"); err != nil {
		t.Fatal(err)
	}
	deleted := false
	authority := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		if strings.Contains(r.URL.Path, "capabilities") {
			_, _ = w.Write([]byte(`{"schema_version":10}`))
			return
		}
		deleted = true
		rewriteConfig(t, root, func(config map[string]any) { config["project_id"] = "another-project" })
		_, _ = w.Write([]byte(`{}`))
	}))
	defer authority.Close()
	rewriteConfig(t, root, func(config map[string]any) {
		config["runtime_mode"], config["authority_url"] = "service", authority.URL
	})
	result, err := s.DeleteProject("owner", "right", filepath.Base(root), deletionTarget(t, s))
	if err != nil {
		t.Fatal(err)
	}
	if !deleted || !result.RemoteDeleted || result.RuntimeRemoved || len(result.Warnings) == 0 {
		t.Fatalf("expected a partial result, got %+v", result)
	}
	requireRuntimeSurvives(t, root)
}

func inAnHour() *time.Time {
	at := time.Now().Add(time.Hour)
	return &at
}
