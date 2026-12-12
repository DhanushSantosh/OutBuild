package projectlifecycle

import (
	"bytes"
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DhanushSantosh/OutBuild/internal/runtimeinit"
	"github.com/DhanushSantosh/OutBuild/internal/store"
)

// legacyLayoutProject creates a Personal project and puts its database
// where projects before R7 kept it, under cache/.
func legacyLayoutProject(t *testing.T) string {
	t.Helper()
	root := t.TempDir()
	t.Setenv("OUTBUILD_CREDENTIAL_DIR", filepath.Join(t.TempDir(), "credentials"))
	t.Setenv("OUTBUILD_CONFIG_DIR", filepath.Join(t.TempDir(), "config"))
	store.RuntimeVersion = "0.1.0"
	store.RuntimeBuildID = "old-build"
	if _, err := runtimeinit.Initialize(context.Background(), runtimeinit.Config{ProjectRoot: root, Owner: "owner", Mode: "personal"}); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(filepath.Dir(runtimeinit.LegacyDatabasePath(root)), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.Rename(runtimeinit.DatabasePath(root), runtimeinit.LegacyDatabasePath(root)); err != nil {
		t.Fatal(err)
	}
	return root
}

// TestUpgradeMovesThePersonalDatabaseOutOfTheCacheFolder is R1 D6: the
// only copy of a Personal project's history lived in a folder named
// cache/, where clearing caches deletes it.
func TestUpgradeMovesThePersonalDatabaseOutOfTheCacheFolder(t *testing.T) {
	root := legacyLayoutProject(t)
	before := eventBytes(t, runtimeinit.LegacyDatabasePath(root))
	plan, _, err := Inspect(root, "0.1.0", "old-build")
	if err != nil {
		t.Fatal(err)
	}
	found := false
	for _, action := range plan.Actions {
		if action.Component == "personal_authority_location" {
			found = action.Automatic
		}
	}
	if !found {
		t.Fatalf("an old-layout project must plan an automatic move: %+v", plan.Actions)
	}
	result, err := Reconcile(context.Background(), Options{Root: root, Version: "0.2.0", BuildID: "new-build", Apply: true, Approved: true})
	if err != nil {
		t.Fatal(err)
	}
	if _, err = os.Stat(runtimeinit.LegacyDatabasePath(root)); !os.IsNotExist(err) {
		t.Fatalf("the legacy database is still in cache/: %v", err)
	}
	if after := eventBytes(t, runtimeinit.DatabasePath(root)); !bytes.Equal(before, after) {
		t.Fatal("moving the database changed its signed events")
	}
	if _, err = os.Stat(filepath.Join(result.BackupPath, "personal-authority.db")); err != nil {
		t.Fatalf("the upgrade backup has no copy of the database: %v", err)
	}
	ignore, _ := os.ReadFile(filepath.Join(root, store.Runtime, ".gitignore"))
	if !strings.Contains(string(ignore), "data/") {
		t.Fatalf("the runtime .gitignore must keep data/ out of version control: %q", ignore)
	}
	if plan, _, err = Inspect(root, "0.2.0", "new-build"); err != nil || len(plan.Actions) != 0 {
		t.Fatalf("a moved project must need nothing further: %+v %v", plan.Actions, err)
	}
}

// TestDatabaseMoveResumes covers a restart after the destination folder
// was staged and checks that a second move does nothing.
func TestDatabaseMoveResumes(t *testing.T) {
	root := legacyLayoutProject(t)
	legacy, current := runtimeinit.LegacyDatabasePath(root), runtimeinit.DatabasePath(root)
	if err := os.MkdirAll(filepath.Dir(current), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := movePersonalDatabase(root); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(current); err != nil {
		t.Fatalf("resume did not move the database: %v", err)
	}
	if _, err := os.Stat(legacy); !os.IsNotExist(err) {
		t.Fatalf("legacy database left behind: %v", err)
	}
	if err := movePersonalDatabase(root); err != nil {
		t.Fatalf("a second run must be a no-op: %v", err)
	}
}

// TestTwoDatabaseCopiesAreRefused never picks one of two histories.
func TestTwoDatabaseCopiesAreRefused(t *testing.T) {
	root := legacyLayoutProject(t)
	raw, _ := os.ReadFile(runtimeinit.LegacyDatabasePath(root))
	if err := os.WriteFile(runtimeinit.DatabasePath(root), raw, 0o600); err != nil {
		t.Fatal(err)
	}
	if _, _, err := Inspect(root, "0.2.0", "new-build"); err == nil || !strings.Contains(err.Error(), "both") {
		t.Fatalf("two copies must be refused, got %v", err)
	}
	if err := movePersonalDatabase(root); err == nil {
		t.Fatal("the move must refuse two copies")
	}
}
