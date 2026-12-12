package projectlifecycle

import (
	"testing"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
)

// seedLegacyCacheDraft writes draft into the drafts table that caches held
// before drafts moved to internal/draftstore, so upgrade tests start from
// the on-disk shape a real old project has.
func seedLegacyCacheDraft(t *testing.T, cachePath string, draft controlplane.Draft) {
	t.Helper()
	db, err := sqliteOpen(cachePath)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	if _, err = db.Exec(`CREATE TABLE IF NOT EXISTS drafts (
    project_id TEXT NOT NULL,
    draft_id TEXT NOT NULL,
    kind TEXT NOT NULL,
    body BLOB NOT NULL,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    PRIMARY KEY (project_id, draft_id)
)`); err != nil {
		t.Fatal(err)
	}
	updated := draft.UpdatedAt
	if updated.IsZero() {
		updated = draft.CreatedAt
	}
	if _, err = db.Exec(`INSERT INTO drafts (project_id,draft_id,kind,body,created_at,updated_at) VALUES (?,?,?,?,?,?)`,
		draft.ProjectID, draft.ID, draft.Kind, []byte(draft.Body),
		draft.CreatedAt.Format(time.RFC3339Nano), updated.Format(time.RFC3339Nano)); err != nil {
		t.Fatal(err)
	}
}
