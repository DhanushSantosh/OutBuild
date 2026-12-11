package model

import (
	"fmt"
	"reflect"
	"testing"
	"time"
)

func taskState(n int) State {
	st := EmptyState()
	for i := 1; i <= n; i++ {
		id := fmt.Sprintf("t%02d", i)
		st.Tasks[id] = Task{ID: id, Status: "OPEN", EntityClock: EntityClock{UpdatedSequence: uint64(i)}}
	}
	return st
}

func walk(t *testing.T, st State, request ViewRequest, now time.Time) []string {
	t.Helper()
	var all []string
	for pages := 0; ; pages++ {
		if pages > 100 {
			t.Fatal("paging did not terminate")
		}
		page, err := request.Compute(st, now)
		if err != nil {
			t.Fatal(err)
		}
		if limit, _ := request.BoundedLimit(); len(page.Order) > limit {
			t.Fatalf("page of %d exceeds limit %d", len(page.Order), limit)
		}
		all = append(all, page.Order...)
		if page.NextCursor == "" {
			return all
		}
		request.Cursor = page.NextCursor
	}
}

// TestViewPagesVisitEveryItemOnceInOrder is R1 D14: list outputs are
// bounded and a cursor walks the whole collection without gaps or repeats.
func TestViewPagesVisitEveryItemOnceInOrder(t *testing.T) {
	now := time.Now().UTC()
	st := taskState(7)
	// Equal sequences fall back to ID order.
	st.Tasks["t08"] = Task{ID: "t08", Status: "DONE", EntityClock: EntityClock{UpdatedSequence: 7}}
	got := walk(t, st, ViewRequest{View: ViewTasks, Limit: 3}, now)
	want := []string{"t07", "t08", "t06", "t05", "t04", "t03", "t02", "t01"}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("pages visited %v, want %v", got, want)
	}
	if got := walk(t, st, ViewRequest{View: ViewTasks, Status: []string{"done"}}, now); !reflect.DeepEqual(got, []string{"t08"}) {
		t.Fatalf("status filter gave %v", got)
	}
}

func TestViewCursorIsStableWhenItemsArrive(t *testing.T) {
	now := time.Now().UTC()
	st := taskState(6)
	first, err := ViewRequest{View: ViewTasks, Limit: 3}.Compute(st, now)
	if err != nil {
		t.Fatal(err)
	}
	st.Tasks["t99"] = Task{ID: "t99", EntityClock: EntityClock{UpdatedSequence: 99}}
	second, err := ViewRequest{View: ViewTasks, Limit: 3, Cursor: first.NextCursor}.Compute(st, now)
	if err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(second.Order, []string{"t03", "t02", "t01"}) || second.NextCursor != "" {
		t.Fatalf("a new item shifted the next page: %v next=%q", second.Order, second.NextCursor)
	}
}

func TestViewRequestBounds(t *testing.T) {
	for _, request := range []ViewRequest{
		{View: ViewTasks, Limit: -1}, {View: ViewTasks, Limit: 501},
		{View: ViewTasks, Cursor: "not-a-cursor"}, {View: "everything"},
		{View: ViewAttention, Cursor: encodeViewCursor(1, "x")},
	} {
		if _, err := request.Compute(taskState(1), time.Now()); err == nil {
			t.Fatalf("%+v should be rejected", request)
		}
	}
	page, err := ViewRequest{View: ViewTasks}.Compute(taskState(DefaultViewLimit+5), time.Now())
	if err != nil || len(page.Order) != DefaultViewLimit || page.NextCursor == "" {
		t.Fatalf("default page: %d items, next=%q, err=%v", len(page.Order), page.NextCursor, err)
	}
}

func TestAttentionSectionsAreCappedAndCounted(t *testing.T) {
	now := time.Now().UTC()
	st := taskState(5)
	st.Agents["claude"] = Agent{ID: "claude", Role: RoleOrchestrator, Status: "ACTIVE"}
	for id, task := range st.Tasks {
		task.Status, task.Owner = "BLOCKED", "claude"
		st.Tasks[id] = task
	}
	page, err := ViewRequest{View: ViewAttention, Actor: "claude", Limit: 2}.Compute(st, now)
	if err != nil {
		t.Fatal(err)
	}
	a := page.Attention
	if len(a.BlockedTasks) != 2 || len(a.AssignedTasks) != 2 {
		t.Fatalf("sections not capped: blocked=%d assigned=%d", len(a.BlockedTasks), len(a.AssignedTasks))
	}
	if a.Truncated["blocked_tasks"] != 3 || a.Truncated["assigned_tasks"] != 3 {
		t.Fatalf("truncated counts: %v", a.Truncated)
	}
	if _, kept := a.BlockedTasks["t05"]; !kept {
		t.Fatalf("the newest blocked task must be kept: %v", a.BlockedTasks)
	}
	full, _ := ViewRequest{View: ViewAttention, Actor: "claude"}.Compute(st, now)
	if full.Attention.Truncated != nil {
		t.Fatalf("an uncapped attention must not report truncation: %v", full.Attention.Truncated)
	}
}
