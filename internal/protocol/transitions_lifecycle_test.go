package protocol

import (
	"strings"
	"testing"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/model"
)

// This file closes the direct-unit-test gap docs/backlog.md names under "Test
// / CI infrastructure": ValidateTransition's task, message, approval,
// decision, document, runtime, and invocation-policy branches previously had
// only indirect coverage through internal/service/internal/app/internal/mcp/
// internal/tui integration tests. It complements transitions_test.go (which
// already covers the elevated-key/orchestrator-grant paths) rather than
// duplicating it.

// -- pure helpers ------------------------------------------------------

func TestOverlapMatchesExactAndPrefixedResources(t *testing.T) {
	cases := []struct {
		name     string
		a, b     []string
		expected bool
	}{
		{"exact match", []string{"repo/main"}, []string{"repo/main"}, true},
		{"wildcard on either side", []string{"*"}, []string{"repo/main"}, true},
		{"a prefixes b", []string{"repo"}, []string{"repo/sub"}, true},
		{"b prefixes a", []string{"repo/sub"}, []string{"repo"}, true},
		{"disjoint", []string{"repo/one"}, []string{"repo/two"}, false},
		{"empty sets", nil, []string{"repo"}, false},
	}
	for _, tc := range cases {
		if got := overlap(tc.a, tc.b); got != tc.expected {
			t.Errorf("%s: overlap(%v, %v) = %v, want %v", tc.name, tc.a, tc.b, got, tc.expected)
		}
	}
}

func TestScopeAllowsRequiresEveryResourceCovered(t *testing.T) {
	if !scopeAllows([]string{"*"}, []string{"repo/a", "repo/b"}) {
		t.Fatal("expected a wildcard scope to allow any resource set")
	}
	if !scopeAllows([]string{"repo"}, []string{"repo/a"}) {
		t.Fatal("expected a parent scope to allow a nested resource")
	}
	if scopeAllows([]string{"repo/a"}, []string{"repo/a", "repo/b"}) {
		t.Fatal("expected a partial scope match to reject when any resource is uncovered")
	}
	if !scopeAllows([]string{"repo/a", "repo/b"}, nil) {
		t.Fatal("expected no required resources to always be allowed")
	}
}

func TestHasApproval(t *testing.T) {
	now := time.Now().UTC()
	st := model.State{Approvals: map[string]model.Approval{
		"a1": {Action: "do-thing", Status: "APPROVED", Tier: "ORCHESTRATOR"},
		"a2": {Action: "do-other", Status: "PENDING", Tier: "HUMAN"},
	}}
	if !hasApproval(st, "do-thing", now) {
		t.Fatal("expected an APPROVED approval to satisfy hasApproval")
	}
	if hasApproval(st, "do-other", now) {
		t.Fatal("expected a PENDING approval not to satisfy hasApproval")
	}
	if hasApproval(st, "missing", now) {
		t.Fatal("expected a missing action not to satisfy hasApproval")
	}
	past := now.Add(-time.Second)
	st.Approvals["expired"] = model.Approval{Action: "expired", Status: "APPROVED", ExpiresAt: &past}
	if hasApproval(st, "expired", now) {
		t.Fatal("expected an expired approval not to satisfy hasApproval")
	}
}

// TestHasOrchestratorGrantApprovalIsIDScoped guards RFC 0023's fix: a
// HUMAN-tier, APPROVED approval only satisfies hasOrchestratorGrantApproval
// when it lives at the exact conventional ID
// (OrchestratorGrantApprovalID(principalID)) -- a different, even
// genuinely-APPROVED approval that merely happens to share the same action
// string must never substitute for it. Reproduces the exact live scenario
// found in a real project's approval history: two independently-approved
// records ("grant-orchestrator-THOR", "grant-capabilities-THOR") sharing
// action "agent.activate:THOR".
func TestHasOrchestratorGrantApprovalIsIDScoped(t *testing.T) {
	st := model.State{Approvals: map[string]model.Approval{
		"grant-capabilities-THOR": {
			Action: "agent.activate:THOR", Status: "APPROVED", Tier: "HUMAN",
		},
	}}
	if hasOrchestratorGrantApproval(st, "THOR", time.Now()) {
		t.Fatal("expected an APPROVED approval under the wrong ID not to satisfy hasOrchestratorGrantApproval, even though its action string matches")
	}

	st.Approvals["grant-orchestrator-THOR"] = model.Approval{
		Action: "agent.activate:THOR", Status: "APPROVED", Tier: "HUMAN",
	}
	if !hasOrchestratorGrantApproval(st, "THOR", time.Now()) {
		t.Fatal("expected an APPROVED approval at the conventional ID to satisfy hasOrchestratorGrantApproval")
	}

	st.Approvals["grant-orchestrator-THOR"] = model.Approval{
		Action: "agent.activate:THOR", Status: "APPROVED", Tier: "ORCHESTRATOR",
	}
	if hasOrchestratorGrantApproval(st, "THOR", time.Now()) {
		t.Fatal("expected an ORCHESTRATOR-tier approval not to satisfy hasOrchestratorGrantApproval")
	}

	st.Approvals["grant-orchestrator-THOR"] = model.Approval{
		Action: "agent.activate:THOR", Status: "PENDING", Tier: "HUMAN",
	}
	if hasOrchestratorGrantApproval(st, "THOR", time.Now()) {
		t.Fatal("expected a PENDING approval not to satisfy hasOrchestratorGrantApproval")
	}

	st.Approvals["grant-orchestrator-THOR"] = model.Approval{
		Action: "agent.activate:someone-else", Status: "APPROVED", Tier: "HUMAN",
	}
	if hasOrchestratorGrantApproval(st, "THOR", time.Now()) {
		t.Fatal("expected an approval at the right ID but wrong action not to satisfy hasOrchestratorGrantApproval")
	}
}

