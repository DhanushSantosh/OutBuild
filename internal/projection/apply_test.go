package projection

import (
	"encoding/json"
	"testing"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/model"
)

func TestApprovalProjectionPreservesSubjectAndExpiry(t *testing.T) {
	state := model.State{Approvals: map[string]model.Approval{}}
	expires := time.Now().UTC().Add(time.Hour)
	data, err := json.Marshal(model.ApprovalRequested{Tier: "HUMAN", Action: "invocation-sensitive:inv-1", Subject: "reviewed operation", SubjectDigest: "abc123", ExpiresAt: &expires})
	if err != nil {
		t.Fatal(err)
	}
	if err = ApplyEvent(&state, model.Event{ID: "event-approval", Time: time.Now().UTC(), Actor: "claude-requester", Type: "approval.request", EntityID: "approval-1", Data: data}); err != nil {
		t.Fatal(err)
	}
	approval := state.Approvals["approval-1"]
	if approval.Subject != "reviewed operation" || approval.SubjectDigest != "abc123" || approval.ExpiresAt == nil || !approval.ExpiresAt.Equal(expires) {
		t.Fatalf("approval subject/expiry not preserved: %+v", approval)
	}
}

// TestTaskTakeoverConsumesOneApproval is the regression test for RFC 0024:
// a task ID is long-lived across ownership changes, so a task.takeover event
// must consume exactly one matching APPROVED record rather than leaving it
// valid to authorize every future takeover of the same task. When more than
// one independently-approved record exists for the same action, consumption
// is deterministic (lowest approval ID first) and leaves the others intact.
func TestTaskTakeoverConsumesOneApproval(t *testing.T) {
	state := model.State{
		Tasks: map[string]model.Task{
			"task-1": {ID: "task-1", Status: "CLAIMED", Owner: "first"},
		},
		Approvals: map[string]model.Approval{
			"approval-b": {ID: "approval-b", Action: "task.takeover:task-1", Status: "APPROVED"},
			"approval-a": {ID: "approval-a", Action: "task.takeover:task-1", Status: "APPROVED"},
			"unrelated":  {ID: "unrelated", Action: "task.takeover:task-2", Status: "APPROVED"},
		},
	}
	data, err := json.Marshal(model.TaskStatus{})
	if err != nil {
		t.Fatal(err)
	}
	if err := ApplyEvent(&state, model.Event{
		ID: "event-takeover", Time: time.Now().UTC(), Actor: "second",
		Type: "task.takeover", EntityID: "task-1", Data: data,
	}); err != nil {
		t.Fatal(err)
	}
	if got := state.Approvals["approval-a"].Status; got != "CONSUMED" {
		t.Fatalf("first approved takeover record status = %q, want CONSUMED", got)
	}
	if got := state.Approvals["approval-b"].Status; got != "APPROVED" {
		t.Fatalf("second independently approved takeover record status = %q, want still APPROVED", got)
	}
	if got := state.Approvals["unrelated"].Status; got != "APPROVED" {
		t.Fatalf("unrelated task's approval status = %q, want untouched APPROVED", got)
	}
}

func TestTaskTakeoverConsumesNamedApprovalNotExpiredLegacyFirst(t *testing.T) {
	now := time.Now().UTC()
	past := now.Add(-time.Hour)
	future := now.Add(time.Hour)
	state := model.State{
		Tasks: map[string]model.Task{"task-1": {ID: "task-1", Status: "CLAIMED", Owner: "first"}},
		Approvals: map[string]model.Approval{
			"approval-a": {ID: "approval-a", Action: "task.takeover:task-1", Status: "APPROVED", ExpiresAt: &past},
			"approval-b": {ID: "approval-b", Action: "task.takeover:task-1", Status: "APPROVED", ExpiresAt: &future},
		},
	}
	data, err := json.Marshal(model.TaskStatus{ApprovalID: "approval-b"})
	if err != nil {
		t.Fatal(err)
	}
	if err := ApplyEvent(&state, model.Event{
		ID: "event-takeover", Time: now, Actor: "second",
		Type: "task.takeover", EntityID: "task-1", Data: data,
	}); err != nil {
		t.Fatal(err)
	}
	if got := state.Approvals["approval-a"].Status; got != "APPROVED" {
		t.Fatalf("expired lower-ID approval status = %q, want unchanged APPROVED", got)
	}
	if got := state.Approvals["approval-b"].Status; got != "CONSUMED" {
		t.Fatalf("named valid approval status = %q, want CONSUMED", got)
	}
}

func TestTaskTakeoverRejectsInvalidNamedApprovalWithoutChangingState(t *testing.T) {
	now := time.Now().UTC()
	past := now.Add(-time.Second)
	state := model.State{
		Tasks: map[string]model.Task{"task-1": {ID: "task-1", Status: "CLAIMED", Owner: "first"}},
		Approvals: map[string]model.Approval{
			"approval-a": {ID: "approval-a", Action: "task.takeover:task-1", Status: "APPROVED", ExpiresAt: &past},
		},
	}
	data, err := json.Marshal(model.TaskStatus{ApprovalID: "approval-a"})
	if err != nil {
		t.Fatal(err)
	}
	if err := ApplyEvent(&state, model.Event{
		ID: "bad-event", Time: now, Actor: "second",
		Type: "task.takeover", EntityID: "task-1", Data: data,
	}); err == nil {
		t.Fatal("expected an event naming an expired approval to be rejected")
	}
	if state.Tasks["task-1"].Owner != "first" || state.Approvals["approval-a"].Status != "APPROVED" {
		t.Fatal("invalid takeover event partially changed projected state")
	}
}

