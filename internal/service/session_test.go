package service_test

import (
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/DhanushSantosh/OutBuild/internal/testsupport"
)

// An unlocked session signs through the daemon, so the stored key is not
// read for each action. Locking it makes the next action read the key again.
func TestUnlockedSessionSignsWithoutReadingTheStoredKey(t *testing.T) {
	svc, root := testsupport.StartPersonalProject(t)
	status, err := svc.UnlockSession("owner", time.Minute)
	if err != nil || !status.Unlocked || time.Until(status.Expires) <= 0 {
		t.Fatalf("unlock: %+v %v", status, err)
	}
	if got, err := svc.SessionStatus("owner"); err != nil || !got.Unlocked {
		t.Fatalf("status after unlock: %+v %v", got, err)
	}

	credentials := filepath.Join(root, "credentials")
	hidden := filepath.Join(root, "credentials-hidden")
	if err := os.Rename(credentials, hidden); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.Rename(hidden, credentials) })
	task := model.TaskCreated{Title: "Signed by the session", Repository: "local", Branch: "main", Resources: []string{"src"}, Risk: "ROUTINE"}
	event, err := svc.Execute("owner", "task.create", "session-task", task)
	if err != nil || event.Actor != "owner" {
		t.Fatalf("session signing: %+v %v", event, err)
	}

	if err := svc.LockSession("owner"); err != nil {
		t.Fatal(err)
	}
	if got, err := svc.SessionStatus("owner"); err != nil || got.Unlocked {
		t.Fatalf("status after lock: %+v %v", got, err)
	}
	task.Title = "Needs the stored key"
	if _, err := svc.Execute("owner", "task.create", "locked-task", task); err == nil {
		t.Fatal("a locked session signed without the stored key")
	}
	if err := os.Rename(hidden, credentials); err != nil {
		t.Fatal(err)
	}
	if _, err := svc.Execute("owner", "task.create", "locked-task", task); err != nil {
		t.Fatalf("stored key after lock: %v", err)
	}
}