func TestOrchestratorGrantApprovalHelpersAreCopyPasteable(t *testing.T) {
	if got, want := OrchestratorGrantApprovalAction("target"), "agent.activate:target"; got != want {
		t.Fatalf("OrchestratorGrantApprovalAction = %q, want %q", got, want)
	}
	if got, want := OrchestratorGrantApprovalID("target"), "grant-orchestrator-target"; got != want {
		t.Fatalf("OrchestratorGrantApprovalID = %q, want %q", got, want)
	}
}

// -- agent.register / agent.rename --------------------------------------

func TestAgentRegisterRejectsDuplicateAndInvalidPayload(t *testing.T) {
	st := model.State{Agents: map[string]model.Agent{"existing": {ID: "existing"}}}
	if _, err := ValidateTransition(st, "new", "agent.register", "existing",
		model.AgentRegistered{PublicKey: "pk", PrincipalType: model.PrincipalHuman}, time.Now()); err == nil {
		t.Fatal("expected registering an existing ID to be rejected")
	}
	if _, err := ValidateTransition(st, "new", "agent.register", "fresh",
		model.AgentRegistered{PublicKey: "", PrincipalType: model.PrincipalHuman}, time.Now()); err == nil {
		t.Fatal("expected registration without a public key to be rejected")
	}
	if _, err := ValidateTransition(st, "new", "agent.register", "fresh",
		"not-a-payload", time.Now()); err == nil {
		t.Fatal("expected a malformed registration payload to be rejected, not panic")
	}
	if _, err := ValidateTransition(st, "new", "agent.register", "fresh",
		model.AgentRegistered{PublicKey: "pk", PrincipalType: model.PrincipalHuman}, time.Now()); err != nil {
		t.Fatalf("expected a fresh, valid registration to succeed: %v", err)
	}
}

func TestAgentRenameRequiresExistingActiveTargetAndNonEmptyName(t *testing.T) {
	st := model.State{Agents: map[string]model.Agent{
		"owner":   humanAgent("owner"),
		"revoked": {ID: "revoked", Status: "REVOKED"},
	}}
	if _, err := ValidateTransition(st, "owner", "agent.rename", "missing",
		model.AgentRenamed{DisplayName: "New"}, time.Now()); err == nil {
		t.Fatal("expected renaming a nonexistent principal to be rejected")
	}
	if _, err := ValidateTransition(st, "owner", "agent.rename", "revoked",
		model.AgentRenamed{DisplayName: "New"}, time.Now()); err == nil {
		t.Fatal("expected renaming a revoked principal to be rejected")
	}
	if _, err := ValidateTransition(st, "owner", "agent.rename", "owner",
		model.AgentRenamed{DisplayName: "  "}, time.Now()); err == nil {
		t.Fatal("expected an empty (whitespace-only) display name to be rejected")
	}
	if _, err := ValidateTransition(st, "owner", "agent.rename", "owner",
		model.AgentRenamed{DisplayName: "Renamed Owner"}, time.Now()); err != nil {
		t.Fatalf("expected a valid rename to succeed: %v", err)
	}
}

// -- task lifecycle -------------------------------------------------------

func taskState(extra ...func(*model.State)) model.State {
	st := model.State{
		Agents: map[string]model.Agent{
			"owner":          humanAgent("owner"),
			"claude-builder": {ID: "claude-builder", Status: "ACTIVE", Role: model.Role("MEMBER"), PrincipalType: model.PrincipalAgent, Scopes: []string{"*"}},
			"other":          {ID: "other", Status: "ACTIVE", Role: model.Role("MEMBER"), PrincipalType: model.PrincipalAgent, Scopes: []string{"*"}},
		},
		Tasks: map[string]model.Task{},
	}
	for _, f := range extra {
		f(&st)
	}
	return st
}

func TestTaskCreateValidatesRequiredFieldsAndDuplicateID(t *testing.T) {
	st := taskState()
	if _, err := ValidateTransition(st, "owner", "task.create", "t1",
		model.TaskCreated{Title: "", Repository: "r", Branch: "b", Resources: []string{"r/a"}}, time.Now()); err == nil {
		t.Fatal("expected a task without a title to be rejected")
	}
	if _, err := ValidateTransition(st, "owner", "task.create", "t1",
		model.TaskCreated{Title: "T", Repository: "r", Branch: "b", Resources: nil}, time.Now()); err == nil {
		t.Fatal("expected a task without resources to be rejected")
	}
	if _, err := ValidateTransition(st, "owner", "task.create", "t1",
		model.TaskCreated{Title: "T", Repository: "r", Branch: "b", Resources: []string{"r/a"}}, time.Now()); err != nil {
		t.Fatalf("expected a valid task create to succeed: %v", err)
	}
	st.Tasks["t1"] = model.Task{ID: "t1", Status: "OPEN", Resources: []string{"r/a"}}
	if _, err := ValidateTransition(st, "owner", "task.create", "t1",
		model.TaskCreated{Title: "T", Repository: "r", Branch: "b", Resources: []string{"r/a"}}, time.Now()); err == nil {
		t.Fatal("expected creating a task with an already-existing ID to be rejected")
	}
}

