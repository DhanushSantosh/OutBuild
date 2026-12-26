package app

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestProjectUpgradeStatusNoLongerExists(t *testing.T) {
	t.Setenv("OUTBUILD_CONFIG_DIR", filepath.Join(t.TempDir(), "config"))
	t.Setenv("OUTBUILD_CREDENTIAL_DIR", filepath.Join(t.TempDir(), "credentials"))
	project := t.TempDir()
	var stdout, stderr bytes.Buffer
	run := func(args ...string) error {
		stdout.Reset()
		stderr.Reset()
		args = append(args, "--project", project, "--json", "--quiet")
		return Run(args, &stdout, &stderr)
	}
	if err := run("init", "--non-interactive", "--owner", "owner", "--mode", "personal"); err != nil {
		t.Fatalf("init: %v\n%s", err, stderr.String())
	}
	if err := run("project", "upgrade", "status"); err == nil {
		t.Fatal("expected `project upgrade status` to no longer exist")
	}
	if err := run("project", "upgrade", "plan"); err != nil {
		t.Fatalf("project upgrade plan: %v\n%s", err, stderr.String())
	}
}

// The Mac app previews a plan, then applies it by digest (RFC 0054).
func TestProjectUpgradeRefusesAPlanThatChangedAfterReview(t *testing.T) {
	t.Setenv("OUTBUILD_CONFIG_DIR", filepath.Join(t.TempDir(), "config"))
	t.Setenv("OUTBUILD_CREDENTIAL_DIR", filepath.Join(t.TempDir(), "credentials"))
	project := t.TempDir()
	var stdout, stderr bytes.Buffer
	run := func(args ...string) error {
		stdout.Reset()
		stderr.Reset()
		return Run(append(args, "--project", project, "--json", "--non-interactive"), &stdout, &stderr)
	}
	if err := run("init", "--owner", "owner", "--mode", "personal"); err != nil {
		t.Fatalf("init: %v\n%s", err, stderr.String())
	}
	configPath := filepath.Join(project, ".outbuild", "config.json")
	setVersion := func(version string) []byte {
		t.Helper()
		raw, err := os.ReadFile(configPath)
		if err != nil {
			t.Fatal(err)
		}
		var config map[string]any
		if err = json.Unmarshal(raw, &config); err != nil {
			t.Fatal(err)
		}
		config["toolkit_version"] = version
		if raw, err = json.Marshal(config); err != nil {
			t.Fatal(err)
		}
		if err = os.WriteFile(configPath, raw, 0o600); err != nil {
			t.Fatal(err)
		}
		return raw
	}
	digest := func() string {
		t.Helper()
		if err := run("project", "upgrade", "plan"); err != nil {
			t.Fatalf("plan: %v\n%s", err, stderr.String())
		}
		var envelope struct {
			Result struct {
				Projects []struct {
					ProjectID string `json:"project_id"`
					Digest    string `json:"digest"`
				} `json:"projects"`
			} `json:"result"`
		}
		if err := json.Unmarshal(stdout.Bytes(), &envelope); err != nil || len(envelope.Result.Projects) != 1 {
			t.Fatalf("decode plan: %v\n%s", err, stdout.String())
		}
		if envelope.Result.Projects[0].ProjectID == "" {
			t.Fatal("the plan must name its project")
		}
		return envelope.Result.Projects[0].Digest
	}
	setVersion("0.0.1")
	reviewed := digest()
	if reviewed == "" || reviewed != digest() {
		t.Fatal("the same plan must keep one digest")
	}
	changed := setVersion("0.0.2")
	err := run("project", "upgrade", "--plan", reviewed)
	if err == nil || !strings.Contains(stderr.String(), `"code":"UPGRADE_PLAN_CHANGED"`) {
		t.Fatalf("expected UPGRADE_PLAN_CHANGED, got %v\n%s", err, stderr.String())
	}
	if after, readErr := os.ReadFile(configPath); readErr != nil || !bytes.Equal(after, changed) {
		t.Fatal("a refused plan changed the project")
	}
	for _, args := range [][]string{{"--plan", ""}, {"--plan", reviewed, "--yes"}, {"--plan", reviewed, "--all-known"}} {
		if err = run(append([]string{"project", "upgrade"}, args...)...); err == nil {
			t.Fatalf("%q must be refused", args)
		}
	}
}
