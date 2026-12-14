package app

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/identity"
	"github.com/DhanushSantosh/OutBuild/internal/localcache"
	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/DhanushSantosh/OutBuild/internal/store"
	_ "modernc.org/sqlite"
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

func seedCacheProject(t *testing.T, cachePath, projectID string, signer *controlplane.Signer) {
	t.Helper()
	cache, err := localcache.Open(cachePath, signer.PublicKey())
	if err != nil {
		t.Fatal(err)
	}
	defer cache.Close()
	payload, err := model.EncodePayload("agent.register", model.AgentRegistered{
		PublicKey: signer.PublicKey(), PrincipalType: model.PrincipalHuman, DisplayName: "Owner",
	})
	if err != nil {
		t.Fatal(err)
	}
	event := controlplane.Event{
		ProjectID: projectID, Sequence: 1, ID: "evt-0001", Time: time.Now().UTC(),
		Actor: "owner", Type: "agent.register", EntityID: "owner", Payload: payload,
		ActorIntentHash: "intent", IdempotencyKey: "req-" + projectID,
	}
	event.Hash, _ = controlplane.HashEvent(event)
	receipt := controlplane.Receipt{
		ProjectID: event.ProjectID, Sequence: event.Sequence, EventID: event.ID,
		EventHash: event.Hash, ActorIntentHash: event.ActorIntentHash, CommittedAt: event.Time,
	}
	if err = signer.SignReceipt(&receipt); err != nil {
		t.Fatal(err)
	}
	if err = cache.Apply(context.Background(), event, receipt); err != nil {
		t.Fatal(err)
	}
	// Caches written before drafts moved to internal/draftstore also held a
	// drafts table; removing a project must clear its rows there too.
	db, err := sql.Open("sqlite", cachePath)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	if _, err = db.Exec(`CREATE TABLE IF NOT EXISTS drafts (project_id TEXT NOT NULL, draft_id TEXT NOT NULL,
		kind TEXT NOT NULL, body BLOB NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
		PRIMARY KEY (project_id, draft_id))`); err != nil {
		t.Fatal(err)
	}
	now := time.Now().UTC().Format(time.RFC3339Nano)
	if _, err = db.Exec(`INSERT INTO drafts VALUES (?,?,?,?,?,?)`,
		projectID, "draft-1", "message", []byte(`{"subject":"s"}`), now, now); err != nil {
		t.Fatal(err)
	}
}

func countCacheRows(t *testing.T, cachePath, table, projectID string) int {
	t.Helper()
	db, err := sql.Open("sqlite", cachePath)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	var count int
	if err := db.QueryRow(`SELECT count(*) FROM `+table+` WHERE project_id=?`, projectID).Scan(&count); err != nil {
		t.Fatal(err)
	}
	return count
}