func TestTaskClaimRejectsScopeOverrunAndOwnedTasks(t *testing.T) {
	st := taskState(func(s *model.State) {
		s.Tasks["t1"] = model.Task{ID: "t1", Status: "OPEN", Resources: []string{"repo/a"}}
		s.Tasks["owned"] = model.Task{ID: "owned", Status: "CLAIMED", Owner: "claude-builder", Resources: []string{"repo/b"}}
	})
	if _, err := ValidateTransition(st, "owner", "task.claim", "owned", model.TaskClaimed{}, time.Now()); err == nil {
		t.Fatal("expected claiming an already-owned task to be rejected")
	}
	scoped := taskState(func(s *model.State) {
		s.Agents["claude-builder"] = model.Agent{ID: "claude-builder", Status: "ACTIVE", Role: model.Role("MEMBER"), PrincipalType: model.PrincipalAgent, Scopes: []string{"repo/only-this"}}
		s.Tasks["t1"] = model.Task{ID: "t1", Status: "OPEN", Resources: []string{"repo/other"}}
	})
	if _, err := ValidateTransition(scoped, "claude-builder", "task.claim", "t1", model.TaskClaimed{}, time.Now()); err == nil {
		t.Fatal("expected a claim exceeding the principal's scopes to be rejected")
	}
	if _, err := ValidateTransition(st, "claude-builder", "task.claim", "t1", model.TaskClaimed{}, time.Now()); err != nil {
		t.Fatalf("expected a valid claim to succeed: %v", err)
	}
}

func TestTaskClaimRejectsOverlappingWriteLeaseWithoutSharedWriteApproval(t *testing.T) {
	now := time.Now()
	st := taskState(func(s *model.State) {
		s.Tasks["t1"] = model.Task{ID: "t1", Status: "OPEN", Resources: []string{"repo/shared"}}
		s.Tasks["t2"] = model.Task{
			ID: "t2", Status: "CLAIMED", Owner: "other", Resources: []string{"repo/shared"},
			LeaseUntil: now.Add(time.Hour),
		}
	})
	if _, err := ValidateTransition(st, "claude-builder", "task.claim", "t1", model.TaskClaimed{}, now); err == nil {
		t.Fatal("expected an overlapping write lease to be rejected without a shared-write approval")
	}
	st.Approvals = map[string]model.Approval{
		"shared": {Action: "shared-write:t1:t2", Status: "APPROVED"},
	}
	if _, err := ValidateTransition(st, "claude-builder", "task.claim", "t1", model.TaskClaimed{}, now); err != nil {
		t.Fatalf("expected a shared-write approval to permit the overlapping claim: %v", err)
	}
	past := now.Add(-time.Second)
	st.Approvals["shared"] = model.Approval{Action: "shared-write:t1:t2", Status: "APPROVED", ExpiresAt: &past}
	_, err := ValidateTransition(st, "claude-builder", "task.claim", "t1", model.TaskClaimed{}, now)
	if err == nil {
		t.Fatal("expected an expired shared-write approval to reject a new overlapping claim")
	}
	// RFC 0037 item 5: an expired approval must not be reported as a bare
	// overlap, or the operator debugs the overlap instead of renewing it.
	if !strings.Contains(err.Error(), "expired") {
		t.Fatalf("expired shared-write approval must say so, got: %v", err)
	}
	delete(st.Approvals, "shared")
	_, err = ValidateTransition(st, "claude-builder", "task.claim", "t1", model.TaskClaimed{}, now)
	if err == nil {
		t.Fatal("expected an overlapping claim with no approval at all to be rejected")
	}
	if strings.Contains(err.Error(), "expired") {
		t.Fatalf("no approval at all must not be reported as expired, got: %v", err)
	}
	future := now.Add(time.Hour)
	st.Approvals["shared"] = model.Approval{Action: "shared-write:t1:t2", Status: "APPROVED", ExpiresAt: &future}
	if _, err := ValidateTransition(st, "claude-builder", "task.claim", "t1", model.TaskClaimed{}, now); err != nil {
		t.Fatalf("expected an unexpired shared-write approval to permit a new claim: %v", err)
	}
}

func TestTaskClaimRejectsConflictingWorktreeLease(t *testing.T) {
	now := time.Now()
	st := taskState(func(s *model.State) {
		s.Tasks["t1"] = model.Task{ID: "t1", Status: "OPEN", Resources: []string{"repo/a"}, Worktree: "wt"}
		s.Tasks["t2"] = model.Task{
			ID: "t2", Status: "CLAIMED", Owner: "other", Resources: []string{"repo/b"},
			Worktree: "wt", LeaseUntil: now.Add(time.Hour),
		}
	})
	if _, err := ValidateTransition(st, "claude-builder", "task.claim", "t1", model.TaskClaimed{}, now); err == nil {
		t.Fatal("expected a worktree already leased by a different owner to be rejected")
	}
}

func TestTaskRenewRequiresOwnerAndProgress(t *testing.T) {
	st := taskState(func(s *model.State) {
		s.Tasks["t1"] = model.Task{ID: "t1", Status: "CLAIMED", Owner: "claude-builder", Resources: []string{"repo/a"}}
	})
	if _, err := ValidateTransition(st, "other", "task.renew", "t1",
		model.TaskRenewed{Progress: "still working"}, time.Now()); err == nil {
		t.Fatal("expected a non-owner renewal to be rejected")
	}
	if _, err := ValidateTransition(st, "claude-builder", "task.renew", "t1",
		model.TaskRenewed{Progress: ""}, time.Now()); err == nil {
		t.Fatal("expected a renewal without a progress summary to be rejected")
	}
	if _, err := ValidateTransition(st, "claude-builder", "task.renew", "t1",
		model.TaskRenewed{Progress: "still working"}, time.Now()); err != nil {
		t.Fatalf("expected a valid renewal to succeed: %v", err)
	}
}

func TestTaskHandoffAndAcceptRequireCorrectParty(t *testing.T) {
	st := taskState(func(s *model.State) {
		s.Tasks["t1"] = model.Task{ID: "t1", Status: "IN_PROGRESS", Owner: "claude-builder", Resources: []string{"repo/a"}, HandoffTo: "other"}
	})
	if _, err := ValidateTransition(st, "other", "task.handoff", "t1",
		model.TaskHandoff{To: "other", Summary: "handing off"}, time.Now()); err == nil {
		t.Fatal("expected handoff initiated by a non-owner to be rejected")
	}
	if _, err := ValidateTransition(st, "claude-builder", "task.handoff", "t1",
		model.TaskHandoff{To: "other", Summary: "handing off"}, time.Now()); err != nil {
		t.Fatalf("expected the task owner to hand off successfully: %v", err)
	}
	if _, err := ValidateTransition(st, "claude-builder", "task.handoff.accept", "t1",
		model.TaskStatus{}, time.Now()); err == nil {
		t.Fatal("expected acceptance by anyone other than the handoff target to be rejected")
	}
	if _, err := ValidateTransition(st, "other", "task.handoff.accept", "t1",
		model.TaskStatus{}, time.Now()); err != nil {
		t.Fatalf("expected the handoff target to accept successfully: %v", err)
	}
}

