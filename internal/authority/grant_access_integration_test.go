package authority

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/google/uuid"
)

// TestGrantTokenAdmitsOnlyItsOwnProject is R1 L8: a join grant's token
// reaches the authority only for its project's reads and commands, only
// while the grant is unused and unexpired or its agent is ACTIVE.
func TestGrantTokenAdmitsOnlyItsOwnProject(t *testing.T) {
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
	now := time.Now().UTC().Truncate(time.Second)
	engine.now = func() time.Time { return now }
	projectID, otherID := "access-"+uuid.NewString(), "access-other-"+uuid.NewString()
	for _, id := range []string{projectID, otherID} {
		if err = engine.CreateProject(context.Background(), id, "owner"); err != nil {
			t.Fatal(err)
		}
	}
	signers := map[string]*controlplane.Signer{}
	signer := func(id string) *controlplane.Signer {
		if signers[id] == nil {
			signers[id], _ = controlplane.GenerateSigner()
		}
		return signers[id]
	}
	must := func(actor, typ, id string, payload any) {
		t.Helper()
		raw, _ := model.EncodePayload(typ, payload)
		cmd := controlplane.Command{ProjectID: projectID, Actor: actor, Type: typ, EntityID: id, Payload: raw, IdempotencyKey: uuid.NewString(), IssuedAt: now}
		if model.SelfRegistration(typ) {
			cmd.PublicKey = signer(actor).PublicKey()
		}
		if err := cmd.Sign(signer(actor).PrivateKey()); err != nil {
			t.Fatal(err)
		}
		if _, _, err := engine.Mutate(context.Background(), cmd); err != nil {
			t.Fatalf("%s %s: %v", typ, id, err)
		}
	}
	grant := func(agent, token string) {
		sum := sha256.Sum256([]byte(token))
		must("owner", "agent.grant", agent, model.AgentGranted{Role: "MEMBER", Scopes: []string{"src"}, SecretHash: hex.EncodeToString(sum[:]), ExpiresAt: now.Add(30 * time.Minute)})
	}
	must("owner", "agent.register", "owner", model.AgentRegistered{PublicKey: signer("owner").PublicKey(), PrincipalType: model.PrincipalHuman})
	must("owner", "agent.activate", "owner", model.AgentActivated{Role: model.RoleOwner, Scopes: []string{"*"}})

	token := strings.Repeat("a", 43)
	grant("codex-remote", token)
	server := httptest.NewServer(NewHTTPServer(engine, HTTPConfig{BearerToken: "shared-token"}).Handler())
	defer server.Close()
	status := func(method, path, headerProject, agent, bearer string) int {
		t.Helper()
		request, _ := http.NewRequest(method, server.URL+path, strings.NewReader("{}"))
		request.Header.Set("Authorization", "Bearer "+bearer)
		request.Header.Set(HeaderProject, headerProject)
		request.Header.Set(HeaderAgent, agent)
		response, err := http.DefaultClient.Do(request)
		if err != nil {
			t.Fatal(err)
		}
		response.Body.Close()
		return response.StatusCode
	}
	state := "/v1/projects/" + projectID + "/state"
	admitted := func(when string) {
		t.Helper()
		if got := status("GET", state, projectID, "codex-remote", token); got != http.StatusOK {
			t.Fatalf("%s: the grant token must read its project, got %d", when, got)
		}
	}
	refused := func(when, method, path, headerProject, agent, bearer string) {
		t.Helper()
		if got := status(method, path, headerProject, agent, bearer); got != http.StatusUnauthorized {
			t.Fatalf("%s: %s %s must be refused, got %d", when, method, path, got)
		}
	}
	admitted("unused grant")
	refused("another project", "GET", "/v1/projects/"+otherID+"/state", otherID, "codex-remote", token)
	refused("path differs from header", "GET", "/v1/projects/"+otherID+"/state", projectID, "codex-remote", token)
	refused("another agent's name", "GET", state, projectID, "owner", token)
	refused("wrong token", "GET", state, projectID, "codex-remote", strings.Repeat("b", 43))
	refused("project creation", "POST", "/v1/projects", projectID, "codex-remote", token)
	refused("project deletion", "DELETE", "/v1/projects/"+projectID, projectID, "codex-remote", token)
	refused("metrics", "GET", "/metrics", projectID, "codex-remote", token)
	if got := status("GET", state, "", "", "shared-token"); got != http.StatusOK {
		t.Fatalf("the shared token still works, got %d", got)
	}

	now = now.Add(31 * time.Minute)
	refused("expired, unused grant", "GET", state, projectID, "codex-remote", token)

	joined := strings.Repeat("c", 43)
	grant("codex-joined", joined)
	must("codex-joined", "agent.join", "codex-joined", model.AgentJoined{PublicKey: signer("codex-joined").PublicKey(), Secret: joined})
	now = now.Add(24 * time.Hour)
	if got := status("GET", state, projectID, "codex-joined", joined); got != http.StatusOK {
		t.Fatalf("a joined, ACTIVE agent keeps access after the grant's expiry, got %d", got)
	}
	// A stream opened while the agent is ACTIVE ends at the first
	// heartbeat after it is suspended.
	previousHeartbeat := streamHeartbeat
	streamHeartbeat = 50 * time.Millisecond
	defer func() { streamHeartbeat = previousHeartbeat }()
	streamRequest, _ := http.NewRequest("GET", server.URL+"/v1/projects/"+projectID+"/stream", nil)
	streamRequest.Header.Set("Authorization", "Bearer "+joined)
	streamRequest.Header.Set(HeaderProject, projectID)
	streamRequest.Header.Set(HeaderAgent, "codex-joined")
	stream, err := http.DefaultClient.Do(streamRequest)
	if err != nil || stream.StatusCode != http.StatusOK {
		t.Fatalf("open the stream: %v %v", err, stream)
	}
	ended := make(chan struct{})
	go func() {
		_, _ = io.Copy(io.Discard, stream.Body)
		close(ended)
	}()
	select {
	case <-ended:
		t.Fatal("the stream ended while its agent was still ACTIVE")
	case <-time.After(200 * time.Millisecond):
	}
	must("owner", "agent.suspend", "codex-joined", model.TaskStatus{})
	select {
	case <-ended:
	case <-time.After(5 * time.Second):
		t.Fatal("the stream kept running after its agent was suspended")
	}
	stream.Body.Close()
	refused("suspended agent", "GET", state, projectID, "codex-joined", joined)

	request, _ := http.NewRequest("GET", server.URL+state, nil)
	request.Header.Set("Authorization", "Bearer "+joined)
	request.Header.Set(HeaderProject, projectID)
	request.Header.Set(HeaderAgent, "codex-joined")
	response, err := http.DefaultClient.Do(request)
	if err != nil {
		t.Fatal(err)
	}
	body, _ := io.ReadAll(response.Body)
	response.Body.Close()
	if !strings.Contains(string(body), "Team access refused") {
		t.Fatalf("a refused grant must say why, got %s", body)
	}
}