func TestProfileRelocateAndRemoveProject(t *testing.T) {
	configDir := t.TempDir()
	credDir := t.TempDir()
	t.Setenv("OUTBUILD_CONFIG_DIR", configDir)
	t.Setenv("OUTBUILD_CREDENTIAL_DIR", credDir)
	t.Setenv("OUTBUILD_CREDENTIAL_STORE", "file")
	t.Setenv("OUTBUILD_CACHE_PATH", "")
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
	if err := saveUserConfig(identity.UserConfig{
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

	// Seed credentials (including __personal_authority__) and cache.db rows for proj-deleted + proj-other.
	creds := identity.DefaultStore()
	if err := creds.Put(identity.Credential{ProjectID: "proj-deleted", Actor: "owner", PublicKey: "pub", PrivateKey: "priv"}); err != nil {
		t.Fatal(err)
	}
	if err := creds.Put(identity.Credential{ProjectID: "proj-deleted", Actor: identity.ElevatedActor("owner"), PublicKey: "epub", PrivateKey: "epriv"}); err != nil {
		t.Fatal(err)
	}
	if err := creds.Put(identity.Credential{ProjectID: "proj-deleted", Actor: identity.PersonalAuthorityActor, PublicKey: "papub", PrivateKey: "papriv"}); err != nil {
		t.Fatal(err)
	}
	signer, err := controlplane.GenerateSigner()
	if err != nil {
		t.Fatal(err)
	}
	cachePath := filepath.Join(configDir, "cache.db")
	seedCacheProject(t, cachePath, "proj-deleted", signer)
	seedCacheProject(t, cachePath, "proj-other", signer)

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
	wantMoved := canonicalProjectRoot(movedDir)
	if cfgAfterRelocate.Profiles["proj-moved:owner"].ProjectRoot != wantMoved || cfgAfterRelocate.Profiles["proj-moved:codex"].ProjectRoot != wantMoved {
		t.Fatalf("relocated profiles have wrong root: %+v", cfgAfterRelocate.Profiles)
	}
	if cfgAfterRelocate.Profiles["proj-other:owner"].ProjectRoot != otherDir {
		t.Fatalf("other project profile was altered: %+v", cfgAfterRelocate.Profiles["proj-other:owner"])
	}

	// 4. Remove-project succeeds for a deleted directory, clears ActiveProfile, and purges all credentials + cache.db.
	// A Team join grant's stored access is a credential too (R1 L8).
	if _, err := identity.AddAuthorityAccess(creds, "proj-deleted", "codex-remote", strings.Repeat("a", 43)); err != nil {
		t.Fatal(err)
	}
	out.Reset()
	errBuf.Reset()
	removeArgs := []string{"--json", "profile", "remove-project", "--project-id", "proj-deleted"}
	badCache := filepath.Join(t.TempDir(), "cache.db")
	if err := os.WriteFile(badCache, bytes.Repeat([]byte("invalid SQLite file"), 200), 0o600); err != nil {
		t.Fatal(err)
	}
	t.Setenv("OUTBUILD_CACHE_PATH", badCache)
	if err := Run(removeArgs, &out, &errBuf); err == nil || !bytes.Contains(errBuf.Bytes(), []byte("purge local cache")) {
		t.Fatalf("expected cache cleanup failure, got %v %s", err, errBuf.String())
	}
	retryConfig, err := identity.LoadUserConfig()
	if err != nil {
		t.Fatal(err)
	}
	if _, ok := retryConfig.Profiles["proj-deleted:owner"]; !ok {
		t.Fatal("failed cleanup removed the profile required for retry")
	}
	if _, err := creds.Get("proj-deleted", "owner"); err != nil {
		t.Fatalf("failed cache cleanup removed the signing credential: %v", err)
	}
	t.Setenv("OUTBUILD_CACHE_PATH", "")
	out.Reset()
	errBuf.Reset()
	if err := Run(removeArgs, &out, &errBuf); err != nil {
		t.Fatalf("remove-project failed: %v %s", err, errBuf.String())
	}
	var removeResp struct {
		OK     bool `json:"ok"`
		Result struct {
			ProjectID       string   `json:"project_id"`
			ProfilesRemoved []string `json:"profiles_removed"`
			KeyringRemoved  []string `json:"keyring_removed"`
			CachePurged     bool     `json:"cache_purged"`
		} `json:"result"`
	}
	if err := json.Unmarshal(out.Bytes(), &removeResp); err != nil {
		t.Fatalf("decode remove-project response: %v (%s)", err, out.String())
	}
	if !removeResp.OK || len(removeResp.Result.ProfilesRemoved) != 1 || len(removeResp.Result.KeyringRemoved) != 4 || !removeResp.Result.CachePurged {
		t.Fatalf("unexpected remove-project response: %+v", removeResp)
	}
	if grants, _ := identity.AuthorityAccess(creds, "proj-deleted"); len(grants) != 0 {
		t.Fatalf("remove-project left the Team access behind: %v", grants)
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
	for _, actor := range []string{"owner", identity.ElevatedActor("owner"), identity.PersonalAuthorityActor} {
		if _, getErr := creds.Get("proj-deleted", actor); getErr == nil {
			t.Fatalf("expected credential %q to be purged", actor)
		}
	}
	for _, table := range []string{"projects", "events", "drafts"} {
		if got := countCacheRows(t, cachePath, table, "proj-deleted"); got != 0 {
			t.Fatalf("cache.db %s still has %d rows for proj-deleted", table, got)
		}
		if got := countCacheRows(t, cachePath, table, "proj-other"); got == 0 {
			t.Fatalf("cache.db %s lost rows for unrelated proj-other", table)
		}
	}
}

func TestProfileUseAcceptsOneName(t *testing.T) {
	t.Setenv("OUTBUILD_CONFIG_DIR", t.TempDir())
	root := t.TempDir()
	writeTestProjectConfig(t, root, "proj-fixture")
	const name = "proj-fixture:owner"
	config := identity.UserConfig{Profiles: map[string]identity.Profile{
		name: {Name: name, ProjectID: "proj-fixture", ProjectRoot: root, Actor: "owner", PrincipalType: identity.PrincipalTypeHuman},
	}}
	if err := saveUserConfig(config); err != nil {
		t.Fatal(err)
	}
	tests := []struct {
		args      []string
		wantError string
	}{
		{args: []string{name}},
		{args: []string{"--name", name}},
		{wantError: "a profile name is required"},
		{args: []string{name, "--name", name}, wantError: "positional name or with --name"},
		{args: []string{name, "extra"}, wantError: "accepts at most 1 arg"},
		{args: []string{"missing"}, wantError: `profile "missing" not found`},
	}
	for _, test := range tests {
		var out, diagnostics bytes.Buffer
		args := append([]string{"--json", "profile", "use"}, test.args...)
		err := Run(args, &out, &diagnostics)
		if test.wantError == "" {
			if err != nil || !bytes.Contains(out.Bytes(), []byte(`"active":"`+name+`"`)) {
				t.Fatalf("%v: got %v, %s %s", args, err, &out, &diagnostics)
			}
		} else if err == nil || !bytes.Contains(diagnostics.Bytes(), []byte(test.wantError)) && !strings.Contains(err.Error(), test.wantError) {
			t.Fatalf("%v: wanted %q, got %v, %s", args, test.wantError, err, &diagnostics)
		}
	}
}

func TestAutoRelocateStaleProfilesOnProjectAccess(t *testing.T) {
	configDir := t.TempDir()
	t.Setenv("OUTBUILD_CONFIG_DIR", configDir)
	t.Setenv("CLAUDE_CODE_SESSION_ID", "")
	t.Setenv("CODEX_THREAD_ID", "")

	movedDir := filepath.Join(t.TempDir(), "RenamedProject")
	stillExistingOldDir := filepath.Join(t.TempDir(), "OriginalCopy")
	copiedDir := filepath.Join(t.TempDir(), "CopiedCopy")
	for _, dir := range []string{movedDir, stillExistingOldDir, copiedDir} {
		if err := os.MkdirAll(dir, 0o755); err != nil {
			t.Fatal(err)
		}
	}
	writeTestProjectConfig(t, movedDir, "proj-auto")
	writeTestProjectConfig(t, stillExistingOldDir, "proj-copied")
	writeTestProjectConfig(t, copiedDir, "proj-copied")

	missingOldPath := filepath.Join(t.TempDir(), "OldProjectPath")
	if err := saveUserConfig(identity.UserConfig{
		Profiles: map[string]identity.Profile{
			"proj-auto:owner":   {Name: "proj-auto:owner", ProjectID: "proj-auto", Actor: "owner", ProjectRoot: missingOldPath},
			"proj-auto:codex":   {Name: "proj-auto:codex", ProjectID: "proj-auto", Actor: "codex", ProjectRoot: missingOldPath},
			"proj-copied:owner": {Name: "proj-copied:owner", ProjectID: "proj-copied", Actor: "owner", ProjectRoot: canonicalProjectRoot(stillExistingOldDir)},
		},
	}); err != nil {
		t.Fatal(err)
	}

	// Opening moved project auto-relocates stale profiles when old path is gone.
	var out, errBuf bytes.Buffer
	if err := Run([]string{"--json", "--project", movedDir, "--actor", "owner", "config"}, &out, &errBuf); err != nil {
		t.Fatalf("config on moved project failed: %v %s", err, errBuf.String())
	}
	cfg, err := identity.LoadUserConfig()
	if err != nil {
		t.Fatal(err)
	}
	wantMoved := canonicalProjectRoot(movedDir)
	if cfg.Profiles["proj-auto:owner"].ProjectRoot != wantMoved || cfg.Profiles["proj-auto:codex"].ProjectRoot != wantMoved {
		t.Fatalf("expected auto-relocated roots %q, got %+v", wantMoved, cfg.Profiles)
	}

	// Opening a copied directory must NOT hijack profiles while the original path still exists.
	out.Reset()
	errBuf.Reset()
	if err := Run([]string{"--json", "--project", copiedDir, "--actor", "owner", "config"}, &out, &errBuf); err != nil {
		t.Fatalf("config on copied project failed: %v %s", err, errBuf.String())
	}
	cfgAfterCopy, err := identity.LoadUserConfig()
	if err != nil {
		t.Fatal(err)
	}
	if cfgAfterCopy.Profiles["proj-copied:owner"].ProjectRoot != canonicalProjectRoot(stillExistingOldDir) {
		t.Fatalf("original profile root hijacked by copy: %+v", cfgAfterCopy.Profiles["proj-copied:owner"])
	}
}