func TestTaskStatusTransitionsEnforceAllowedSourceStatus(t *testing.T) {
	st := taskState(func(s *model.State) {
		s.Tasks["t1"] = model.Task{ID: "t1", Status: "OPEN", Owner: "", Resources: []string{"repo/a"}}
	})
	if _, err := ValidateTransition(st, "claude-builder", "task.start", "t1", model.TaskStatus{}, time.Now()); err == nil {
		t.Fatal("expected task.start on an OPEN (unclaimed) task to be rejected")
	}
	st.Tasks["t1"] = model.Task{ID: "t1", Status: "CLAIMED", Owner: "claude-builder", Resources: []string{"repo/a"}}
	if _, err := ValidateTransition(st, "claude-builder", "task.start", "t1", model.TaskStatus{}, time.Now()); err != nil {
		t.Fatalf("expected task.start on a CLAIMED task owned by the actor to succeed: %v", err)
	}
	st.Tasks["t1"] = model.Task{ID: "t1", Status: "IN_PROGRESS", Owner: "claude-builder", Resources: []string{"repo/a"}}
	if _, err := ValidateTransition(st, "other", "task.block", "t1", model.TaskStatus{}, time.Now()); err == nil {
		t.Fatal("expected blocking someone else's task by a non-owner, non-orchestrator actor to be rejected")
	}
	if _, err := ValidateTransition(st, "owner", "task.block", "t1", model.TaskStatus{}, time.Now()); err != nil {
		t.Fatalf("expected an owner-role actor to block another principal's task: %v", err)
	}
}

func TestTaskCompleteRequiresReviewForNonRoutineOrRequireReviewSettings(t *testing.T) {
	now := time.Now()
	st := taskState(func(s *model.State) {
		s.Tasks["t1"] = model.Task{ID: "t1", Status: "IN_PROGRESS", Owner: "claude-builder", Resources: []string{"repo/a"}, Risk: "HIGH"}
	})
	if _, err := ValidateTransition(st, "claude-builder", "task.complete", "t1", model.TaskStatus{}, now); err == nil {
		t.Fatal("expected completing a non-ROUTINE task straight from IN_PROGRESS to be rejected")
	}
	st.Tasks["t1"] = model.Task{ID: "t1", Status: "REVIEW", Owner: "claude-builder", Resources: []string{"repo/a"}, Risk: "HIGH"}
	if _, err := ValidateTransition(st, "claude-builder", "task.complete", "t1", model.TaskStatus{}, now); err == nil {
		t.Fatal("expected the task owner (not an eligible reviewer) to be rejected completing their own reviewed task")
	}
	if _, err := ValidateTransition(st, "owner", "task.complete", "t1", model.TaskStatus{}, now); err != nil {
		t.Fatalf("expected an owner-role reviewer to complete the task: %v", err)
	}
	routine := taskState(func(s *model.State) {
		s.Tasks["t1"] = model.Task{ID: "t1", Status: "IN_PROGRESS", Owner: "claude-builder", Resources: []string{"repo/a"}, Risk: "ROUTINE"}
	})
	if _, err := ValidateTransition(routine, "claude-builder", "task.complete", "t1", model.TaskStatus{}, now); err != nil {
		t.Fatalf("expected a ROUTINE task to skip the review gate by default: %v", err)
	}
}

func TestTaskCancelAllowedFromAnyOpenStatus(t *testing.T) {
	for _, status := range []string{"OPEN", "OFFERED", "CLAIMED", "IN_PROGRESS", "BLOCKED", "REVIEW"} {
		st := taskState(func(s *model.State) {
			s.Tasks["t1"] = model.Task{ID: "t1", Status: status, Owner: "claude-builder", Resources: []string{"repo/a"}}
		})
		if _, err := ValidateTransition(st, "claude-builder", "task.cancel", "t1", model.TaskStatus{}, time.Now()); err != nil {
			t.Fatalf("expected task.cancel to succeed from status %s: %v", status, err)
		}
	}
	st := taskState(func(s *model.State) {
		s.Tasks["t1"] = model.Task{ID: "t1", Status: "COMPLETED", Owner: "claude-builder", Resources: []string{"repo/a"}}
	})
	if _, err := ValidateTransition(st, "claude-builder", "task.cancel", "t1", model.TaskStatus{}, time.Now()); err == nil {
		t.Fatal("expected task.cancel on an already-COMPLETED task to be rejected")
	}
}

