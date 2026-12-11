package remote

import (
	"context"
	"net/http"
	"net/http/httptest"
	"sync"
	"testing"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/identity"
)

// R1 L8: several agents share a checkout. When the authority refuses one
// agent's grant, the client moves to another stored grant, including one
// added after the client started, and keeps using the one that works.
func TestGrantAccessMovesPastARefusedAgent(t *testing.T) {
	var mu sync.Mutex
	active := map[string]bool{"claude-a": true}
	var seen []string
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		defer mu.Unlock()
		agent := r.Header.Get("OutBuild-Agent")
		seen = append(seen, agent)
		if r.Header.Get("OutBuild-Project") != "p1" || r.Header.Get("Authorization") != "Bearer token-"+agent || !active[agent] {
			w.WriteHeader(http.StatusUnauthorized)
			_, _ = w.Write([]byte(`{"error":{"code":"AUTHORIZATION","message":"Team access refused"}}`))
			return
		}
		_, _ = w.Write([]byte(`{}`))
	}))
	defer server.Close()
	store := identity.FileStore{Dir: t.TempDir()}
	if _, err := identity.AddAuthorityAccess(store, "p1", "claude-a", "token-claude-a"); err != nil {
		t.Fatal(err)
	}
	client, err := ForProject(server.URL, time.Second, "p1", "", store)
	if err != nil {
		t.Fatal(err)
	}
	call := func() error {
		_, err := client.Capabilities(context.Background())
		return err
	}
	reset := func() []string {
		mu.Lock()
		defer mu.Unlock()
		got := seen
		seen = nil
		return got
	}
	if err = call(); err != nil {
		t.Fatalf("the stored grant works: %v", err)
	}
	reset()

	// codex-b joins through this client's checkout; then claude-a is
	// suspended. The running client finds codex-b without a restart.
	if _, err = identity.AddAuthorityAccess(store, "p1", "codex-b", "token-codex-b"); err != nil {
		t.Fatal(err)
	}
	mu.Lock()
	active["claude-a"], active["codex-b"] = false, true
	mu.Unlock()
	if err = call(); err != nil {
		t.Fatalf("the client did not move to codex-b's grant: %v", err)
	}
	if got := reset(); len(got) != 2 || got[0] != "claude-a" || got[1] != "codex-b" {
		t.Fatalf("expected one refusal and then codex-b, got %v", got)
	}
	if err = call(); err != nil {
		t.Fatal(err)
	}
	if got := reset(); len(got) != 1 || got[0] != "codex-b" {
		t.Fatalf("the client should keep the grant that works, got %v", got)
	}

	// With every grant refused, the call fails once per grant and stops.
	mu.Lock()
	active["codex-b"] = false
	mu.Unlock()
	if err = call(); err == nil {
		t.Fatal("a call with every grant refused succeeded")
	}
	if got := reset(); len(got) != 2 {
		t.Fatalf("each grant should be tried once, got %v", got)
	}
}

// A failed join puts back exactly what the checkout stored before.
func TestAddAuthorityAccessRestoresTheEarlierAccess(t *testing.T) {
	store := identity.FileStore{Dir: t.TempDir()}
	restoreFirst, err := identity.AddAuthorityAccess(store, "p1", "claude-a", "one")
	if err != nil {
		t.Fatal(err)
	}
	restoreSecond, err := identity.AddAuthorityAccess(store, "p1", "codex-b", "two")
	if err != nil {
		t.Fatal(err)
	}
	if grants, _ := identity.AuthorityAccess(store, "p1"); len(grants) != 2 {
		t.Fatalf("both agents' access must be kept, got %v", grants)
	}
	if err = restoreSecond(); err != nil {
		t.Fatal(err)
	}
	if grants, _ := identity.AuthorityAccess(store, "p1"); len(grants) != 1 || grants[0].Agent != "claude-a" {
		t.Fatalf("restore must leave claude-a's access alone, got %v", grants)
	}
	if err = restoreFirst(); err != nil {
		t.Fatal(err)
	}
	if grants, _ := identity.AuthorityAccess(store, "p1"); len(grants) != 0 {
		t.Fatalf("restoring the first join leaves nothing, got %v", grants)
	}
}