// TestAgentRoleSwitchedOnlyChangesRole is the regression test for RFC
// 0018's core self-service invariant: unlike AgentActivated, applying
// AgentRoleSwitched must never touch Capabilities or Scopes -- a principal
// relabeling its own role cannot use this as a side door to grant itself
// new standing.
func TestAgentRoleSwitchedOnlyChangesRole(t *testing.T) {
	state := model.State{Agents: map[string]model.Agent{
		"claude-builder": {
			ID: "claude-builder", Status: "ACTIVE", Role: model.Role("MEMBER"),
			Capabilities: []string{"go", "test"}, Scopes: []string{"src"},
		},
	}}
	switchData, err := json.Marshal(model.AgentRoleSwitched{Role: model.Role("Tester")})
	if err != nil {
		t.Fatal(err)
	}
	if err = ApplyEvent(&state, model.Event{
		ID: "event-switch", Time: time.Now().UTC(), Actor: "claude-builder",
		Type: "agent.switch-role", EntityID: "claude-builder", Data: switchData,
	}); err != nil {
		t.Fatal(err)
	}
	got := state.Agents["claude-builder"]
	if got.Role != "Tester" {
		t.Fatalf("expected role to become Tester, got %q", got.Role)
	}
	if len(got.Capabilities) != 2 || got.Capabilities[0] != "go" || got.Capabilities[1] != "test" {
		t.Fatalf("expected capabilities to be untouched, got %v", got.Capabilities)
	}
	if len(got.Scopes) != 1 || got.Scopes[0] != "src" {
		t.Fatalf("expected scopes to be untouched, got %v", got.Scopes)
	}
}

// TestUnknownEventTypeProjectsToNothing covers RFC 0028's safety claim:
// a historical event whose type this build no longer recognizes (the
// removed session.start / session.end, or a type from a newer writer)
// replays without error and leaves derived state untouched.
func TestUnknownEventTypeProjectsToNothing(t *testing.T) {
	state := model.State{Agents: map[string]model.Agent{}}
	before, _ := json.Marshal(state)
	for _, typ := range []string{"session.start", "session.end", "some.future.event"} {
		if err := ApplyEvent(&state, model.Event{
			ID: "evt", Time: time.Now().UTC(), Actor: "owner", Type: typ,
			EntityID: "x", Data: json.RawMessage(`{"agent_id":"a","pid":1}`),
		}); err != nil {
			t.Fatalf("%s should replay without error, got %v", typ, err)
		}
	}
	after, _ := json.Marshal(state)
	if string(before) != string(after) {
		t.Fatalf("unknown events changed state:\n before %s\n after  %s", before, after)
	}
}

// Restructure R4 removed invocations, runtimes, and env values. Their events
// stay in existing logs and must replay as no-ops rather than fail.
func TestRemovedFeatureEventsProjectToNothing(t *testing.T) {
	state := model.EmptyState()
	before, _ := json.Marshal(state)
	events := map[string]string{
		"invocation.request":       `{"target":"claude-builder","instruction":"Review"}`,
		"invocation.claim":         `{"runtime_id":"rt-1"}`,
		"invocation.complete":      `{"summary":"done"}`,
		"invocation.policy.update": `{"mode":"TRUSTED"}`,
		"runtime.register":         `{"agent_id":"claude-builder","connector":"MCP","max_concurrent":1}`,
		"runtime.heartbeat":        `{"health":"HEALTHY"}`,
		"env.set":                  `{"key":"API","value":"x"}`,
		"env.delete":               `{"key":"API"}`,
	}
	for typ, data := range events {
		if model.KnownEventType(typ) {
			t.Fatalf("%s should no longer be a known event type", typ)
		}
		if err := ApplyEvent(&state, model.Event{
			ID: "evt-" + typ, Time: time.Now().UTC(), Actor: "owner", Type: typ,
			EntityID: "x", Data: json.RawMessage(data),
		}); err != nil {
			t.Fatalf("%s should replay without error, got %v", typ, err)
		}
	}
	after, _ := json.Marshal(state)
	if string(before) != string(after) {
		t.Fatalf("removed-feature events changed state:\n before %s\n after  %s", before, after)
	}
}

// Retired event types (decision.*, message.resolve) can no longer be
// written, but historical events must still project.
func TestRetiredDecisionEventStillProjects(t *testing.T) {
	state := model.EmptyState()
	data, err := json.Marshal(model.DecisionPayload{Title: "Use SQLite", Statement: "Personal mode uses SQLite."})
	if err != nil {
		t.Fatal(err)
	}
	if model.Writable("decision.create") || !model.KnownEventType("decision.create") {
		t.Fatal("decision.create must be known (readable) but not writable")
	}
	if err = ApplyEvent(&state, model.Event{
		ID: "evt-decision", Time: time.Now().UTC(), Actor: "owner", Type: "decision.create",
		EntityID: "use-sqlite", Data: data,
	}); err != nil {
		t.Fatal(err)
	}
	doc, ok := state.Documents["use-sqlite"]
	if !ok || doc.Title != "Use SQLite" || len(doc.Tags) != 1 || doc.Tags[0] != "decision" {
		t.Fatalf("retired decision did not project to a decision-tagged document: %+v", doc)
	}
}