func TestTaskTakeoverRequiresApproval(t *testing.T) {
	now := time.Now().UTC()
	st := taskState(func(s *model.State) {
		s.Tasks["t1"] = model.Task{ID: "t1", Status: "CLAIMED", Owner: "claude-builder", Resources: []string{"repo/a"}}
	})
	if _, err := ValidateTransition(st, "other", "task.takeover", "t1", model.TaskStatus{}, now); err == nil {
		t.Fatal("expected a takeover without an approved takeover record to be rejected")
	}
	st.Approvals = map[string]model.Approval{"a1": {Action: "task.takeover:t1", Status: "APPROVED"}}
	if _, err := ValidateTransition(st, "other", "task.takeover", "t1", model.TaskStatus{}, now); err != nil {
		t.Fatalf("expected an approved takeover to succeed: %v", err)
	}
	// RFC 0024: once consumed (by internal/projection after a successful
	// takeover), the same record must not authorize another one.
	st.Approvals["a1"] = model.Approval{Action: "task.takeover:t1", Status: "CONSUMED"}
	if _, err := ValidateTransition(st, "other", "task.takeover", "t1", model.TaskStatus{}, now); err == nil {
		t.Fatal("expected a consumed takeover approval not to authorize another takeover")
	}
	past := now.Add(-time.Second)
	future := now.Add(time.Hour)
	st.Approvals = map[string]model.Approval{
		"a-expired": {Action: "task.takeover:t1", Status: "APPROVED", ExpiresAt: &past},
		"b-valid":   {Action: "task.takeover:t1", Status: "APPROVED", ExpiresAt: &future},
	}
	accepted, err := ValidateTransition(st, "other", "task.takeover", "t1", model.TaskStatus{ApprovalID: "a-expired"}, now)
	if err != nil {
		t.Fatalf("expected valid later approval to authorize takeover: %v", err)
	}
	if got := accepted.(model.TaskStatus).ApprovalID; got != "b-valid" {
		t.Fatalf("normalized approval_id = %q, want b-valid", got)
	}
	delete(st.Approvals, "b-valid")
	if _, err := ValidateTransition(st, "other", "task.takeover", "t1", model.TaskStatus{}, now); err == nil {
		t.Fatal("expected an expired-only takeover approval to be rejected")
	}
}

// The 2026-12 Little Systems report: an approval with the bare action
// "task.takeover" and the task named only in its subject JSON was approved
// but could never be consumed. Such requests are now refused up front, and a
// takeover without a matching approval names the exact action to request.
func TestTakeoverApprovalMustNameTaskInAction(t *testing.T) {
	now := time.Now().UTC()
	future := now.Add(72 * time.Hour)
	st := taskState(func(s *model.State) {
		s.Tasks["t1"] = model.Task{ID: "t1", Status: "IN_PROGRESS", Owner: "claude-builder", Resources: []string{"repo/a"}}
	})
	for _, action := range []string{"task.takeover", " task.takeover ", "task.takeover:"} {
		_, err := ValidateTransition(st, "other", "approval.request", "takeover-bare", model.ApprovalRequested{
			Tier: "HUMAN", Action: action, Reason: "recover", ExpiresAt: &future,
			Subject: `{"operation":"task.takeover","task":"t1","to":"other"}`,
		}, now)
		if err == nil || !strings.Contains(err.Error(), "--action task.takeover:<task-id>") {
			t.Fatalf("action %q: expected a refusal naming task.takeover:<task-id>, got %v", action, err)
		}
	}
	if _, err := ValidateTransition(st, "other", "approval.request", "takeover-t1", model.ApprovalRequested{
		Tier: "HUMAN", Action: TakeoverApprovalAction("t1"), Reason: "recover", ExpiresAt: &future,
	}, now); err != nil {
		t.Fatalf("expected a task-scoped takeover approval request to be accepted: %v", err)
	}

	// An approved approval for a different action does not count, and the
	// error says which action would.
	st.Approvals = map[string]model.Approval{"legacy": {Action: "task.takeover", Status: "APPROVED", ExpiresAt: &future}}
	_, err := ValidateTransition(st, "other", "task.takeover", "t1", model.TaskStatus{}, now)
	if err == nil {
		t.Fatal("expected a bare task.takeover approval not to authorize a takeover")
	}
	for _, want := range []string{"approved takeover is required", `"task.takeover:t1"`, "outbuild approval request --action task.takeover:t1"} {
		if !strings.Contains(err.Error(), want) {
			t.Fatalf("takeover error missing %q: %v", want, err)
		}
	}
	past := now.Add(-time.Second)
	st.Approvals = map[string]model.Approval{"old": {Action: "task.takeover:t1", Status: "APPROVED", ExpiresAt: &past}}
	_, err = ValidateTransition(st, "other", "task.takeover", "t1", model.TaskStatus{}, now)
	for _, want := range []string{"takeover approval has expired", "--id <new-id>", "--action task.takeover:t1"} {
		if err == nil || !strings.Contains(err.Error(), want) {
			t.Fatalf("expired takeover error missing %q: %v", want, err)
		}
	}
}

func TestTaskStatusCannotClaimUnrelatedApprovalID(t *testing.T) {
	now := time.Now().UTC()
	st := taskState(func(s *model.State) {
		s.Tasks["t1"] = model.Task{ID: "t1", Status: "CLAIMED", Owner: "claude-builder", Resources: []string{"repo/a"}}
	})
	if _, err := ValidateTransition(st, "claude-builder", "task.start", "t1", model.TaskStatus{ApprovalID: "self-asserted"}, now); err == nil {
		t.Fatal("expected a non-takeover task event with a claimed approval_id to be rejected")
	}
}

func TestApprovalRequestRejectsAlreadyExpiredWindow(t *testing.T) {
	now := time.Now().UTC()
	past := now.Add(-time.Second)
	st := taskState()
	if _, err := ValidateTransition(st, "owner", "approval.request", "expired-request", model.ApprovalRequested{
		Tier: "ORCHESTRATOR", Action: "task.takeover:t1", Reason: "recovery", ExpiresAt: &past,
	}, now); err == nil {
		t.Fatal("expected a new approval with an expired window to be rejected")
	}
	if _, err := ValidateTransition(st, "owner", "approval.request", "no-expiry-request", model.ApprovalRequested{
		Tier: "ORCHESTRATOR", Action: "task.takeover:t1", Reason: "recovery",
	}, now); err != nil {
		t.Fatalf("expected the current optional-expiry contract to remain valid: %v", err)
	}
}

// -- message lifecycle -----------------------------------------------------

