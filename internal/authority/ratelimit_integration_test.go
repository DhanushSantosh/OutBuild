package authority

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"testing"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/google/uuid"
)

// TestForgedCommandsDoNotSpendTheActorsQuota is R1 D5: the per-actor rate
// limit used to be charged before the signature was checked, so anyone
// with the bearer token could exhaust a named agent's quota.
func TestForgedCommandsDoNotSpendTheActorsQuota(t *testing.T) {
	databaseURL := os.Getenv("OUTBUILD_TEST_POSTGRES_URL")
	if databaseURL == "" {
		t.Skip("OUTBUILD_TEST_POSTGRES_URL is not configured")
	}
	serviceSigner, err := controlplane.GenerateSigner()
	if err != nil {
		t.Fatal(err)
	}
	engine, err := Open(context.Background(), Config{DatabaseURL: databaseURL}, serviceSigner)
	if err != nil {
		t.Fatal(err)
	}
	defer engine.Close()
	projectID := "ratelimit-" + uuid.NewString()
	if err = engine.CreateProject(context.Background(), projectID, "owner"); err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(NewHTTPServer(engine, HTTPConfig{RatePerSecond: 0.001, RateBurst: 2}).Handler())
	defer server.Close()
	owner, _ := controlplane.GenerateSigner()
	forger, _ := controlplane.GenerateSigner()
	post := func(signer *controlplane.Signer, typ, id string, payload any) int {
		t.Helper()
		raw, _ := model.EncodePayload(typ, payload)
		cmd := controlplane.Command{ProjectID: projectID, Actor: "owner", Type: typ, EntityID: id, Payload: raw, IdempotencyKey: uuid.NewString(), IssuedAt: time.Now().UTC()}
		if typ == "agent.register" {
			cmd.PublicKey = signer.PublicKey()
		}
		if err := cmd.Sign(signer.PrivateKey()); err != nil {
			t.Fatal(err)
		}
		body, _ := json.Marshal(cmd)
		response, err := http.Post(server.URL+"/v1/projects/"+projectID+"/commands", "application/json", bytes.NewReader(body))
		if err != nil {
			t.Fatal(err)
		}
		response.Body.Close()
		return response.StatusCode
	}
	if code := post(owner, "agent.register", "owner", model.AgentRegistered{PublicKey: owner.PublicKey(), PrincipalType: model.PrincipalHuman}); code != http.StatusOK {
		t.Fatalf("register owner: %d", code)
	}
	// Forged commands naming the owner: refused, and limited per client.
	statuses := []int{}
	for i := 0; i < 4; i++ {
		statuses = append(statuses, post(forger, "agent.activate", "owner", model.AgentActivated{Role: model.RoleOwner, Scopes: []string{"*"}}))
	}
	for _, code := range statuses {
		if code == http.StatusOK {
			t.Fatalf("a forged command was accepted: %v", statuses)
		}
	}
	if statuses[len(statuses)-1] != http.StatusTooManyRequests {
		t.Fatalf("repeated forgeries should be rate limited per client, got %v", statuses)
	}
	// The owner's own quota is untouched: its next command goes through.
	if code := post(owner, "agent.activate", "owner", model.AgentActivated{Role: model.RoleOwner, Scopes: []string{"*"}}); code != http.StatusOK {
		t.Fatalf("the owner's genuine command was refused after forgeries: %d", code)
	}
}

// TestReplayedEventsReportUTC is R1 D12: a retried command's replayed event
// came back in the database session's time zone.
func TestReplayedEventsReportUTC(t *testing.T) {
	databaseURL := os.Getenv("OUTBUILD_TEST_POSTGRES_URL")
	if databaseURL == "" {
		t.Skip("OUTBUILD_TEST_POSTGRES_URL is not configured")
	}
	serviceSigner, _ := controlplane.GenerateSigner()
	engine, err := Open(context.Background(), Config{DatabaseURL: databaseURL + "&timezone=Asia/Kolkata"}, serviceSigner)
	if err != nil {
		t.Fatal(err)
	}
	defer engine.Close()
	projectID := "utc-" + uuid.NewString()
	if err = engine.CreateProject(context.Background(), projectID, "owner"); err != nil {
		t.Fatal(err)
	}
	owner, _ := controlplane.GenerateSigner()
	raw, _ := model.EncodePayload("agent.register", model.AgentRegistered{PublicKey: owner.PublicKey(), PrincipalType: model.PrincipalHuman})
	cmd := controlplane.Command{ProjectID: projectID, Actor: "owner", Type: "agent.register", EntityID: "owner", Payload: raw,
		IdempotencyKey: uuid.NewString(), IssuedAt: time.Now().UTC(), PublicKey: owner.PublicKey()}
	if err = cmd.Sign(owner.PrivateKey()); err != nil {
		t.Fatal(err)
	}
	first, _, err := engine.Mutate(context.Background(), cmd)
	if err != nil {
		t.Fatal(err)
	}
	replayed, _, err := engine.Mutate(context.Background(), cmd)
	if err != nil {
		t.Fatal(err)
	}
	page, err := engine.Events(context.Background(), projectID, controlplane.PageRequest{Limit: 10})
	if err != nil || len(page.Items) != 1 {
		t.Fatalf("events: %+v %v", page, err)
	}
	for name, got := range map[string]time.Time{"replayed": replayed.Time, "paged": page.Items[0].Event.Time} {
		if got.Location() != time.UTC || !got.Equal(first.Time) {
			t.Fatalf("%s event time %v (%v); want %v in UTC", name, got, got.Location(), first.Time)
		}
	}
}

