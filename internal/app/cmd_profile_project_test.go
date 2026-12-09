package app

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"testing"

	"github.com/DhanushSantosh/OutBuild/internal/identity"
	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/DhanushSantosh/OutBuild/internal/store"
)

func writeTestProjectConfig(t *testing.T, root, projectID string) {
	t.Helper()
	runtimeDir := filepath.Join(root, store.Runtime)
	if err := os.MkdirAll(runtimeDir, 0o755); err != nil {
		t.Fatal(err)
	}
	cfg := store.Config{
		SchemaVersion:        model.SchemaVersion,
		ProjectFormatVersion: store.ProjectFormatVersion,
		ProjectID:            projectID,
		Owner:                "owner",
		RuntimeMode:          "personal",
	}
	raw, err := json.MarshalIndent(cfg, "", "  ")
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(runtimeDir, "config.json"), raw, 0o600); err != nil {
		t.Fatal(err)
	}
}

func TestProfileRelocateAndRemoveProject(t *testing.T) {
	configDir := t.TempDir()
	credDir := t.TempDir()
	t.Setenv("OUTBUILD_CONFIG_DIR", configDir)
	t.Setenv("OUTBUILD_CREDENTIAL_DIR", credDir)
	t.Setenv("OUTBUILD_CREDENTIAL_STORE", "file")
	t.Setenv("CLAUDE_CODE_SESSION_ID", "")
	t.Setenv("CODEX_THREAD_ID", "")

	// Create two initialized project directories on disk plus one uninitialized folder.
	movedDir := filepath.Join(t.TempDir(), "OutBuildMoved")
	otherDir := filepath.Join(t.TempDir(), "OtherProject")
	uninitDir := filepath.Join(t.TempDir(), "NotInitialized")
	for _, dir := range []string{movedDir, otherDir, uninitDir} {
		if err := os.MkdirAll(dir, 0o755); err != nil {
			t.Fatal(err)
		}
	}
	writeTestProjectConfig(t, movedDir, "proj-moved")
	writeTestProjectConfig(t, otherDir, "proj-other")

	// Seed user config pointing proj-moved at a missing path, plus a deleted project.
	missingOldPath := filepath.Join(t.TempDir(), "OldAgentComms")
	deletedPath := filepath.Join(t.TempDir(), "GoneProject")
	if err := identity.SaveUserConfig(identity.UserConfig{
		ActiveProfile: "proj-deleted:owner",
		Profiles: map[string]identity.Profile{
			"proj-moved:owner":   {Name: "proj-moved:owner", ProjectID: "proj-moved", Actor: "owner", ProjectRoot: missingOldPath},
			"proj-moved:codex":   {Name: "proj-moved:codex", ProjectID: "proj-moved", Actor: "codex", ProjectRoot: missingOldPath},
			"proj-other:owner":   {Name: "proj-other:owner", ProjectID: "proj-other", Actor: "owner", ProjectRoot: otherDir},
			"proj-deleted:owner": {Name: "proj-deleted:owner", ProjectID: "proj-deleted", Actor: "owner", ProjectRoot: deletedPath},
		},
	}); err != nil {
		t.Fatal(err)
	}

	// Seed credentials for proj-deleted so we can verify credential purging.
	creds := identity.DefaultStore()
	if err := creds.Put(identity.Credential{ProjectID: "proj-deleted", Actor: "owner", PublicKey: "pub", PrivateKey: "priv"}); err != nil {
		t.Fatal(err)
	}
	if err := creds.Put(identity.Credential{ProjectID: "proj-deleted", Actor: identity.ElevatedActor("owner"), PublicKey: "epub", PrivateKey: "epriv"}); err != nil {
		t.Fatal(err)
	}

	// 1. Relocate fails on uninitialized directory.
	var out, errBuf bytes.Buffer
	if err := Run([]string{"--json", "profile", "relocate", "--project-id", "proj-moved", "--path", uninitDir}, &out, &errBuf); err == nil {
		t.Fatal("expected relocate to fail for uninitialized directory")
	}

	// 2. Relocate fails when target directory belongs to a different project ID.
	out.Reset()
	errBuf.Reset()
	if err := Run([]string{"--json", "profile", "relocate", "--project-id", "proj-moved", "--path", otherDir}, &out, &errBuf); err == nil {
		t.Fatal("expected relocate to fail for mismatched project ID")
	}

	// 3. Relocate succeeds when target directory matches proj-moved.
	out.Reset()
	errBuf.Reset()
	if err := Run([]string{"--json", "profile", "relocate", "--project-id", "proj-moved", "--path", movedDir}, &out, &errBuf); err != nil {
		t.Fatalf("relocate failed: %v %s", err, errBuf.String())
	}
	var relocateResp struct {
		OK     bool `json:"ok"`
		Result struct {
			ProjectID       string   `json:"project_id"`
			ProjectRoot     string   `json:"project_root"`
			ProfilesUpdated []string `json:"profiles_updated"`
		} `json:"result"`
	}
	if err := json.Unmarshal(out.Bytes(), &relocateResp); err != nil {
		t.Fatalf("decode relocate response: %v (%s)", err, out.String())
	}
	if !relocateResp.OK || len(relocateResp.Result.ProfilesUpdated) != 2 {
		t.Fatalf("unexpected relocate response: %+v", relocateResp)
	}
	cfgAfterRelocate, err := identity.LoadUserConfig()
	if err != nil {
		t.Fatal(err)
	}
	wantMoved := movedDir
	if evalPath, evalErr := filepath.EvalSymlinks(movedDir); evalErr == nil {
		wantMoved = filepath.Clean(evalPath)
	}
	if cfgAfterRelocate.Profiles["proj-moved:owner"].ProjectRoot != wantMoved || cfgAfterRelocate.Profiles["proj-moved:codex"].ProjectRoot != wantMoved {
		t.Fatalf("relocated profiles have wrong root: %+v", cfgAfterRelocate.Profiles)
	}
	if cfgAfterRelocate.Profiles["proj-other:owner"].ProjectRoot != otherDir {
		t.Fatalf("other project profile was altered: %+v", cfgAfterRelocate.Profiles["proj-other:owner"])
	}

	// 4. Remove-project succeeds for a deleted directory, clears ActiveProfile, and purges credentials.
	out.Reset()
	errBuf.Reset()
	if err := Run([]string{"--json", "profile", "remove-project", "--project-id", "proj-deleted"}, &out, &errBuf); err != nil {
		t.Fatalf("remove-project failed: %v %s", err, errBuf.String())
	}
	var removeResp struct {
		OK     bool `json:"ok"`
		Result struct {
			ProjectID       string   `json:"project_id"`
			ProfilesRemoved []string `json:"profiles_removed"`
			KeyringRemoved  []string `json:"keyring_removed"`
		} `json:"result"`
	}
	if err := json.Unmarshal(out.Bytes(), &removeResp); err != nil {
		t.Fatalf("decode remove-project response: %v (%s)", err, out.String())
	}
	if !removeResp.OK || len(removeResp.Result.ProfilesRemoved) != 1 || len(removeResp.Result.KeyringRemoved) != 2 {
		t.Fatalf("unexpected remove-project response: %+v", removeResp)
	}
	cfgAfterRemove, err := identity.LoadUserConfig()
	if err != nil {
		t.Fatal(err)
	}
	if cfgAfterRemove.ActiveProfile != "" {
		t.Fatalf("ActiveProfile = %q, want empty after removing active project", cfgAfterRemove.ActiveProfile)
	}
	if _, exists := cfgAfterRemove.Profiles["proj-deleted:owner"]; exists {
		t.Fatal("proj-deleted:owner still present after remove-project")
	}
	if _, getErr := creds.Get("proj-deleted", "owner"); getErr == nil {
		t.Fatal("expected primary credential to be purged")
	}
	if _, getErr := creds.Get("proj-deleted", identity.ElevatedActor("owner")); getErr == nil {
		t.Fatal("expected elevated credential to be purged")
	}
}