func messageState() model.State {
	return model.State{
		Agents: map[string]model.Agent{
			"owner":            humanAgent("owner"),
			"agent-orch":       agentOrchestrator("agent-orch"),
			"claude-recipient": {ID: "claude-recipient", Status: "ACTIVE", Role: model.Role("MEMBER"), PrincipalType: model.PrincipalAgent},
		},
		Messages: map[string]model.Message{},
	}
}

func TestMessagePostValidatesKindRecipientsAndBodyLength(t *testing.T) {
	st := messageState()
	if _, err := ValidateTransition(st, "owner", "message.post", "m1",
		model.MessagePosted{Kind: "NOT_A_KIND", To: []string{"claude-recipient"}, Subject: "s"}, time.Now()); err == nil {
		t.Fatal("expected an invalid message kind to be rejected")
	}
	if _, err := ValidateTransition(st, "owner", "message.post", "m1",
		model.MessagePosted{Kind: "FYI", To: []string{"unknown"}, Subject: "s"}, time.Now()); err == nil {
		t.Fatal("expected posting to an unregistered recipient to be rejected")
	}
	longBody := make([]byte, 1201)
	if _, err := ValidateTransition(st, "owner", "message.post", "m1",
		model.MessagePosted{Kind: "FYI", To: []string{"claude-recipient"}, Subject: "s", Body: string(longBody)}, time.Now()); err == nil {
		t.Fatal("expected a message body over 1200 characters to be rejected")
	}
	if _, err := ValidateTransition(st, "owner", "message.post", "m1",
		model.MessagePosted{Kind: "FYI", To: []string{"claude-recipient"}, Subject: "s"}, time.Now()); err != nil {
		t.Fatalf("expected a valid FYI message to succeed: %v", err)
	}
}

func TestMessagePostContractKindRequiresElevationOrApproval(t *testing.T) {
	st := messageState()
	if _, err := ValidateTransition(st, "claude-recipient", "message.post", "m1",
		model.MessagePosted{Kind: "CONTRACT", To: []string{"owner"}, Subject: "s"}, time.Now()); err == nil {
		t.Fatal("expected a CONTRACT message from a non-elevated, non-approved actor to be rejected")
	}
	if _, err := ValidateTransition(st, "owner", "message.post", "m1",
		model.MessagePosted{Kind: "CONTRACT", To: []string{"claude-recipient"}, Subject: "s"}, time.Now()); err != nil {
		t.Fatalf("expected an owner to post a CONTRACT message directly: %v", err)
	}
	contract := model.MessagePosted{Kind: "CONTRACT", To: []string{"owner"}, Subject: "s"}
	expires := time.Now().Add(time.Hour)
	st.Approvals = map[string]model.Approval{"a1": {Action: "contract:m2", Status: "APPROVED", SubjectDigest: ApprovalSubjectDigest("claude-recipient", "message.post", "m2", contract), ExpiresAt: &expires}}
	if _, err := ValidateTransition(st, "claude-recipient", "message.post", "m2",
		contract, time.Now()); err != nil {
		t.Fatalf("expected an approved contract publication to succeed: %v", err)
	}
}

func TestMessageResponseTransitionsEnforceRecipientStatus(t *testing.T) {
	st := messageState()
	st.Messages["m1"] = model.Message{
		ID: "m1", Kind: "ACTION", From: "owner", To: []string{"claude-recipient"},
		Recipients: []model.RecipientState{{Principal: "claude-recipient", Status: "PENDING"}},
	}
	if _, err := ValidateTransition(st, "owner", "message.ack", "m1", model.MessageResponse{}, time.Now()); err == nil {
		t.Fatal("expected message.ack by a non-recipient to be rejected")
	}
	normalized, err := ValidateTransition(st, "claude-recipient", "message.ack", "m1", model.MessageResponse{}, time.Now())
	if err != nil {
		t.Fatalf("expected a pending recipient to ack an ACTION message: %v", err)
	}
	if normalized.(model.MessageResponse).Response != "ACCEPTED" {
		t.Fatalf("expected ack of an ACTION message to normalize to ACCEPTED, got %+v", normalized)
	}
	st.Messages["m1"].Recipients[0].Status = "ACCEPTED"
	if _, err := ValidateTransition(st, "claude-recipient", "message.complete", "m1", model.MessageResponse{}, time.Now()); err != nil {
		t.Fatalf("expected completing an ACCEPTED ACTION message to succeed: %v", err)
	}

	st.Messages["blocker"] = model.Message{
		ID: "blocker", Kind: "BLOCKER", From: "owner", To: []string{"claude-recipient"},
		Recipients: []model.RecipientState{{Principal: "claude-recipient", Status: "PENDING"}},
	}
	if _, err := ValidateTransition(st, "claude-recipient", "message.ack", "blocker", model.MessageResponse{}, time.Now()); err != nil {
		t.Fatalf("expected acknowledging a pending BLOCKER to succeed: %v", err)
	}

	st.Messages["reject-me"] = model.Message{
		ID: "reject-me", Kind: "FYI", From: "owner", To: []string{"claude-recipient"},
		Recipients: []model.RecipientState{{Principal: "claude-recipient", Status: "PENDING"}},
	}
	if _, err := ValidateTransition(st, "claude-recipient", "message.reject", "reject-me", model.MessageResponse{}, time.Now()); err != nil {
		t.Fatalf("expected rejecting a pending message to succeed: %v", err)
	}
}

// -- approval / decision / document -----------------------------------------

