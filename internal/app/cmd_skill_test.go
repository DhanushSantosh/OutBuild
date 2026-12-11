package app

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DhanushSantosh/OutBuild/internal/skills"
)

// TestInitInstallsSkillsAndInstallCheckFindsDrift covers RFC 0053's
// install path: init writes the skills into both agent folders, skill
// install --check passes on that, fails once a managed copy drifts, and
// skill install repairs it.
func TestInitInstallsSkillsAndInstallCheckFindsDrift(t *testing.T) {
	project := t.TempDir()
	cleanupProjectDaemon(t, project)
	t.Setenv("OUTBUILD_CONFIG_DIR", filepath.Join(project, "user"))
	t.Setenv("OUTBUILD_CREDENTIAL_DIR", filepath.Join(project, "credentials"))
	var out, stderr bytes.Buffer
	run := func(args ...string) error {
		t.Helper()
		out.Reset()
		stderr.Reset()
		return Run(append(args, "--project", project, "--json", "--quiet"), &out, &stderr)
	}
	if err := run("init", "--non-interactive", "--owner", "owner", "--mode", "personal"); err != nil {
		t.Fatalf("init: %v\n%s", err, stderr.String())
	}
	all, err := skills.All()
	if err != nil {
		t.Fatal(err)
	}
	for _, dir := range skills.Dirs {
		for _, skill := range all {
			if _, err = os.Stat(filepath.Join(project, dir, skill.Name, "SKILL.md")); err != nil {
				t.Fatalf("init did not install %s/%s: %v", dir, skill.Name, err)
			}
		}
	}
	if err = run("skill", "install", "--check"); err != nil {
		t.Fatalf("check right after init: %v\n%s", err, stderr.String())
	}
	drifted := filepath.Join(project, ".claude", "skills", "outbuild-release", "SKILL.md")
	if err = os.WriteFile(drifted, []byte(strings.Replace(all[2].Content, "Finishing", "Old", 1)), 0o644); err != nil {
		t.Fatal(err)
	}
	if err = run("skill", "install", "--check"); err == nil || !strings.Contains(err.Error(), "outbuild-release") {
		t.Fatalf("check must fail and name the drifted skill, got %v", err)
	}
	if err = run("skill", "install"); err != nil {
		t.Fatalf("install: %v\n%s", err, stderr.String())
	}
	if !strings.Contains(out.String(), `"updated"`) {
		t.Fatalf("install did not report the update: %s", out.String())
	}
	if err = run("skill", "install", "--check"); err != nil {
		t.Fatalf("check after repair: %v", err)
	}
	if err = run("skill", "show", "outbuild-review"); err != nil || !strings.Contains(out.String(), "outbuild-review") {
		t.Fatalf("skill show: %v %s", err, out.String())
	}
	if err = run("skill", "show", "nope"); err == nil || !strings.Contains(err.Error(), "available") {
		t.Fatalf("unknown skill must list the available ones, got %v", err)
	}
}

func TestInitRemainsUsableWhenSkillInstallFails(t *testing.T) {
	project := t.TempDir()
	cleanupProjectDaemon(t, project)
	t.Setenv("OUTBUILD_CONFIG_DIR", filepath.Join(project, "user"))
	t.Setenv("OUTBUILD_CREDENTIAL_DIR", filepath.Join(project, "credentials"))

	blocked := filepath.Join(project, ".agents", "skills")
	if err := os.MkdirAll(filepath.Dir(blocked), 0o755); err != nil {
		t.Fatal(err)
	}
	const original = "user-managed file"
	if err := os.WriteFile(blocked, []byte(original), 0o600); err != nil {
		t.Fatal(err)
	}
	var out, stderr bytes.Buffer
	if err := Run([]string{"--project", project, "--json", "init", "--non-interactive", "--owner", "owner"}, &out, &stderr); err != nil {
		t.Fatalf("init must complete despite the skill install error: %v: %s", err, stderr.String())
	}
	if !strings.Contains(out.String(), "could not install OutBuild skills") {
		t.Fatalf("init did not report the skill install error: %s", out.String())
	}
	if got, err := os.ReadFile(blocked); err != nil || string(got) != original {
		t.Fatalf("the existing file was changed: %q, %v", got, err)
	}
	if err := Run([]string{"--project", project, "--actor", "owner", "--json", "verify"}, &out, &stderr); err != nil {
		t.Fatalf("initialized project could not verify: %v: %s", err, stderr.String())
	}
}
