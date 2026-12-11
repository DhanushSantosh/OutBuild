// Mirrors run.go's own !js constraint -- the code under test here does not
// exist in a js/wasm build.
//go:build !js

package daemon

import (
	"context"
	"errors"
	"testing"
	"time"
)

func TestDeliveryCoordinatorKeepsSynchronizingAfterTransientFailure(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	calls := make(chan string, 2)
	stopped := make(chan struct{})
	go func() {
		runDeliveryCoordinator(ctx, "project", time.Millisecond, func(_ context.Context, projectID string) error {
			select {
			case calls <- projectID:
			default:
			}
			return errors.New("temporary authority outage")
		})
		close(stopped)
	}()

	for call := 0; call < 2; call++ {
		select {
		case projectID := <-calls:
			if projectID != "project" {
				t.Fatalf("coordinator synchronized project %q", projectID)
			}
		case <-time.After(time.Second):
			t.Fatal("delivery coordinator stopped after a transient failure")
		}
	}
	cancel()
	select {
	case <-stopped:
	case <-time.After(time.Second):
		t.Fatal("delivery coordinator did not stop after cancellation")
	}
}

// TestDaemonLifecycleEndsIdleAndOrphanedDaemons is R1 D4: a daemon used to
// run forever, even after its project folder was deleted.
func TestDaemonLifecycleEndsIdleAndOrphanedDaemons(t *testing.T) {
	previous := lifecycleCheckInterval
	lifecycleCheckInterval = 10 * time.Millisecond
	t.Cleanup(func() { lifecycleCheckInterval = previous })
	run := func(activity *activityTracker, idle time.Duration, root, projectID string) bool {
		stopped := make(chan struct{})
		ctx, cancel := context.WithCancel(context.Background())
		defer cancel()
		go watchLifecycle(ctx, activity, idle, root, projectID, func() { close(stopped) })
		select {
		case <-stopped:
			return true
		case <-time.After(300 * time.Millisecond):
			return false
		}
	}
	if !run(newActivityTracker(), 50*time.Millisecond, "", "") {
		t.Fatal("an idle daemon did not stop")
	}
	busy := newActivityTracker()
	busy.inFlight.Add(1) // a long-lived stream keeps the daemon alive
	if run(busy, 50*time.Millisecond, "", "") {
		t.Fatal("a daemon with a request in flight stopped as idle")
	}
	if !run(newActivityTracker(), -1, t.TempDir(), "project-that-is-gone") {
		t.Fatal("a daemon whose project folder has no OutBuild config did not stop")
	}
	if run(newActivityTracker(), -1, "", "") {
		t.Fatal("a daemon with idle exit disabled and no project stopped")
	}
	// cmd/outbuild-daemon serves every project ("*") from no project folder.
	if run(newActivityTracker(), -1, t.TempDir(), "*") {
		t.Fatal("the standalone multi-project daemon stopped for want of a project folder")
	}
}