func TestApprovalRequestValidatesTierAndDuplicateID(t *testing.T) {
	st := model.State{
		Agents:    map[string]model.Agent{"owner": humanAgent("owner")},
		Approvals: map[string]model.Approval{"existing": {}},
	}
	if _, err := ValidateTransition(st, "owner", "approval.request", "a1",
		model.ApprovalRequested{Tier: "NOT_A_TIER", Action: "do-thing"}, time.Now()); err == nil {
		t.Fatal("expected an invalid approval tier to be rejected")
	}
	if _, err := ValidateTransition(st, "owner", "approval.request", "a1",
		model.ApprovalRequested{Tier: "HUMAN", Action: ""}, time.Now()); err == nil {
		t.Fatal("expected an approval request without an action to be rejected")
	}
	if _, err := ValidateTransition(st, "owner", "approval.request", "existing",
		model.ApprovalRequested{Tier: "HUMAN", Action: "do-thing"}, time.Now()); err == nil {
		t.Fatal("expected requesting an approval with an already-existing ID to be rejected")
	}
	if _, err := ValidateTransition(st, "owner", "approval.request", "a1",
		model.ApprovalRequested{Tier: "HUMAN", Action: "do-thing"}, time.Now()); err != nil {
		t.Fatalf("expected a valid approval request to succeed: %v", err)
	}
}

func TestBoundApprovalRequestRequiresReviewableMatchingSubject(t *testing.T) {
	st := model.State{Agents: map[string]model.Agent{"owner": humanAgent("owner")}, Approvals: map[string]model.Approval{}}
	payload := model.MessagePosted{Kind: "CONTRACT", To: []string{"owner"}, Subject: "terms"}
	subject := ApprovalSubjectJSON("owner", "message.post", "contract-1", payload)
	expires := time.Now().Add(time.Hour)
	request := model.ApprovalRequested{Tier: "HUMAN", Action: "contract:contract-1", Subject: subject, SubjectDigest: ApprovalSubjectDigestFromJSON(subject), ExpiresAt: &expires}
	if _, err := ValidateTransition(st, "owner", "approval.request", "a1", request, time.Now()); err != nil {
		t.Fatalf("expected a complete bound approval request to succeed: %v", err)
	}
	request.Subject = subject + " "
	if _, err := ValidateTransition(st, "owner", "approval.request", "a2", request, time.Now()); err == nil {
		t.Fatal("expected a subject whose digest does not match to be rejected")
	}
	request.Subject = ""
	if _, err := ValidateTransition(st, "owner", "approval.request", "a3", request, time.Now()); err == nil {
		t.Fatal("expected a bound approval without reviewable subject JSON to be rejected")
	}
}

func TestApprovalRequestCanReplaceOnlyConsumedOrchestratorGrant(t *testing.T) {
	action := OrchestratorGrantApprovalAction("claude-candidate")
	id := OrchestratorGrantApprovalID("claude-candidate")
	request := model.ApprovalRequested{Tier: "HUMAN", Action: action, Reason: "fresh decision"}
	st := model.State{
		Agents: map[string]model.Agent{"owner": humanAgent("owner")},
		Approvals: map[string]model.Approval{
			id: {ID: id, Tier: "HUMAN", Action: action, Status: "CONSUMED"},
		},
	}

	if _, err := ValidateTransition(st, "owner", "approval.request", id, request, time.Now()); err != nil {
		t.Fatalf("expected a consumed orchestrator-grant approval to accept a fresh request: %v", err)
	}

	wrongID := "some-other-id"
	st.Approvals[wrongID] = model.Approval{ID: wrongID, Tier: "HUMAN", Action: action, Status: "CONSUMED"}
	if _, err := ValidateTransition(st, "owner", "approval.request", wrongID, request, time.Now()); err == nil {
		t.Fatal("expected a consumed approval at a non-conventional ID to remain immutable")
	}

	st.Approvals[id] = model.Approval{ID: id, Tier: "HUMAN", Action: action, Status: "REJECTED"}
	if _, err := ValidateTransition(st, "owner", "approval.request", id, request, time.Now()); err == nil {
		t.Fatal("expected a rejected orchestrator-grant approval to remain immutable")
	}
}

func TestApprovalApproveAndRejectRequirePending(t *testing.T) {
	st := model.State{
		Agents: map[string]model.Agent{"owner": humanAgent("owner")},
		Approvals: map[string]model.Approval{
			"pending":  {Status: "PENDING"},
			"resolved": {Status: "APPROVED"},
		},
	}
	if _, err := ValidateTransition(st, "owner", "approval.approve", "resolved", model.ApprovalResponse{}, time.Now()); err == nil {
		t.Fatal("expected approving an already-resolved approval to be rejected")
	}
	if _, err := ValidateTransition(st, "owner", "approval.approve", "missing", model.ApprovalResponse{}, time.Now()); err == nil {
		t.Fatal("expected approving a nonexistent approval to be rejected")
	}
	if _, err := ValidateTransition(st, "owner", "approval.approve", "pending", model.ApprovalResponse{}, time.Now()); err != nil {
		t.Fatalf("expected approving a pending approval to succeed: %v", err)
	}
	st.Approvals["pending2"] = model.Approval{Status: "PENDING"}
	if _, err := ValidateTransition(st, "owner", "approval.reject", "pending2", model.ApprovalResponse{}, time.Now()); err != nil {
		t.Fatalf("expected rejecting a pending approval to succeed: %v", err)
	}
}

