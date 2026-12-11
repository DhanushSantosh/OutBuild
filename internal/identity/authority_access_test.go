package identity

import (
	"fmt"
	"sync"
	"testing"
)

func accessByAgent(t *testing.T, store Store) map[string]string {
	t.Helper()
	grants, err := AuthorityAccess(store, "p1")
	if err != nil {
		t.Fatal(err)
	}
	byAgent := map[string]string{}
	for _, grant := range grants {
		byAgent[grant.Agent] = grant.Token
	}
	return byAgent
}

// Joins running at the same time in one checkout must not drop each
// other's access (codex review of fca9945).
func TestConcurrentJoinsKeepEveryAgentsAccess(t *testing.T) {
	t.Setenv("OUTBUILD_CONFIG_DIR", t.TempDir())
	store := FileStore{Dir: t.TempDir()}
	const agents = 16
	var wait sync.WaitGroup
	errs := make(chan error, agents)
	for i := 0; i < agents; i++ {
		wait.Add(1)
		go func(i int) {
			defer wait.Done()
			_, err := AddAuthorityAccess(store, "p1", fmt.Sprintf("agent-%02d", i), fmt.Sprintf("token-%02d", i))
			errs <- err
		}(i)
	}
	wait.Wait()
	close(errs)
	for err := range errs {
		if err != nil {
			t.Fatal(err)
		}
	}
	if got := accessByAgent(t, store); len(got) != agents {
		t.Fatalf("concurrent joins lost access: kept %d of %d: %v", len(got), agents, got)
	}
}

// A failed join's rollback undoes only that join.
func TestFailedJoinRestoresOnlyItsOwnEntry(t *testing.T) {
	t.Setenv("OUTBUILD_CONFIG_DIR", t.TempDir())
	store := FileStore{Dir: t.TempDir()}

	// codex-b joins while claude-a's join is still running; claude-a's join
	// then fails. codex-b's access must survive the rollback.
	restoreA, err := AddAuthorityAccess(store, "p1", "claude-a", "a1")
	if err != nil {
		t.Fatal(err)
	}
	if _, err = AddAuthorityAccess(store, "p1", "codex-b", "b1"); err != nil {
		t.Fatal(err)
	}
	if err = restoreA(); err != nil {
		t.Fatal(err)
	}
	if got := accessByAgent(t, store); len(got) != 1 || got["codex-b"] != "b1" {
		t.Fatalf("rollback of claude-a's join touched other access: %v", got)
	}

	// A rejoin that fails puts back the agent's earlier token.
	restoreRejoin, err := AddAuthorityAccess(store, "p1", "codex-b", "b2")
	if err != nil {
		t.Fatal(err)
	}
	if err = restoreRejoin(); err != nil {
		t.Fatal(err)
	}
	if got := accessByAgent(t, store); got["codex-b"] != "b1" {
		t.Fatalf("a failed rejoin must restore the earlier token, got %v", got)
	}

	// A stale rollback must not undo a later successful join by the same
	// agent.
	staleRestore, err := AddAuthorityAccess(store, "p1", "codex-b", "b3")
	if err != nil {
		t.Fatal(err)
	}
	if _, err = AddAuthorityAccess(store, "p1", "codex-b", "b4"); err != nil {
		t.Fatal(err)
	}
	if err = staleRestore(); err != nil {
		t.Fatal(err)
	}
	if got := accessByAgent(t, store); got["codex-b"] != "b4" {
		t.Fatalf("a stale rollback replaced a later join, got %v", got)
	}

	// Rolling back the only entry removes it.
	empty := FileStore{Dir: t.TempDir()}
	restoreOnly, err := AddAuthorityAccess(empty, "p1", "solo", "s1")
	if err != nil {
		t.Fatal(err)
	}
	if err = restoreOnly(); err != nil {
		t.Fatal(err)
	}
	if got := accessByAgent(t, empty); len(got) != 0 {
		t.Fatalf("rollback of the only join left %v", got)
	}
}

// Two attempts with the same grant token: a failed earlier attempt's
// rollback must not remove a later attempt that succeeded (codex
// re-review of 3fb71a4).
func TestFailedAttemptKeepsALaterAttemptWithTheSameToken(t *testing.T) {
	t.Setenv("OUTBUILD_CONFIG_DIR", t.TempDir())
	store := FileStore{Dir: t.TempDir()}
	failed, err := AddAuthorityAccess(store, "p1", "codex-b", "same-token")
	if err != nil {
		t.Fatal(err)
	}
	if _, err = AddAuthorityAccess(store, "p1", "codex-b", "same-token"); err != nil {
		t.Fatal(err)
	}
	if err = failed(); err != nil {
		t.Fatal(err)
	}
	if got := accessByAgent(t, store); got["codex-b"] != "same-token" {
		t.Fatalf("the failed first attempt removed the successful retry: %v", got)
	}
}