// TestRetryAfterKeyRotationNeedsTheOriginalSignature covers the one way past
// the pre-rate-limit signature check: a retry of an already committed
// command whose signing key has since been rotated. Only the exact stored
// signature passes; the same request re-signed with another key does not.
func TestRetryAfterKeyRotationNeedsTheOriginalSignature(t *testing.T) {
	databaseURL := os.Getenv("OUTBUILD_TEST_POSTGRES_URL")
	if databaseURL == "" {
		t.Skip("OUTBUILD_TEST_POSTGRES_URL is not configured")
	}
	serviceSigner, _ := controlplane.GenerateSigner()
	engine, err := Open(context.Background(), Config{DatabaseURL: databaseURL}, serviceSigner)
	if err != nil {
		t.Fatal(err)
	}
	defer engine.Close()
	projectID := "retry-" + uuid.NewString()
	if err = engine.CreateProject(context.Background(), projectID, "owner"); err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(NewHTTPServer(engine, HTTPConfig{}).Handler())
	defer server.Close()
	first, _ := controlplane.GenerateSigner()
	second, _ := controlplane.GenerateSigner()
	forger, _ := controlplane.GenerateSigner()
	build := func(signer *controlplane.Signer, typ, id string, payload any) controlplane.Command {
		t.Helper()
		raw, _ := model.EncodePayload(typ, payload)
		cmd := controlplane.Command{ProjectID: projectID, Actor: "owner", Type: typ, EntityID: id, Payload: raw, IdempotencyKey: uuid.NewString(), IssuedAt: time.Now().UTC()}
		if typ == "agent.register" {
			cmd.PublicKey = signer.PublicKey()
		}
		if err := cmd.Sign(signer.PrivateKey()); err != nil {
			t.Fatal(err)
		}
		return cmd
	}
	send := func(cmd controlplane.Command) int {
		t.Helper()
		body, _ := json.Marshal(cmd)
		response, err := http.Post(server.URL+"/v1/projects/"+projectID+"/commands", "application/json", bytes.NewReader(body))
		if err != nil {
			t.Fatal(err)
		}
		response.Body.Close()
		return response.StatusCode
	}
	for _, cmd := range []controlplane.Command{
		build(first, "agent.register", "owner", model.AgentRegistered{PublicKey: first.PublicKey(), PrincipalType: model.PrincipalHuman}),
		build(first, "agent.activate", "owner", model.AgentActivated{Role: model.RoleOwner, Scopes: []string{"*"}}),
	} {
		if code := send(cmd); code != http.StatusOK {
			t.Fatalf("%s: %d", cmd.Type, code)
		}
	}
	original := build(first, "document.create", "d1", model.DocumentPayload{Title: "Plan", Body: "# Plan\n"})
	if code := send(original); code != http.StatusOK {
		t.Fatalf("document.create: %d", code)
	}
	if code := send(build(first, "agent.rotate-key", "owner", model.AgentKeyRotated{PublicKey: second.PublicKey()})); code != http.StatusOK {
		t.Fatalf("rotate key: %d", code)
	}
	if code := send(original); code != http.StatusOK {
		t.Fatalf("the exact retry of a committed command must replay after rotation, got %d", code)
	}
	forged := original
	if err = forged.Sign(forger.PrivateKey()); err != nil {
		t.Fatal(err)
	}
	if code := send(forged); code == http.StatusOK {
		t.Fatal("a retry re-signed with an unrelated key was accepted")
	}
}
