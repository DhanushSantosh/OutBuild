package projectlifecycle

import (
	"context"
	"os"
	"path/filepath"
	"testing"

	"github.com/DhanushSantosh/OutBuild/internal/runtimeinit"
	"github.com/DhanushSantosh/OutBuild/internal/store"
)

// TestUpgradeRemovesALeftoverPersonalCache is R1 D3: Personal projects no
// longer keep a cache copy of their history. A current project that still
// has one gets an automatic action that deletes it and leaves the signed
// history alone.
func TestUpgradeRemovesALeftoverPersonalCache(t *testing.T) {
	root := t.TempDir()
	t.Setenv("OUTBUILD_CREDENTIAL_DIR", filepath.Join(t.TempDir(), "credentials"))
	t.Setenv("OUTBUILD_CONFIG_DIR", filepath.Join(t.TempDir(), "config"))
	store.RuntimeVersion = "0.2.0"
	store.RuntimeBuildID = "build"
	t.Cleanup(func() { store.RuntimeVersion, store.RuntimeBuildID = "", "" })
	if _, err := runtimeinit.Initialize(context.Background(), runtimeinit.Config{
		ProjectRoot: root, Owner: "owner", Mode: "personal",
	}); err != nil {
		t.Fatal(err)
	}
	cachePath := runtimeinit.LegacyProjectionPath(root)
	if _, err := os.Stat(cachePath); !os.IsNotExist(err) {
		t.Fatalf("a new Personal project must not create a cache copy: %v", err)
	}
	plan, _, err := Inspect(root, "0.2.0", "build")
	if err != nil {
		t.Fatal(err)
	}
	if len(plan.Actions) != 0 {
		t.Fatalf("a fresh project needs no actions, got %+v", plan.Actions)
	}

	if err = os.MkdirAll(filepath.Dir(cachePath), 0o700); err != nil {
		t.Fatal(err)
	}
	cache, err := sqliteOpen(cachePath)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = cache.Exec(`PRAGMA journal_mode=WAL; CREATE TABLE events (project_id TEXT, sequence INTEGER)`); err != nil {
		t.Fatal(err)
	}
	if err = cache.Close(); err != nil {
		t.Fatal(err)
	}
	before := eventBytes(t, runtimeinit.DatabasePath(root))
	plan, _, err = Inspect(root, "0.2.0", "build")
	if err != nil {
		t.Fatal(err)
	}
	if len(plan.Actions) != 1 || plan.Actions[0].Component != "projection_cache" ||
		!plan.Actions[0].Automatic || plan.RequiresConfirmation {
		t.Fatalf("want one automatic cache removal, got %+v", plan)
	}
	result, err := Reconcile(context.Background(), Options{
		Root: root, Version: "0.2.0", BuildID: "build", Apply: true, StopDaemon: false,
	})
	if err != nil {
		t.Fatal(err)
	}
	if !result.CacheInvalidated {
		t.Fatalf("cache removal was not reported: %+v", result)
	}
	for _, suffix := range []string{"", "-wal", "-shm"} {
		if _, err = os.Stat(cachePath + suffix); !os.IsNotExist(err) {
			t.Fatalf("%s survived the upgrade: %v", cachePath+suffix, err)
		}
	}
	if after := eventBytes(t, runtimeinit.DatabasePath(root)); string(before) != string(after) {
		t.Fatal("signed history changed while removing the cache copy")
	}
}
