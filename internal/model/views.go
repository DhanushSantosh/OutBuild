package model

import (
	"encoding/base64"
	"errors"
	"fmt"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
)

// DefaultViewLimit is how many items a list view returns when the caller
// names no limit. Every list output is bounded (R1 D14); the largest page
// is controlplane.MaxPageSize.
const DefaultViewLimit = 100

// The list views a daemon serves. Each is computed from the project state
// next to the data, so a client receives one bounded page rather than the
// whole collection (R1 section 6.2).
const (
	ViewTasks     = "tasks"
	ViewInbox     = "inbox"
	ViewAttention = "attention"
)

// ViewRequest selects one page of a view. Actor is the principal the
// inbox and attention views are for.
type ViewRequest struct {
	View   string
	Actor  string
	Cursor string
	Limit  int
	// Inbox filters.
	Unread bool
	From   string
	// Task list filters. Status matches any of the listed values.
	Status []string
	Owner  string
}

// ViewPage is one page of a view. Order lists the page's IDs newest first;
// NextCursor is empty on the last page. Attention is never cursor-paged:
// each of its sections is capped at the limit, and Attention.Truncated
// counts what each section left out.
type ViewPage struct {
	Tasks      map[string]Task    `json:"tasks,omitempty"`
	Messages   map[string]Message `json:"messages,omitempty"`
	Attention  *Attention         `json:"attention,omitempty"`
	Order      []string           `json:"order"`
	NextCursor string             `json:"next_cursor,omitempty"`
	// Addressed reports, for the inbox, whether anything at all is
	// addressed to the actor, so "nothing yet" differs from "no match".
	Addressed bool `json:"addressed,omitempty"`
}

// Kinds lists the state collections the view reads.
func (r ViewRequest) Kinds() ([]string, error) {
	switch r.View {
	case ViewTasks:
		return []string{"tasks"}, nil
	case ViewInbox:
		return []string{"messages"}, nil
	case ViewAttention:
		return []string{"agents", "tasks", "approvals", "messages"}, nil
	}
	return nil, fmt.Errorf("unknown view %q", r.View)
}

// BoundedLimit applies the default and rejects limits over the page cap.
func (r ViewRequest) BoundedLimit() (int, error) {
	switch {
	case r.Limit < 0 || r.Limit > controlplane.MaxPageSize:
		return 0, fmt.Errorf("limit must be between 1 and %d", controlplane.MaxPageSize)
	case r.Limit == 0:
		return DefaultViewLimit, nil
	}
	return r.Limit, nil
}

// Compute returns the requested page of st.
func (r ViewRequest) Compute(st State, now time.Time) (ViewPage, error) {
	limit, err := r.BoundedLimit()
	if err != nil {
		return ViewPage{}, err
	}
	switch r.View {
	case ViewTasks:
		tasks := map[string]Task{}
		for id, task := range st.Tasks {
			// A lapsed claim is available again; list it as such.
			if task.HasLapsedLease(now) {
				task.Status, task.Owner = "OPEN", ""
			}
			if len(r.Status) > 0 && !containsFold(r.Status, task.Status) {
				continue
			}
			if r.Owner != "" && task.Owner != r.Owner {
				continue
			}
			tasks[id] = task
		}
		order, next, err := pageKeyset(tasks, func(t Task) uint64 { return t.UpdatedSequence }, r.Cursor, limit)
		if err != nil {
			return ViewPage{}, err
		}
		return ViewPage{Tasks: pick(tasks, order), Order: order, NextCursor: next}, nil
	case ViewInbox:
		messages, _, addressed := Inbox(st, r.Actor, InboxOptions{Unread: r.Unread, From: r.From})
		order, next, err := pageKeyset(messages, func(m Message) uint64 { return m.CreatedSequence }, r.Cursor, limit)
		if err != nil {
			return ViewPage{}, err
		}
		return ViewPage{Messages: pick(messages, order), Order: order, NextCursor: next, Addressed: addressed}, nil
	case ViewAttention:
		if r.Cursor != "" {
			return ViewPage{}, errors.New("attention is not paged; each section is capped at --limit")
		}
		attention := AttentionFor(st, r.Actor, now)
		attention.Truncated = map[string]int{}
		taskSequence := func(t Task) uint64 { return t.UpdatedSequence }
		capSection(attention.Truncated, "assigned_tasks", attention.AssignedTasks, taskSequence, limit)
		capSection(attention.Truncated, "offered_tasks", attention.OfferedTasks, taskSequence, limit)
		capSection(attention.Truncated, "review_tasks", attention.ReviewTasks, taskSequence, limit)
		capSection(attention.Truncated, "expired_leases", attention.ExpiredLeases, taskSequence, limit)
		capSection(attention.Truncated, "blocked_tasks", attention.BlockedTasks, taskSequence, limit)
		capSection(attention.Truncated, "pending_approvals", attention.PendingApprovals, func(a Approval) uint64 { return a.UpdatedSequence }, limit)
		capSection(attention.Truncated, "open_actions", attention.OpenActions, func(a OpenAction) uint64 { return uint64(a.CreatedAt.UnixNano()) }, limit)
		if len(attention.Truncated) == 0 {
			attention.Truncated = nil
		}
		return ViewPage{Attention: &attention, Order: []string{}}, nil
	}
	return ViewPage{}, fmt.Errorf("unknown view %q", r.View)
}

