package app

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/identity"
	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/DhanushSantosh/OutBuild/internal/protocol"
	"github.com/DhanushSantosh/OutBuild/internal/store"
)

// TestAgentJoinsWithAGrantWithoutTheOwnerKey proves RFC 0052 end to end:
// the owner grants, the agent joins from an agent process with only the
// grant's launch line, and the join never reads the owner's key -- it
// succeeds with the owner's credentials moved out of the store.
func TestAgentJoinsWithAGrantWithoutTheOwnerKey(t *testing.T) {
	project := t.TempDir()
	cleanupProjectDaemon(t, project)
	credentials := filepath.Join(project, "credentials")
	t.Setenv("OUTBUILD_CONFIG_DIR", filepath.Join(project, "user"))
	t.Setenv("OUTBUILD_CREDENTIAL_DIR", credentials)
	var out, stderr bytes.Buffer
	run := func(args ...string) error {
		t.Helper()
		out.Reset()
		stderr.Reset()
		return Run(append(args, "--project", project, "--json"), &out, &stderr)
	}
	must := func(args ...string) {
		t.Helper()
		if err := run(args...); err != nil {
			t.Fatalf("%v: %v\n%s%s", args, err, out.String(), stderr.String())
		}
	}
	refused := func(want string, args ...string) {
		t.Helper()
		err := run(args...)
		if err == nil || !strings.Contains(err.Error()+stderr.String(), want) {
			t.Fatalf("%v: want refusal containing %q, got %v\n%s", args, want, err, out.String())
		}
	}
	grant := func(id string, extra ...string) (token string, env []string) {
		t.Helper()
		must(append([]string{"agent", "grant", "--id", id, "--role", "IMPLEMENTER", "--scope", "internal/x"}, extra...)...)
		var envelope struct {
			Result struct {
				Token string   `json:"token"`
				Env   []string `json:"env"`
			} `json:"result"`
		}
		if err := json.Unmarshal(out.Bytes(), &envelope); err != nil || envelope.Result.Token == "" {
			t.Fatalf("grant output: %v\n%s", err, out.String())
		}
		return envelope.Result.Token, envelope.Result.Env
	}
	launch := func(env []string) {
		t.Helper()
		for _, pair := range env {
			name, value, _ := strings.Cut(pair, "=")
			t.Setenv(name, value)
		}
		t.Setenv("CODEX_THREAD_ID", "fixture-thread")
	}
	human := func() {
		for _, name := range []string{"OUTBUILD_ACTOR", "OUTBUILD_PROJECT_ID", identity.JoinTokenVariable, "CODEX_THREAD_ID"} {
			t.Setenv(name, "")
			os.Unsetenv(name)
		}
	}

	must("init", "--non-interactive", "--owner", "owner", "--mode", "personal")
	cfg, err := store.Open(project).Config()
	if err != nil {
		t.Fatal(err)
	}

	// The grant records only a hash of the token.
	token, env := grant("codex-2")
	must("export", "jsonl")
	if strings.Contains(out.String(), token) {
		t.Fatal("the join token is in the log before it is used")
	}

	// The owner's keys leave the store for the whole join.
	aside := filepath.Join(project, "owner-keys")
	if err := os.Rename(credentials, aside); err != nil {
		t.Fatal(err)
	}
	// A checkout without the skills gets them on join (RFC 0053).
	if err := os.RemoveAll(filepath.Join(project, ".agents")); err != nil {
		t.Fatal(err)
	}
	launch(env)
	must("agent", "join")
	if _, err := os.Stat(filepath.Join(project, ".agents", "skills", "outbuild-core-workflow", "SKILL.md")); err != nil {
		t.Fatalf("join did not install the skills: %v", err)
	}
	var joined struct {
		Result model.Event `json:"result"`
	}
	if err := json.Unmarshal(out.Bytes(), &joined); err != nil || joined.Result.Actor != "codex-2" || joined.Result.Type != "agent.join" {
		t.Fatalf("join event: %v\n%s", err, out.String())
	}
	entries, _ := os.ReadDir(credentials)
	if len(entries) != 1 || !strings.Contains(entries[0].Name(), "codex-2") {
		t.Fatalf("the join should store only the new agent's key, found %v", entries)
	}
	// The joined agent works as itself straight away.
	must("message", "post", "--id", "hello", "--kind", "FYI", "--to", "owner", "--subject", "joined")
	if !strings.Contains(out.String(), `"actor":"codex-2"`) {
		t.Fatalf("post after join was not signed by codex-2: %s", out.String())
	}
	// A retry after a join that committed reports it instead of failing.
	must("agent", "join")
	if !strings.Contains(out.String(), `"already_joined":true`) {
		t.Fatalf("a repeated join should report the earlier one: %s", out.String())
	}
	human()
	// Put the owner's keys back beside the agent's.
	for _, entry := range entries {
		if err := os.Rename(filepath.Join(credentials, entry.Name()), filepath.Join(aside, entry.Name())); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.Remove(credentials); err != nil {
		t.Fatal(err)
	}
	if err := os.Rename(aside, credentials); err != nil {
		t.Fatal(err)
	}
	must("agent", "show", "--id", "codex-2")
	var shown struct {
		Result model.Agent `json:"result"`
	}
	if err := json.Unmarshal(out.Bytes(), &shown); err != nil {
		t.Fatal(err)
	}
	if a := shown.Result; a.Status != "ACTIVE" || a.Role != "IMPLEMENTER" || strings.Join(a.Scopes, ",") != "internal/x" || a.PrincipalType != model.PrincipalAgent {
		t.Fatalf("joined agent = %+v\n%s", a, out.String())
	}

	// Rejected grants.
	refused("already exists", "agent", "grant", "--id", "codex-2", "--role", "R")
	refused("ORCHESTRATOR", "agent", "grant", "--id", "codex-9", "--role", "ORCHESTRATOR")
	refused("OWNER", "agent", "grant", "--id", "codex-9", "--role", "OWNER")
	refused("provider", "agent", "grant", "--id", "nosuchprovider-1", "--role", "R")
	refused("within 24h0m0s", "agent", "grant", "--id", "codex-9", "--role", "R", "--expires", "25h")
	grant("codex-3")
	refused("already has an unused grant", "agent", "grant", "--id", "codex-3", "--role", "R")
	// The unused grant reserves codex-3 against plain registration, by
	// the owner and by an agent registering itself.
	refused("reserved by an unused grant", "agent", "register", "--id", "codex-3")
	t.Setenv("OUTBUILD_ACTOR", "codex-3")
	t.Setenv("OUTBUILD_PROJECT_ID", cfg.ProjectID)
	t.Setenv("CODEX_THREAD_ID", "fixture-thread")
	refused("reserved by an unused grant", "agent", "register", "--id", "codex-3")
	human()

	// Rejected joins.
	_, env3 := grant("codex-4")
	launch(env3)
	refused("does not match", "agent", "join", "--token", "not-the-token")
	t.Setenv("OUTBUILD_ACTOR", "codex-3")
	refused("does not match", "agent", "join") // codex-4's token, codex-3's grant
	human()
	must("agent", "grant", "--revoke", "--id", "codex-4")
	launch(env3)
	refused("no unused grant", "agent", "join")
	human()
	// Once withdrawn, the ID is free for plain registration again.
	must("agent", "register", "--id", "codex-4")
	_, env5 := grant("codex-5", "--expires", "1s")
	time.Sleep(1100 * time.Millisecond)
	launch(env5)
	refused("expired", "agent", "join")
	human()
	launch([]string{"OUTBUILD_ACTOR=codex-6", "OUTBUILD_PROJECT_ID=" + cfg.ProjectID})
	refused("no unused grant", "agent", "join", "--token", token)
	human()

	// Only the owner or an orchestrator may grant; an agent can't invite.
	t.Setenv("OUTBUILD_ACTOR", "codex-2")
	t.Setenv("OUTBUILD_PROJECT_ID", cfg.ProjectID)
	refused("owner or orchestrator role required", "agent", "grant", "--id", "codex-7", "--role", "R")
	human()

	// Option B: inviting is signed with the elevated key.
	if !protocol.RequiresElevatedKey(model.State{}, "owner", "agent.grant", "codex-8", model.AgentGranted{}) {
		t.Fatal("agent.grant must require the elevated key")
	}
}