func TestDocumentLifecycleCreateUpdateSupersede(t *testing.T) {
	st := model.State{
		Agents:    map[string]model.Agent{"owner": humanAgent("owner")},
		Documents: map[string]model.Document{},
	}
	if _, err := ValidateTransition(st, "owner", "document.create", "doc1",
		model.DocumentPayload{Title: "", Body: "b"}, time.Now()); err == nil {
		t.Fatal("expected creating a document without a title to be rejected")
	}
	if _, err := ValidateTransition(st, "owner", "document.create", "doc1",
		model.DocumentPayload{Title: "T", Body: "b"}, time.Now()); err != nil {
		t.Fatalf("expected a valid document create to succeed: %v", err)
	}
	st.Documents["doc1"] = model.Document{ID: "doc1"}
	if _, err := ValidateTransition(st, "owner", "document.create", "doc1",
		model.DocumentPayload{Title: "T", Body: "b"}, time.Now()); err == nil {
		t.Fatal("expected creating a document with an already-existing ID to be rejected")
	}
	if _, err := ValidateTransition(st, "owner", "document.update", "missing",
		model.DocumentPayload{Title: "T", Body: "b"}, time.Now()); err == nil {
		t.Fatal("expected updating a nonexistent document to be rejected")
	}
	if _, err := ValidateTransition(st, "owner", "document.update", "doc1",
		model.DocumentPayload{Title: "T2", Body: "b2"}, time.Now()); err != nil {
		t.Fatalf("expected a valid document update to succeed: %v", err)
	}
	if _, err := ValidateTransition(st, "owner", "document.supersede", "doc1",
		model.DocumentPayload{ReplacementID: "doc1"}, time.Now()); err == nil {
		t.Fatal("expected a document to be rejected superseding itself")
	}
	if _, err := ValidateTransition(st, "owner", "document.supersede", "doc1",
		model.DocumentPayload{ReplacementID: "missing"}, time.Now()); err == nil {
		t.Fatal("expected superseding with a nonexistent replacement to be rejected")
	}
	st.Documents["doc2"] = model.Document{ID: "doc2"}
	if _, err := ValidateTransition(st, "owner", "document.supersede", "doc1",
		model.DocumentPayload{ReplacementID: "doc2"}, time.Now()); err != nil {
		t.Fatalf("expected a valid supersede to succeed: %v", err)
	}
}

// -- runtime lifecycle -------------------------------------------------

// -- invocation.policy.update -------------------------------------------

// -- invocation.request policy-gated branches ----------------------------

// A named reviewer must not open a path around the elevated-task rule:
// only an owner or orchestrator may be named for, and complete, an
// elevated task. ROUTINE tasks can be reviewed by any active member.
func TestNamedReviewerCannotBypassElevatedReview(t *testing.T) {
	now := time.Now()
	st := taskState(func(s *model.State) {
		s.Agents["codex-lead"] = model.Agent{ID: "codex-lead", Status: "ACTIVE", Role: model.RoleOrchestrator, PrincipalType: model.PrincipalAgent, Scopes: []string{"*"}}
		s.Tasks["high"] = model.Task{ID: "high", Status: "IN_PROGRESS", Owner: "claude-builder", Resources: []string{"repo/a"}, Risk: "HIGH"}
		s.Tasks["routine"] = model.Task{ID: "routine", Status: "IN_PROGRESS", Owner: "claude-builder", Resources: []string{"repo/b"}, Risk: "ROUTINE"}
	})
	if _, err := ValidateTransition(st, "claude-builder", "task.review", "high", model.TaskStatus{Reviewer: "other"}, now); err == nil {
		t.Fatal("a member must not be named to review an elevated task")
	}
	if _, err := ValidateTransition(st, "claude-builder", "task.review", "high", model.TaskStatus{Reviewer: "codex-lead"}, now); err != nil {
		t.Fatalf("an orchestrator can review an elevated task: %v", err)
	}
	if _, err := ValidateTransition(st, "claude-builder", "task.review", "routine", model.TaskStatus{Reviewer: "other"}, now); err != nil {
		t.Fatalf("a member can review a routine task: %v", err)
	}
	// A review recorded before this rule named a member: completing it
	// still needs an eligible reviewer.
	st.Tasks["high"] = model.Task{ID: "high", Status: "REVIEW", Owner: "claude-builder", Reviewer: "other", Resources: []string{"repo/a"}, Risk: "HIGH"}
	if _, err := ValidateTransition(st, "other", "task.complete", "high", model.TaskStatus{}, now); err == nil {
		t.Fatal("a member named as reviewer must not complete an elevated task")
	}
	if _, err := ValidateTransition(st, "owner", "task.complete", "high", model.TaskStatus{}, now); err != nil {
		t.Fatalf("the project owner can still complete it: %v", err)
	}
	st.Tasks["routine"] = model.Task{ID: "routine", Status: "REVIEW", Owner: "claude-builder", Reviewer: "other", Resources: []string{"repo/b"}, Risk: "ROUTINE"}
	if _, err := ValidateTransition(st, "other", "task.complete", "routine", model.TaskStatus{}, now); err != nil {
		t.Fatalf("the named member completes a routine review: %v", err)
	}
}

// A task waiting on its reviewer keeps its holder: it does not lapse,
// leave the reviewer's queue, or become claimable.
func TestTaskInReviewDoesNotLapse(t *testing.T) {
	now := time.Now().UTC()
	long := now.Add(-48 * time.Hour)
	st := taskState(func(s *model.State) {
		s.Tasks["t1"] = model.Task{ID: "t1", Status: "REVIEW", Owner: "claude-builder", Reviewer: "other", Resources: []string{"repo/a"},
			Risk: "ROUTINE", LeaseUntil: long, StaleUntil: long}
	})
	if st.Tasks["t1"].HasLapsedLease(now) {
		t.Fatal("a task in REVIEW lapsed")
	}
	if _, err := ValidateTransition(st, "owner", "task.claim", "t1", model.TaskClaimed{}, now); err == nil {
		t.Fatal("a task in REVIEW was claimable after its lease time")
	}
	if attention := model.AttentionFor(st, "other", now); len(attention.ReviewTasks) != 1 || len(attention.ExpiredLeases) != 0 {
		t.Fatalf("the reviewer's attention lost the review: %+v", attention)
	}
	st.Tasks["t1"] = model.Task{ID: "t1", Status: "IN_PROGRESS", Owner: "claude-builder", Resources: []string{"repo/a"}, LeaseUntil: long, StaleUntil: long}
	if !st.Tasks["t1"].HasLapsedLease(now) {
		t.Fatal("an IN_PROGRESS task past its grace period must still lapse")
	}
}