// pageKeyset orders values newest first by sequence (ID ascending breaks
// ties) and returns the IDs after cursor, up to limit. The cursor names the
// last item's position rather than an offset, so items added while a caller
// pages never shift or repeat a page. An item updated while paging moves to
// the front, where the next fresh listing shows it.
func pageKeyset[T any](values map[string]T, sequence func(T) uint64, cursor string, limit int) ([]string, string, error) {
	afterSequence, afterID, hasCursor, err := decodeViewCursor(cursor)
	if err != nil {
		return nil, "", err
	}
	ordered := SortedIDsBySequence(values, sequence)
	start := 0
	if hasCursor {
		start = sort.Search(len(ordered), func(i int) bool {
			s := sequence(values[ordered[i]])
			return s < afterSequence || (s == afterSequence && ordered[i] > afterID)
		})
	}
	end := min(start+limit, len(ordered))
	page := append([]string{}, ordered[start:end]...)
	next := ""
	if end < len(ordered) && len(page) > 0 {
		last := page[len(page)-1]
		next = encodeViewCursor(sequence(values[last]), last)
	}
	return page, next, nil
}

func capSection[T any](truncated map[string]int, name string, values map[string]T, sequence func(T) uint64, limit int) {
	if len(values) <= limit {
		return
	}
	truncated[name] = len(values) - limit
	for _, id := range SortedIDsBySequence(values, sequence)[limit:] {
		delete(values, id)
	}
}

func pick[T any](values map[string]T, ids []string) map[string]T {
	out := make(map[string]T, len(ids))
	for _, id := range ids {
		out[id] = values[id]
	}
	return out
}

func containsFold(values []string, want string) bool {
	for _, value := range values {
		if strings.EqualFold(value, want) {
			return true
		}
	}
	return false
}

func encodeViewCursor(sequence uint64, id string) string {
	return base64.RawURLEncoding.EncodeToString([]byte(strconv.FormatUint(sequence, 10) + ":" + id))
}

func decodeViewCursor(cursor string) (uint64, string, bool, error) {
	if cursor == "" {
		return 0, "", false, nil
	}
	raw, err := base64.RawURLEncoding.DecodeString(cursor)
	if err != nil {
		return 0, "", false, errors.New("invalid cursor")
	}
	sequenceText, id, found := strings.Cut(string(raw), ":")
	sequence, parseErr := strconv.ParseUint(sequenceText, 10, 64)
	if !found || parseErr != nil || id == "" {
		return 0, "", false, errors.New("invalid cursor")
	}
	return sequence, id, true, nil
}
