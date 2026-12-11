package app

import (
	"bytes"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DhanushSantosh/OutBuild/internal/store"
)

func TestProviderSessionUsesItsOwnSigner(t *testing.T) {
	project := t.TempDir()
	cleanupProjectDaemon(t, project)
	t.Setenv("OUTBUILD_CONFIG_DIR", filepath.Join(project, "user"))
	t.Setenv("OUTBUILD_CREDENTIAL_DIR", filepath.Join(project, "credentials"))
	t.Setenv("CLAUDE_CODE_SESSION_ID", "")
	t.Setenv("CODEX_THREAD_ID", "")
	t.Setenv("OUTBUILD_ACTOR", "")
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
			t.Fatalf("%v: %v\n%s", args, err, out.String())
		}
	}
	must("init", "--non-interactive", "--owner", "owner", "--mode", "personal")
	for _, agent := range []string{"codex-one", "codex-two"} {
		must("agent", "register", "--actor", "owner", "--id", agent)
		must("agent", "activate", "--actor", "owner", "--id", agent, "--role", "AGENT", "--scope", "src")
	}
	must("approval", "request", "--actor", "owner", "--id", "human-review", "--tier", "HUMAN", "--action", "review fixture")

	t.Setenv("CODEX_THREAD_ID", "outbuild-signer-fixture")
	args := []string{"message", "post", "--id", "signin-fixture", "--to", "owner", "--subject", "Hello"}
	for _, actor := range []string{"", "owner"} {
		attempt := append([]string(nil), args...)
		if actor != "" {
			attempt = append(attempt, "--actor", actor)
		}
		if err := run(attempt...); err == nil || !strings.Contains(err.Error(), "refusing to sign") {
			t.Fatalf("unbound session, actor %q: got %v", actor, err)
		}
	}
	must(append(append([]string(nil), args...), "--actor", "codex-one")...)
	if !strings.Contains(out.String(), `"actor":"codex-one"`) {
		t.Fatalf("unexpected signer: %s", out.String())
	}
	cfg, err := store.Open(project).Config()
	if err != nil {
		t.Fatal(err)
	}
	must("profile", "use", "--name", cfg.ProjectID+":codex-one")

	if err := run("approval", "approve", "--actor", "owner", "--id", "human-review"); err == nil || !strings.Contains(err.Error(), "provider session is bound") {
		t.Fatalf("bound session should only sign its own actions: %v", err)
	}
	if err := run("agent", "rotate-key", "--actor", "codex-two"); err == nil || !strings.Contains(err.Error(), "provider session is bound") {
		t.Fatalf("key rotation should use the bound agent: %v", err)
	}
	otherProject := t.TempDir()
	cleanupProjectDaemon(t, otherProject)
	if err := Run([]string{"init", "--project", otherProject, "--non-interactive", "--owner", "other-owner"}, &out, &stderr); err != nil {
		t.Fatalf("initialize another project in the same session: %v", err)
	}
	must("message", "post", "--id", "original-project", "--to", "owner", "--subject", "Still signed in")
	if !strings.Contains(out.String(), `"actor":"codex-one"`) {
		t.Fatalf("initializing another project changed the original signer: %s", out.String())
	}
	if err := run("agent", "rotate-key", "--actor", "codex-two"); err == nil || !strings.Contains(err.Error(), "provider session is bound") {
		t.Fatalf("the original project's other identity must still be refused: %v", err)
	}

	t.Setenv("OUTBUILD_AGENT_ID", "codex-one")
	t.Setenv("OUTBUILD_PROJECT_ID", "different-project")
	if err := run("message", "post", "--actor", "codex-one", "--to", "owner", "--subject", "Wrong project"); err == nil || !strings.Contains(err.Error(), "managed runtime identity") {
		t.Fatalf("cross-project runtime should fail before signing: %v", err)
	}

	t.Setenv("OUTBUILD_AGENT_ID", "")
	t.Setenv("OUTBUILD_PROJECT_ID", "")
	t.Setenv("CODEX_THREAD_ID", "")
	must("approval", "approve", "--actor", "owner", "--id", "human-review")
	must("verify")
}