// Every grant check reads the database, so an address presenting failing
// grant tokens is cut off before the lookup once its allowance is spent.
// Successful checks use none of it.
func TestFailedGrantChecksAreRateLimited(t *testing.T) {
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
	projectID := "access-limit-" + uuid.NewString()
	if err = engine.CreateProject(context.Background(), projectID, "owner"); err != nil {
		t.Fatal(err)
	}
	owner, _ := controlplane.GenerateSigner()
	now := time.Now().UTC()
	for _, step := range []struct {
		typ     string
		payload any
	}{
		{"agent.register", model.AgentRegistered{PublicKey: owner.PublicKey(), PrincipalType: model.PrincipalHuman}},
		{"agent.activate", model.AgentActivated{Role: model.RoleOwner, Scopes: []string{"*"}}},
	} {
		raw, _ := model.EncodePayload(step.typ, step.payload)
		cmd := controlplane.Command{ProjectID: projectID, Actor: "owner", Type: step.typ, EntityID: "owner", Payload: raw, IdempotencyKey: uuid.NewString(), IssuedAt: now}
		if step.typ == "agent.register" {
			cmd.PublicKey = owner.PublicKey()
		}
		_ = cmd.Sign(owner.PrivateKey())
		if _, _, err = engine.Mutate(context.Background(), cmd); err != nil {
			t.Fatal(err)
		}
	}
	token := strings.Repeat("d", 43)
	sum := sha256.Sum256([]byte(token))
	raw, _ := model.EncodePayload("agent.grant", model.AgentGranted{Role: "MEMBER", Scopes: []string{"src"}, SecretHash: hex.EncodeToString(sum[:]), ExpiresAt: now.Add(time.Hour)})
	cmd := controlplane.Command{ProjectID: projectID, Actor: "owner", Type: "agent.grant", EntityID: "codex-remote", Payload: raw, IdempotencyKey: uuid.NewString(), IssuedAt: now}
	_ = cmd.Sign(owner.PrivateKey())
	if _, _, err = engine.Mutate(context.Background(), cmd); err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(NewHTTPServer(engine, HTTPConfig{BearerToken: "shared-token", RatePerSecond: 0.001, RateBurst: 3}).Handler())
	defer server.Close()
	status := func(bearer string) int {
		request, _ := http.NewRequest("GET", server.URL+"/v1/projects/"+projectID+"/state", nil)
		request.Header.Set("Authorization", "Bearer "+bearer)
		request.Header.Set(HeaderProject, projectID)
		request.Header.Set(HeaderAgent, "codex-remote")
		response, err := http.DefaultClient.Do(request)
		if err != nil {
			t.Fatal(err)
		}
		response.Body.Close()
		return response.StatusCode
	}
	for i := 0; i < 5; i++ {
		if status(token) != http.StatusOK {
			t.Fatal("successful grant checks must not use up the failure allowance")
		}
	}
	for i := 0; i < 3; i++ {
		if status(strings.Repeat("e", 43)) != http.StatusUnauthorized {
			t.Fatal("a wrong token was admitted")
		}
	}
	if status(token) != http.StatusUnauthorized {
		t.Fatal("after the failure allowance is spent, grant checks from that address must stop")
	}
	if status("shared-token") != http.StatusOK {
		t.Fatal("the shared token is not limited by grant failures")
	}
}
