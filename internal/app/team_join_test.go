package app

import (
	"bytes"
	"context"
	"encoding/json"
	"github.com/DhanushSantosh/OutBuild/internal/store"
	"net/http/httptest"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"

	"github.com/DhanushSantosh/OutBuild/internal/authority"
	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/identity"
)

// TestTeamAgentJoinsFromGrantAlone is R1 L8: an agent on another machine
// joins a Team project with only the owner's launch line. It never sees
// the shared authority token, and its access ends when it is suspended.
func TestTeamAgentJoinsFromGrantAlone(t *testing.T) {
	databaseURL := os.Getenv("OUTBUILD_TEST_POSTGRES_URL")
	if databaseURL == "" {
		t.Skip("OUTBUILD_TEST_POSTGRES_URL is not configured")
	}
	serviceSigner, err := controlplane.GenerateSigner()
	if err != nil {
		t.Fatal(err)
	}
	engine, err := authority.Open(context.Background(), authority.Config{DatabaseURL: databaseURL}, serviceSigner)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { engine.Close() })
	const sharedToken = "shared-authority-token-for-the-team-join-test"
	server := httptest.NewServer(authority.NewHTTPServer(engine, authority.HTTPConfig{BearerToken: sharedToken}).Handler())
	t.Cleanup(server.Close)

	ownerRoot, agentRoot, base := t.TempDir(), t.TempDir(), t.TempDir()
	cleanupProjectDaemon(t, ownerRoot)
	cleanupProjectDaemon(t, agentRoot)
	machine := func(name string) {
		t.Setenv("OUTBUILD_CONFIG_DIR", filepath.Join(base, name, "config"))
		t.Setenv("OUTBUILD_CREDENTIAL_DIR", filepath.Join(base, name, "credentials"))
	}
	run := func(root string, args ...string) ([]byte, error) {
		var out, stderr bytes.Buffer
		err := Run(append(args, "--project", root, "--json"), &out, &stderr)
		if err != nil {
			return nil, &runError{err: err, stderr: stderr.String()}
		}
		return out.Bytes(), nil
	}

	machine("owner")
	t.Setenv("OUTBUILD_AUTHORITY_TOKEN", sharedToken)
	if _, err = run(ownerRoot, "init", "--non-interactive", "--owner", "owner", "--mode", "service",
		"--authority-url", server.URL, "--service-public-key", serviceSigner.PublicKey()); err != nil {
		t.Fatal(err)
	}
	out, err := run(ownerRoot, "agent", "grant", "--id", "codex-remote", "--role", "MEMBER", "--scope", "src", "--actor", "owner")
	if err != nil {
		t.Fatal(err)
	}
	var grant struct {
		Env       []string `json:"env"`
		JoinGrant string   `json:"join_grant"`
	}
	if err = json.Unmarshal(extractResult(t, out), &grant); err != nil || grant.JoinGrant == "" {
		t.Fatalf("a Team grant must print a join grant: %v %s", err, out)
	}
	if strings.Contains(string(out), sharedToken) {
		t.Fatal("the grant output leaks the shared authority token")
	}
	if _, err = run(ownerRoot, "task", "create", "--id", "t1", "--title", "Remote work", "--repository", "local", "--branch", "dev", "--resource", "src", "--actor", "owner"); err != nil {
		t.Fatal(err)
	}

	// The agent's machine: its own config and credentials, no shared token,
	// and a checkout with no OutBuild runtime. Only the launch line.
	machine("agent")
	t.Setenv("OUTBUILD_AUTHORITY_TOKEN", "")
	for _, assignment := range grant.Env {
		name, value, _ := strings.Cut(assignment, "=")
		t.Setenv(name, value)
	}
	if _, err = run(agentRoot, "agent", "join"); err != nil {
		t.Fatalf("join from the launch line: %v", err)
	}
	out, err = run(agentRoot, "task", "list")
	if err != nil {
		t.Fatalf("the joined agent reads through its grant access: %v", err)
	}
	if !strings.Contains(string(out), `"t1"`) {
		t.Fatalf("the agent's task list is missing the owner's task: %s", out)
	}
	if _, err = run(agentRoot, "task", "claim", "--id", "t1"); err != nil {
		t.Fatalf("the joined agent writes through its grant access: %v", err)
	}

	owner := func() {
		machine("owner")
		t.Setenv("OUTBUILD_AUTHORITY_TOKEN", sharedToken)
		t.Setenv("OUTBUILD_ACTOR", "")
		t.Setenv("OUTBUILD_PROJECT_ID", "")
		t.Setenv("OUTBUILD_JOIN_TOKEN", "")
	}
	// A second agent joins the same checkout, through the daemon the first
	// agent's access started.
	owner()
	out, err = run(ownerRoot, "agent", "grant", "--id", "claude-second", "--role", "MEMBER", "--scope", "src", "--actor", "owner")
	if err != nil {
		t.Fatal(err)
	}
	var second struct {
		Env []string `json:"env"`
	}
	if err = json.Unmarshal(extractResult(t, out), &second); err != nil {
		t.Fatal(err)
	}
	machine("agent")
	t.Setenv("OUTBUILD_AUTHORITY_TOKEN", "")
	for _, assignment := range second.Env {
		name, value, _ := strings.Cut(assignment, "=")
		t.Setenv(name, value)
	}
	// A join that fails after storing its access, here when the launch
	// identity is checked before the join runs, must leave the checkout's
	// access as it was (codex re-review of 3fb71a4).
	agentsWithAccess := func() []string {
		cfg, cfgErr := store.Open(agentRoot).Config()
		if cfgErr != nil {
			t.Fatal(cfgErr)
		}
		grants, accessErr := identity.AuthorityAccess(identity.DefaultStore(), cfg.ProjectID)
		if accessErr != nil {
			t.Fatal(accessErr)
		}
		var agents []string
		for _, grant := range grants {
			agents = append(agents, grant.Agent)
		}
		return agents
	}
	before := agentsWithAccess()
	t.Setenv("OUTBUILD_AGENT_ID", "someone-else")
	if _, err = run(agentRoot, "agent", "join"); err == nil {
		t.Fatal("a join with a conflicting launch identity succeeded")
	}
	t.Setenv("OUTBUILD_AGENT_ID", "")
	if after := agentsWithAccess(); strings.Join(after, ",") != strings.Join(before, ",") {
		t.Fatalf("a join that failed before it ran left access behind: before %v, after %v", before, after)
	}
	// Once the authority has recorded the join, a failure to save this
	// machine's profile must keep the access, both on the first join and
	// on the already-enrolled recovery path, and still report the error
	// (codex re-review of 963a8f0).
	profileLock := filepath.Join(os.Getenv("OUTBUILD_CONFIG_DIR"), "config.lock")
	if err = os.Remove(profileLock); err != nil && !os.IsNotExist(err) {
		t.Fatal(err)
	}
	if err = os.Mkdir(profileLock, 0o700); err != nil {
		t.Fatal(err)
	}
	for _, attempt := range []string{"first join", "recovery"} {
		if _, err = run(agentRoot, "agent", "join"); err == nil || !strings.Contains(err.Error(), "identity profile") {
			t.Fatalf("%s: a failed profile save must be reported, got %v", attempt, err)
		}
		if after := agentsWithAccess(); !slices.Contains(after, "claude-second") {
			t.Fatalf("%s: a confirmed join lost its access when the profile save failed: %v", attempt, after)
		}
	}
	if err = os.Remove(profileLock); err != nil {
		t.Fatal(err)
	}
	if _, err = run(agentRoot, "agent", "join"); err != nil {
		t.Fatalf("second join in the same checkout: %v", err)
	}

	owner()
	if _, err = run(ownerRoot, "agent", "suspend", "--id", "codex-remote", "--actor", "owner"); err != nil {
		t.Fatal(err)
	}
	// The first agent's suspension must not cut off the second agent,
	// and the running daemon must find the second agent's access itself.
	owner()
	// t2 exists only after the suspension, so seeing it proves the
	// daemon synchronized rather than answering from its cache.
	if _, err = run(ownerRoot, "task", "create", "--id", "t2", "--title", "After suspension", "--repository", "local", "--branch", "dev", "--resource", "src/two", "--actor", "owner"); err != nil {
		t.Fatal(err)
	}
	machine("agent")
	t.Setenv("OUTBUILD_AUTHORITY_TOKEN", "")
	for _, assignment := range second.Env {
		name, value, _ := strings.Cut(assignment, "=")
		t.Setenv(name, value)
	}
	out, err = run(agentRoot, "task", "list")
	if err != nil || !strings.Contains(string(out), `"t2"`) {
		t.Fatalf("the second agent lost access when the first was suspended: %v %s", err, out)
	}
	owner()

	// Ask the authority directly, so no cached state can answer instead.
	var projectID string
	if raw, readErr := os.ReadFile(filepath.Join(agentRoot, ".outbuild", "config.json")); readErr == nil {
		var cfg struct {
			ProjectID string `json:"project_id"`
		}
		_ = json.Unmarshal(raw, &cfg)
		projectID = cfg.ProjectID
	}
	joinToken := grantToken(t, grant.JoinGrant)
	admitted, err := engine.GrantAdmits(context.Background(), projectID, "codex-remote", joinToken)
	if err != nil || admitted {
		t.Fatalf("a suspended agent's grant access must end: admitted=%v err=%v", admitted, err)
	}
}

type runError struct {
	err    error
	stderr string
}

func (e *runError) Error() string { return e.err.Error() + " " + e.stderr }

func grantToken(t *testing.T, value string) string {
	t.Helper()
	grant, team, err := identity.ParseJoinGrant(value)
	if err != nil || !team {
		t.Fatalf("parse join grant: %v", err)
	}
	return grant.Token
}
