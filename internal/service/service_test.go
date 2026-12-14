package service_test

import (
	"bytes"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/identity"
	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/DhanushSantosh/OutBuild/internal/protocol"
	"github.com/DhanushSantosh/OutBuild/internal/service"
	"github.com/DhanushSantosh/OutBuild/internal/testsupport"
)

func setup(t *testing.T) *service.Service {
	t.Helper()
	s, _ := testsupport.StartPersonalProject(t)
	return s
}

func must(t *testing.T, s *service.Service, a, k, id string, p any) {
	t.Helper()
	if _, e := s.Execute(a, k, id, p); e != nil {
		t.Fatalf("%s: %v", k, e)
	}
}
func activate(t *testing.T, s *service.Service, id string, pt model.PrincipalType) {
	t.Helper()
	if _, e := s.Register(id, id, pt); e != nil {
		t.Fatal(e)
	}
	must(t, s, "owner", "agent.activate", id, model.AgentActivated{Role: model.Role("MEMBER"), Scopes: []string{"src"}})
}

// grantOrchestrator drives the two-step apply-then-approve flow the
// ORCHESTRATOR role now requires: approver "applies" a HUMAN-tier approval
// for this exact grant, then separately approves it, before finally
// activating id as ORCHESTRATOR. approver must already be elevated
// (owner/orchestrator) and a HUMAN principal for the approve step to work.
func grantOrchestrator(t *testing.T, s *service.Service, approver, id string, scopes []string) {
	t.Helper()
	approvalID := protocol.OrchestratorGrantApprovalID(id)
	must(t, s, approver, "approval.request", approvalID, model.ApprovalRequested{
		Tier: "HUMAN", Action: protocol.OrchestratorGrantApprovalAction(id), Reason: "test fixture",
	})
	must(t, s, approver, "approval.approve", approvalID, model.ApprovalResponse{})
	must(t, s, approver, "agent.activate", id, model.AgentActivated{Role: model.RoleOrchestrator, Scopes: scopes})
}
func TestIdentityTaskOfferLeaseAndHandoff(t *testing.T) {
	s := setup(t)
	activate(t, s, "claude-alpha", model.PrincipalAgent)
	activate(t, s, "claude-beta", model.PrincipalAgent)
	must(t, s, "owner", "task.create", "task-1", model.TaskCreated{Title: "Build", Repository: "local", Branch: "feature", Resources: []string{"src/api"}})
	must(t, s, "owner", "task.offer", "task-1", model.TaskOffered{To: "claude-alpha", ExpiresAt: time.Now().Add(time.Hour)})
	must(t, s, "claude-alpha", "task.claim", "task-1", model.TaskClaimed{})
	must(t, s, "claude-alpha", "task.start", "task-1", model.TaskStatus{})
	must(t, s, "claude-alpha", "task.handoff", "task-1", model.TaskHandoff{To: "claude-beta", Summary: "ready"})
	st, _ := s.State()
	if st.Tasks["task-1"].Owner != "claude-alpha" {
		t.Fatal("handoff changed ownership before acceptance")
	}
	must(t, s, "claude-beta", "task.handoff.accept", "task-1", model.TaskStatus{})
	st, _ = s.State()
	if st.Tasks["task-1"].Owner != "claude-beta" {
		t.Fatal("handoff not accepted")
	}
}
func TestOverlappingProtectedLease(t *testing.T) {
	s := setup(t)
	activate(t, s, "claude-alpha", model.PrincipalAgent)
	activate(t, s, "claude-beta", model.PrincipalAgent)
	must(t, s, "owner", "task.create", "one", model.TaskCreated{Title: "One", Repository: "local", Branch: "a", Resources: []string{"src"}})
	must(t, s, "owner", "task.create", "two", model.TaskCreated{Title: "Two", Repository: "local", Branch: "b", Resources: []string{"src/file.go"}})
	must(t, s, "claude-alpha", "task.claim", "one", model.TaskClaimed{})
	if _, e := s.Execute("claude-beta", "task.claim", "two", model.TaskClaimed{}); e == nil {
		t.Fatal("overlap was allowed")
	}
}
func TestTypedMessageObligations(t *testing.T) {
	s := setup(t)
	activate(t, s, "claude-alpha", model.PrincipalAgent)
	must(t, s, "owner", "message.post", "m1", model.MessagePosted{Kind: "ACTION", To: []string{"claude-alpha"}, Subject: "Run checks"})
	must(t, s, "claude-alpha", "message.ack", "m1", model.MessageResponse{})
	st, _ := s.State()
	if st.Messages["m1"].Recipients[0].Status != "ACCEPTED" {
		t.Fatal("action was not accepted")
	}
	must(t, s, "claude-alpha", "message.complete", "m1", model.MessageResponse{})
	st, _ = s.State()
	if st.Messages["m1"].Status != "SATISFIED" {
		t.Fatal("action not satisfied")
	}
}
func TestHumanApprovalPolicy(t *testing.T) {
	s := setup(t)
	activate(t, s, "claude-bot", model.PrincipalAgent)
	must(t, s, "owner", "approval.request", "a1", model.ApprovalRequested{Tier: "HUMAN", Action: "delete external data", Reason: "cleanup"})
	if _, e := s.Execute("claude-bot", "approval.approve", "a1", model.ApprovalResponse{}); e == nil {
		t.Fatal("agent approved human tier")
	}
	must(t, s, "owner", "approval.approve", "a1", model.ApprovalResponse{})
}

func TestTaskTakeoverEventConsumesSelectedApproval(t *testing.T) {
	s := setup(t)
	activate(t, s, "claude-alpha", model.PrincipalAgent)
	activate(t, s, "claude-beta", model.PrincipalAgent)
	must(t, s, "owner", "task.create", "takeover-target", model.TaskCreated{
		Title: "Take over work", Repository: "local", Branch: "dev", Resources: []string{"src/takeover"},
	})
	must(t, s, "claude-alpha", "task.claim", "takeover-target", model.TaskClaimed{})
	expires := time.Now().Add(time.Hour)
	must(t, s, "owner", "approval.request", "takeover-approval", model.ApprovalRequested{
		Tier: "ORCHESTRATOR", Action: "task.takeover:takeover-target", Reason: "recover work", ExpiresAt: &expires,
	})
	must(t, s, "owner", "approval.approve", "takeover-approval", model.ApprovalResponse{})
	event, err := s.Execute("claude-beta", "task.takeover", "takeover-target", model.TaskStatus{ApprovalID: "caller-choice-ignored"})
	if err != nil {
		t.Fatal(err)
	}
	var accepted model.TaskStatus
	if err := json.Unmarshal(event.Data, &accepted); err != nil {
		t.Fatal(err)
	}
	if accepted.ApprovalID != "takeover-approval" {
		t.Fatalf("event approval_id = %q, want takeover-approval", accepted.ApprovalID)
	}
	st, err := s.State()
	if err != nil {
		t.Fatal(err)
	}
	if st.Tasks["takeover-target"].Owner != "claude-beta" || st.Approvals["takeover-approval"].Status != "CONSUMED" {
		t.Fatalf("takeover did not change owner and consume the named approval: task=%+v approval=%+v", st.Tasks["takeover-target"], st.Approvals["takeover-approval"])
	}
	if _, err := s.Execute("claude-alpha", "task.takeover", "takeover-target", model.TaskStatus{}); err == nil {
		t.Fatal("consumed approval authorized a second takeover")
	}
	if err := s.Verify(0, 0); err != nil {
		t.Fatal(err)
	}
}
func TestConcurrentWritersAndIntegrity(t *testing.T) {
	s := setup(t)
	var wg sync.WaitGroup
	errs := make(chan error, 6)
	for i := 0; i < 6; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			_, e := s.Execute("owner", "document.create", string(rune('a'+i)), model.DocumentPayload{Title: "Decision", Body: "Synthetic", Tags: []string{"decision"}})
			errs <- e
		}(i)
	}
	wg.Wait()
	close(errs)
	for e := range errs {
		if e != nil {
			t.Fatal(e)
		}
	}
	if e := s.Verify(0, 0); e != nil {
		t.Fatal(e)
	}
}

func TestConcurrentClaimsRevalidateInsideTransaction(t *testing.T) {
	s := setup(t)
	activate(t, s, "claude-alpha", model.PrincipalAgent)
	activate(t, s, "claude-beta", model.PrincipalAgent)
	must(t, s, "owner", "task.create", "exclusive", model.TaskCreated{
		Title: "Exclusive work", Repository: "local", Branch: "feature",
		Resources: []string{"src/exclusive"},
	})

	start := make(chan struct{})
	results := make(chan error, 2)
	var writers sync.WaitGroup
	for _, actor := range []string{"claude-alpha", "claude-beta"} {
		writers.Add(1)
		go func(actor string) {
			defer writers.Done()
			<-start
			_, err := s.Execute(actor, "task.claim", "exclusive", model.TaskClaimed{})
			results <- err
		}(actor)
	}
	close(start)
	writers.Wait()
	close(results)

	successes := 0
	failures := 0
	for err := range results {
		if err == nil {
			successes++
		} else {
			failures++
		}
	}
	if successes != 1 || failures != 1 {
		t.Fatalf("concurrent claims: successes=%d failures=%d", successes, failures)
	}
	if err := s.Verify(0, 0); err != nil {
		t.Fatal(err)
	}
	state, err := s.State()
	if err != nil {
		t.Fatal(err)
	}
	if state.Tasks["exclusive"].Owner == "" {
		t.Fatal("successful claim did not establish an owner")
	}
}
func TestArtifactExportsAndRecovery(t *testing.T) {
	s := setup(t)
	p := filepath.Join(t.TempDir(), "evidence.txt")
	_ = os.WriteFile(p, []byte("evidence"), 0600)
	ev, e := s.AddArtifact("owner", p)
	if e != nil {
		t.Fatal(e)
	}
	if len(ev.EntityID) != 64 {
		t.Fatal("artifact is not addressed")
	}
	var jsonl, md bytes.Buffer
	if e = s.ExportJSONL(&jsonl); e != nil {
		t.Fatal(e)
	}
	if e = s.ExportMarkdown(&md); e != nil {
		t.Fatal(e)
	}
	if !strings.Contains(md.String(), "Integrity: **true**") {
		t.Fatal("report missing integrity")
	}
}

func TestAgentRenameUpdatesDisplayNameAndPreservesVerification(t *testing.T) {
	s := setup(t)
	activate(t, s, "claude-alpha", model.PrincipalAgent)
	if _, err := s.Execute("owner", "agent.rename", "claude-alpha", model.AgentRenamed{DisplayName: "Alpha"}); err != nil {
		t.Fatal(err)
	}
	state, err := s.State()
	if err != nil {
		t.Fatal(err)
	}
	if state.Agents["claude-alpha"].DisplayName != "Alpha" {
		t.Fatalf("display name was not updated: %+v", state.Agents["claude-alpha"])
	}
	if err := s.Verify(0, 0); err != nil {
		t.Fatal(err)
	}
}

func TestAgentRenameRequiresOwnerOrOrchestrator(t *testing.T) {
	s := setup(t)
	activate(t, s, "claude-alpha", model.PrincipalAgent)
	activate(t, s, "claude-beta", model.PrincipalAgent)
	if _, err := s.Execute("claude-beta", "agent.rename", "claude-alpha", model.AgentRenamed{DisplayName: "Alpha"}); err == nil {
		t.Fatal("expected a non-privileged actor to be rejected")
	}
}

func TestAgentRenameRejectsUnknownAgentAndEmptyName(t *testing.T) {
	s := setup(t)
	activate(t, s, "claude-alpha", model.PrincipalAgent)
	if _, err := s.Execute("owner", "agent.rename", "unknown", model.AgentRenamed{DisplayName: "Ghost"}); err == nil {
		t.Fatal("expected an error for an unregistered agent")
	}
	if _, err := s.Execute("owner", "agent.rename", "claude-alpha", model.AgentRenamed{DisplayName: ""}); err == nil {
		t.Fatal("expected an error for an empty display name")
	}
}

// TestGrantingOrchestratorRoleRequiresHumanPrincipal guards a hard,
// deliberate escalation limit: an existing ORCHESTRATOR that is itself an
// AGENT principal (not human) must not be able to mint further
// orchestrators on its own, even though it already passes the ordinary
// owner-or-orchestrator elevation check every other agent.activate call
// requires. Every orchestrator promotion needs a human in the loop.
func TestGrantingOrchestratorRoleRequiresHumanPrincipal(t *testing.T) {
	s := setup(t)
	if _, err := s.Register("claude-agent-lead", "Agent Lead", model.PrincipalAgent); err != nil {
		t.Fatal(err)
	}
	grantOrchestrator(t, s, "owner", "claude-agent-lead", []string{"src"})

	if _, err := s.Register("claude-candidate", "Candidate", model.PrincipalAgent); err != nil {
		t.Fatal(err)
	}
	if _, err := s.Execute("claude-agent-lead", "agent.activate", "claude-candidate",
		model.AgentActivated{Role: model.RoleOrchestrator, Scopes: []string{"src"}}); err == nil {
		t.Fatal("expected an agent-principal orchestrator to be rejected granting the orchestrator role")
	}

	// The same agent-lead orchestrator may still grant any non-orchestrator
	// role — only the orchestrator grant itself is human-gated.
	must(t, s, "claude-agent-lead", "agent.activate", "claude-candidate", model.AgentActivated{Role: model.Role("MEMBER"), Scopes: []string{"src"}})

	// A human principal who is also already an orchestrator (elevation is
	// still role-based, same as ever) may grant the orchestrator role.
	if _, err := s.Register("human-lead", "Human Lead", model.PrincipalHuman); err != nil {
		t.Fatal(err)
	}
	grantOrchestrator(t, s, "owner", "human-lead", []string{"src"})
	if _, err := s.Register("claude-second-candidate", "Second Candidate", model.PrincipalAgent); err != nil {
		t.Fatal(err)
	}
	grantOrchestrator(t, s, "human-lead", "claude-second-candidate", []string{"src"})
}

// TestGrantingOrchestratorRoleRequiresPriorHumanApproval closes the gap the
// principal-type check alone leaves open: that check only verifies the
// signing credential's type, which is satisfied trivially by an unregistered
// agent operating over the ambient owner-fallback identity (see
// docs/governance.md) — a fully autonomous session, with no human ever
// deciding anything in the moment, can still be cryptographically "human".
// ORCHESTRATOR grants must additionally require a separately-approved,
// HUMAN-tier approval record for this exact id, forcing a genuine two-step
// apply-then-approve flow instead of one self-contained command.
func TestGrantingOrchestratorRoleRequiresPriorHumanApproval(t *testing.T) {
	s := setup(t)
	if _, err := s.Register("claude-candidate", "Candidate", model.PrincipalAgent); err != nil {
		t.Fatal(err)
	}

	// The owner is a human principal and already elevated, yet the grant
	// still fails with no approval on record at all.
	if _, err := s.Execute("owner", "agent.activate", "claude-candidate",
		model.AgentActivated{Role: model.RoleOrchestrator, Scopes: []string{"src"}}); err == nil {
		t.Fatal("expected the orchestrator grant to be rejected without a prior approval")
	}

	// Applying (requesting) alone is not enough either — the request must be
	// separately approved before the grant proceeds. See RFC 0023: this must
	// live at the exact conventional ID (OrchestratorGrantApprovalID), not
	// an arbitrary caller-chosen one, or nothing will ever find it.
	approvalID := protocol.OrchestratorGrantApprovalID("claude-candidate")
	must(t, s, "owner", "approval.request", approvalID,
		model.ApprovalRequested{Tier: "HUMAN", Action: protocol.OrchestratorGrantApprovalAction("claude-candidate"), Reason: "promotion"})
	if _, err := s.Execute("owner", "agent.activate", "claude-candidate",
		model.AgentActivated{Role: model.RoleOrchestrator, Scopes: []string{"src"}}); err == nil {
		t.Fatal("expected the orchestrator grant to be rejected while the approval is still pending")
	}

	// An approved ORCHESTRATOR-tier (not HUMAN-tier) approval for a
	// different candidate, at that candidate's own conventional ID, must
	// not substitute — only a HUMAN-tier approval closes the gap. Uses a
	// separate principal rather than reusing "claude-candidate"'s own ID: RFC
	// 0023's ID-scoped lookup means a wrong-tier approval has to occupy the
	// exact ID the check looks up to prove the tier gate at all (a
	// differently-ID'd approval would simply never be found, proving
	// nothing about tier specifically) — and approval.request rejects a
	// second request at an ID that already exists, so a distinct principal
	// is the only way to get a second, differently-tiered approval at *its*
	// own conventional ID without disturbing "claude-candidate"'s still-pending one.
	if _, err := s.Register("claude-wrong-tier-candidate", "Wrong Tier Candidate", model.PrincipalAgent); err != nil {
		t.Fatal(err)
	}
	wrongTierApprovalID := protocol.OrchestratorGrantApprovalID("claude-wrong-tier-candidate")
	must(t, s, "owner", "approval.request", wrongTierApprovalID,
		model.ApprovalRequested{Tier: "ORCHESTRATOR", Action: protocol.OrchestratorGrantApprovalAction("claude-wrong-tier-candidate"), Reason: "wrong tier"})
	must(t, s, "owner", "approval.approve", wrongTierApprovalID, model.ApprovalResponse{})
	if _, err := s.Execute("owner", "agent.activate", "claude-wrong-tier-candidate",
		model.AgentActivated{Role: model.RoleOrchestrator, Scopes: []string{"src"}}); err == nil {
		t.Fatal("expected an ORCHESTRATOR-tier approval to be rejected as insufficient for the orchestrator grant")
	}

	// Once a matching HUMAN-tier approval is actually approved, the grant
	// succeeds.
	must(t, s, "owner", "approval.approve", approvalID, model.ApprovalResponse{})
	must(t, s, "owner", "agent.activate", "claude-candidate", model.AgentActivated{Role: model.RoleOrchestrator, Scopes: []string{"src"}})

	state, err := s.State()
	if err != nil {
		t.Fatal(err)
	}
	if state.Agents["claude-candidate"].Role != model.RoleOrchestrator {
		t.Fatalf("expected candidate to be granted the orchestrator role, got %+v", state.Agents["claude-candidate"])
	}
}

// TestOrchestratorGrantApprovalIsConsumedOnUse guards RFC 0023's core fix:
// an approval that has already authorized one orchestrator grant must never
// authorize a second one. Reproduces the exact live scenario a real
// project's approval history surfaced -- a HUMAN-tier approval, once
// APPROVED, silently pre-authorizing every future grant of the same role to
// the same principal, with no fresh human decision required.
func TestOrchestratorGrantApprovalIsConsumedOnUse(t *testing.T) {
	s := setup(t)
	if _, err := s.Register("claude-candidate", "Candidate", model.PrincipalAgent); err != nil {
		t.Fatal(err)
	}
	approvalID := protocol.OrchestratorGrantApprovalID("claude-candidate")
	must(t, s, "owner", "approval.request", approvalID,
		model.ApprovalRequested{Tier: "HUMAN", Action: protocol.OrchestratorGrantApprovalAction("claude-candidate"), Reason: "promotion"})
	must(t, s, "owner", "approval.approve", approvalID, model.ApprovalResponse{})
	must(t, s, "owner", "agent.activate", "claude-candidate", model.AgentActivated{Role: model.RoleOrchestrator, Scopes: []string{"src"}})

	state, err := s.State()
	if err != nil {
		t.Fatal(err)
	}
	if got := state.Approvals[approvalID].Status; got != "CONSUMED" {
		t.Fatalf("expected the approval to be CONSUMED after authorizing the grant, got %q", got)
	}

	// Self-switch away from ORCHESTRATOR (self-service, no elevation needed
	// for a non-orchestrator target -- RFC 0018) and attempt to re-grant:
	// the principal is still ACTIVE the whole time, so a failure here can
	// only be the consumed approval doing its job, not the unrelated
	// "revoked principals can never be reactivated" rule
	// (TestAgentRevokeIsTerminal) that a revoke-based version of this test
	// would have accidentally exercised instead.
	must(t, s, "claude-candidate", "agent.switch-role", "claude-candidate", model.AgentRoleSwitched{Role: model.Role("MEMBER")})
	if _, err := s.Execute("owner", "agent.activate", "claude-candidate",
		model.AgentActivated{Role: model.RoleOrchestrator, Scopes: []string{"src"}}); err == nil {
		t.Fatal("expected re-granting orchestrator after switching away from it to require a fresh approval, not reuse the consumed one")
	}

	// The conventional approval ID is intentionally reusable only after its
	// previous record has been consumed. A fresh request and human approval
	// must make exactly one later re-grant possible.
	must(t, s, "owner", "approval.request", approvalID,
		model.ApprovalRequested{Tier: "HUMAN", Action: protocol.OrchestratorGrantApprovalAction("claude-candidate"), Reason: "promotion again"})
	must(t, s, "owner", "approval.approve", approvalID, model.ApprovalResponse{})
	must(t, s, "owner", "agent.activate", "claude-candidate", model.AgentActivated{Role: model.RoleOrchestrator, Scopes: []string{"src"}})

	state, err = s.State()
	if err != nil {
		t.Fatal(err)
	}
	if got := state.Approvals[approvalID].Status; got != "CONSUMED" {
		t.Fatalf("expected the fresh approval to be CONSUMED after authorizing the re-grant, got %q", got)
	}
}

// TestAgentRevokeIsTerminal guards the core contract: revocation is a
// one-way door. A revoked principal can never act again (the general
// active-principal gate already blocks every transition), can never be
// reactivated, renamed, or suspended, and revoking it twice fails.
func TestAgentRevokeIsTerminal(t *testing.T) {
	s := setup(t)
	activate(t, s, "claude-alpha", model.PrincipalAgent)
	must(t, s, "owner", "agent.revoke", "claude-alpha", model.AgentRevoked{Reason: "left the project"})

	state, err := s.State()
	if err != nil {
		t.Fatal(err)
	}
	if state.Agents["claude-alpha"].Status != "REVOKED" {
		t.Fatalf("agent was not revoked: %+v", state.Agents["claude-alpha"])
	}
	if _, err = s.Execute("owner", "agent.revoke", "claude-alpha", model.AgentRevoked{}); err == nil {
		t.Fatal("expected revoking an already-revoked principal to fail")
	}
	if _, err = s.Execute("claude-alpha", "task.create", "task-1", model.TaskCreated{Title: "x", Repository: "local", Branch: "b", Resources: []string{"src/x"}}); err == nil {
		t.Fatal("expected a revoked principal's own action to fail via the general active() gate")
	}
	if _, err = s.Execute("owner", "agent.activate", "claude-alpha", model.AgentActivated{Role: model.Role("MEMBER"), Scopes: []string{"src"}}); err == nil {
		t.Fatal("expected reactivating a revoked principal to fail")
	}
	if _, err = s.Execute("owner", "agent.rename", "claude-alpha", model.AgentRenamed{DisplayName: "Alpha"}); err == nil {
		t.Fatal("expected renaming a revoked principal to fail")
	}
	if _, err = s.Execute("owner", "agent.suspend", "claude-alpha", model.TaskStatus{}); err == nil {
		t.Fatal("expected suspending a revoked principal to fail")
	}
}

// TestAgentRevokeRejectsNonElevatedActor mirrors the ordinary
// owner-or-orchestrator elevation gate already required for agent.suspend
// and runtime.revoke.
func TestAgentRevokeRejectsNonElevatedActor(t *testing.T) {
	s := setup(t)
	activate(t, s, "claude-alpha", model.PrincipalAgent)
	activate(t, s, "claude-beta", model.PrincipalAgent)
	if _, err := s.Execute("claude-beta", "agent.revoke", "claude-alpha", model.AgentRevoked{}); err == nil {
		t.Fatal("expected a non-elevated actor to be rejected")
	}
}

// TestAgentRevokeSelfBypassesElevation proves a plain, non-elevated agent
// can voluntarily revoke itself without owner/orchestrator elevation —
// mirroring agent.rotate-key's existing self-service bypass.
func TestAgentRevokeSelfBypassesElevation(t *testing.T) {
	s := setup(t)
	activate(t, s, "claude-alpha", model.PrincipalAgent)
	must(t, s, "claude-alpha", "agent.revoke", "claude-alpha", model.AgentRevoked{Reason: "retiring myself"})

	state, err := s.State()
	if err != nil {
		t.Fatal(err)
	}
	if state.Agents["claude-alpha"].Status != "REVOKED" {
		t.Fatalf("self-revocation did not take effect: %+v", state.Agents["claude-alpha"])
	}
}

// TestAgentRevokeNeverPermitsOwnerTarget guards against ever bricking a
// project down to zero owners — no actor, including the owner itself, can
// revoke a Role == RoleOwner principal.
func TestAgentRevokeNeverPermitsOwnerTarget(t *testing.T) {
	s := setup(t)
	if _, err := s.Execute("owner", "agent.revoke", "owner", model.AgentRevoked{}); err == nil {
		t.Fatal("expected revoking the owner to be rejected, even as self-revocation")
	}
}

// TestAgentRevokeOfOrchestratorRequiresHumanActor is the revoke-side
// sibling of TestGrantingOrchestratorRoleRequiresHumanPrincipal: an
// AGENT-principal orchestrator must not be able to revoke any other
// principal, because revocation cannot be undone; only a human actor can.
func TestAgentRevokeOfOrchestratorRequiresHumanActor(t *testing.T) {
	s := setup(t)
	if _, err := s.Register("claude-agent-lead", "Agent Lead", model.PrincipalAgent); err != nil {
		t.Fatal(err)
	}
	grantOrchestrator(t, s, "owner", "claude-agent-lead", []string{"src"})
	if _, err := s.Register("claude-other-orchestrator", "Other Orchestrator", model.PrincipalAgent); err != nil {
		t.Fatal(err)
	}
	grantOrchestrator(t, s, "owner", "claude-other-orchestrator", []string{"src"})

	if _, err := s.Execute("claude-agent-lead", "agent.revoke", "claude-other-orchestrator", model.AgentRevoked{}); err == nil {
		t.Fatal("expected an agent-principal orchestrator to be rejected revoking another orchestrator")
	}
	must(t, s, "owner", "agent.revoke", "claude-other-orchestrator", model.AgentRevoked{Reason: "human-approved removal"})

	// Revoking is permanent, so even a plain agent needs a human; the
	// agent orchestrator can suspend it instead, which can be undone.
	activate(t, s, "claude-bystander", model.PrincipalAgent)
	if _, err := s.Execute("claude-agent-lead", "agent.revoke", "claude-bystander", model.AgentRevoked{}); err == nil {
		t.Fatal("expected an agent-principal orchestrator to be rejected revoking a plain agent")
	}
	must(t, s, "claude-agent-lead", "agent.suspend", "claude-bystander", model.TaskStatus{})
}

// TestAgentRevokeSelfOrchestratorBypassesHumanGate proves self-revocation
// bypasses the human-only gate too, not just ordinary elevation — an
// AGENT-principal orchestrator can voluntarily retire itself.
func TestAgentRevokeSelfOrchestratorBypassesHumanGate(t *testing.T) {
	s := setup(t)
	if _, err := s.Register("claude-agent-lead", "Agent Lead", model.PrincipalAgent); err != nil {
		t.Fatal(err)
	}
	grantOrchestrator(t, s, "owner", "claude-agent-lead", []string{"src"})
	must(t, s, "claude-agent-lead", "agent.revoke", "claude-agent-lead", model.AgentRevoked{Reason: "stepping down"})
}

// TestRegisterRejectsDuplicateIDWithoutTouchingExistingCredential guards a
// real, live-discovered vulnerability: Register used to write a freshly
// generated credential to the store before ever validating whether the
// actor already existed, and the local filesystem append path skipped
// ValidateTransition's "principal already exists" check entirely (only the
// remote/personal/service authority backends enforced it server-side). A
// second `agent.register` for an already-registered ID didn't fail — it
// silently minted a new keypair, overwrote the existing (valid, working)
// credential with it, and appended a new ledger event replacing the
// original public key, with no way to recover the destroyed original
// credential afterward. This bit a live agent mid-session, permanently
// bricking its ability to ever sign anything again under that identity.
func TestRegisterRejectsDuplicateIDWithoutTouchingExistingCredential(t *testing.T) {
	s := setup(t)
	if _, err := s.Register("claude-dup-test", "Dup Test", model.PrincipalAgent); err != nil {
		t.Fatal(err)
	}
	cfg, err := s.Store.Config()
	if err != nil {
		t.Fatal(err)
	}
	before, err := s.State()
	if err != nil {
		t.Fatal(err)
	}
	originalPublicKey := before.Agents["claude-dup-test"].PublicKey
	originalCred, err := identity.ResolveCredential(s.Store.Credentials, cfg.ProjectID, "claude-dup-test")
	if err != nil {
		t.Fatal(err)
	}

	if _, err := s.Register("claude-dup-test", "Dup Test Again", model.PrincipalAgent); err == nil {
		t.Fatal("expected a second registration of an already-registered ID to fail")
	}

	after, err := s.State()
	if err != nil {
		t.Fatal(err)
	}
	if after.Agents["claude-dup-test"].PublicKey != originalPublicKey {
		t.Fatalf("ledger's registered public key changed after a rejected duplicate registration: was %q, now %q",
			originalPublicKey, after.Agents["claude-dup-test"].PublicKey)
	}
	afterCred, err := identity.ResolveCredential(s.Store.Credentials, cfg.ProjectID, "claude-dup-test")
	if err != nil {
		t.Fatal(err)
	}
	if afterCred.PrivateKey != originalCred.PrivateKey || afterCred.PublicKey != originalCred.PublicKey {
		t.Fatal("the original credential was overwritten despite the duplicate registration being rejected")
	}
	// The original credential must still actually work — the real-world
	// failure mode was that it silently stopped being able to sign anything.
	must(t, s, "owner", "agent.activate", "claude-dup-test", model.AgentActivated{Role: model.Role("MEMBER"), Scopes: []string{"src"}})
	if _, err := s.Execute("claude-dup-test", "task.create", "dup-test-task",
		model.TaskCreated{Title: "dup test", Repository: "r", Branch: "main", Resources: []string{"src/dup"}, Risk: "ROUTINE"}); err != nil {
		t.Fatalf("original credential can no longer sign after a rejected duplicate registration: %v", err)
	}
}

// TestRegisterRecordsAgentProfileWithoutSelectingIt: registration saves an
// agent's profile as AGENT and never makes it the primary profile, from any
// process (RFC 0051).
func TestRegisterRecordsAgentProfileWithoutSelectingIt(t *testing.T) {
	s := setup(t)
	t.Setenv("CLAUDE_CODE_SESSION_ID", "agent-session")
	before, err := identity.LoadUserConfig()
	if err != nil {
		t.Fatal(err)
	}
	before.ActiveProfile = ""
	if err := identity.UpdateUserConfig(func(c *identity.UserConfig) error { *c = before; return nil }); err != nil {
		t.Fatal(err)
	}
	if _, err := s.Register("claude-new-agent", "", model.PrincipalAgent); err != nil {
		t.Fatal(err)
	}
	after, err := identity.LoadUserConfig()
	if err != nil {
		t.Fatal(err)
	}
	if after.ActiveProfile != "" {
		t.Fatalf("registration selected a primary profile: %q", after.ActiveProfile)
	}
	cfg, err := s.Store.Config()
	if err != nil {
		t.Fatal(err)
	}
	if got := after.Profiles[cfg.ProjectID+":claude-new-agent"].PrincipalType; got != identity.PrincipalTypeAgent {
		t.Fatalf("agent profile recorded as %q, want AGENT", got)
	}
}

func TestActorKeyRotationPreservesVerification(t *testing.T) {
	s := setup(t)
	activate(t, s, "claude-alpha", model.PrincipalAgent)
	before, _ := s.State()
	old := before.Agents["claude-alpha"].KeyFingerprint
	if _, err := s.RotateKey("claude-alpha"); err != nil {
		t.Fatal(err)
	}
	if err := s.Verify(0, 0); err != nil {
		t.Fatal(err)
	}
	after, _ := s.State()
	if after.Agents["claude-alpha"].KeyFingerprint == old {
		t.Fatal("fingerprint did not rotate")
	}
}

func TestElevateKeyRegistersElevatedPublicKeyOnState(t *testing.T) {
	s := setup(t)
	event, err := s.ElevateKey("owner", "a strong passphrase")
	if err != nil {
		t.Fatal(err)
	}
	if event.Type != "agent.elevate-key" {
		t.Fatalf("expected an agent.elevate-key event, got %q", event.Type)
	}
	state, err := s.State()
	if err != nil {
		t.Fatal(err)
	}
	owner := state.Agents["owner"]
	if owner.ElevatedPublicKey == "" || owner.ElevatedKeyFingerprint == "" {
		t.Fatalf("expected owner's elevated key to be recorded on state: %+v", owner)
	}
}

func TestElevateKeyReplacementUsesCurrentPassphrase(t *testing.T) {
	s := setup(t)
	first, err := s.ElevateKey("owner", "current fixture passphrase")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := s.ElevateKey("owner", "replacement fixture passphrase"); err == nil {
		t.Fatal("expected replacement to require the current passphrase")
	}
	s.PassphrasePrompt = func(string) (string, error) { return "current fixture passphrase", nil }
	replaced, err := s.ElevateKey("owner", "replacement fixture passphrase")
	if err != nil {
		t.Fatal(err)
	}
	if replaced.KeyFingerprint == first.KeyFingerprint {
		t.Fatal("replacement was signed by the primary key")
	}
	if err := s.Verify(0, 0); err != nil {
		t.Fatal(err)
	}
}

// TestExecuteRequiresPassphrasePromptOnceElevatedKeyIsRegistered is the
// service-layer end-to-end test for the whole feature: once an actor has an
// elevated key, both agent.activate(ORCHESTRATOR) and
// approval.approve(HUMAN tier) must go through Service.PassphrasePrompt to
// get signed -- a nil prompt fails clearly, a wrong passphrase fails
// clearly (via identity.Credential.Decrypted's AES-GCM check), and the
// correct passphrase succeeds end-to-end against the real local daemon.
func TestExecuteRequiresPassphrasePromptOnceElevatedKeyIsRegistered(t *testing.T) {
	s := setup(t)
	activate(t, s, "claude-candidate", model.PrincipalAgent)
	if _, err := s.ElevateKey("owner", "correct passphrase"); err != nil {
		t.Fatal(err)
	}

	approvalID := protocol.OrchestratorGrantApprovalID("claude-candidate")
	action := protocol.OrchestratorGrantApprovalAction("claude-candidate")
	// approval.request itself is never classified as needing the elevated
	// key (only approval.approve is), so this must still succeed signed
	// with the plain primary key even though owner now has an elevated one.
	must(t, s, "owner", "approval.request", approvalID, model.ApprovalRequested{Tier: "HUMAN", Action: action, Reason: "test"})

	// No prompt wired up at all: must fail clearly, not hang or silently
	// fall back to the primary key.
	if _, err := s.Execute("owner", "approval.approve", approvalID, model.ApprovalResponse{}); err == nil {
		t.Fatal("expected approval.approve to fail with no PassphrasePrompt configured")
	} else if !strings.Contains(err.Error(), "passphrase") {
		t.Fatalf("expected a passphrase-shaped error, got: %v", err)
	}

	// Prompt wired up but returns the wrong passphrase: must fail via
	// AES-GCM authentication, not succeed with a garbage key.
	s.PassphrasePrompt = func(string) (string, error) { return "wrong passphrase", nil }
	if _, err := s.Execute("owner", "approval.approve", approvalID, model.ApprovalResponse{}); err == nil {
		t.Fatal("expected approval.approve to fail with an incorrect passphrase")
	}

	// A prompt that itself errors (e.g. the user cancelling) must propagate
	// that error rather than proceeding.
	promptErr := errors.New("user cancelled")
	s.PassphrasePrompt = func(string) (string, error) { return "", promptErr }
	if _, err := s.Execute("owner", "approval.approve", approvalID, model.ApprovalResponse{}); !errors.Is(err, promptErr) {
		t.Fatalf("expected the prompt's own error to propagate, got: %v", err)
	}

	// Correct passphrase: succeeds end-to-end, and the resulting approval
	// is genuinely APPROVED (not just "no error").
	s.PassphrasePrompt = func(string) (string, error) { return "correct passphrase", nil }
	if _, err := s.Execute("owner", "approval.approve", approvalID, model.ApprovalResponse{}); err != nil {
		t.Fatalf("expected approval.approve to succeed with the correct passphrase: %v", err)
	}
	state, err := s.State()
	if err != nil {
		t.Fatal(err)
	}
	if state.Approvals[approvalID].Status != "APPROVED" {
		t.Fatalf("expected the approval to be APPROVED, got %+v", state.Approvals[approvalID])
	}

	// The second sensitive transition -- the orchestrator grant itself --
	// goes through the identical PassphrasePrompt path.
	if _, err := s.Execute("owner", "agent.activate", "claude-candidate", model.AgentActivated{Role: model.RoleOrchestrator, Scopes: []string{"src"}}); err != nil {
		t.Fatalf("expected the orchestrator grant to succeed with the correct passphrase: %v", err)
	}
	state, err = s.State()
	if err != nil {
		t.Fatal(err)
	}
	if state.Agents["claude-candidate"].Role != model.RoleOrchestrator {
		t.Fatalf("expected candidate to be granted ORCHESTRATOR, got %+v", state.Agents["claude-candidate"])
	}
}

// TestSwitchRoleSelfServiceSucceedsEndToEndWithNoElevation is the
// full-daemon end-to-end counterpart to the ValidateTransition-level
// agent.switch-role coverage in internal/protocol: a non-elevated principal
// relabels its own role with a bare Execute call, no owner/orchestrator
// action and no elevated key involved at all -- confirming the whole
// client-to-daemon round trip, not just the validator in isolation.
func TestSwitchRoleSelfServiceSucceedsEndToEndWithNoElevation(t *testing.T) {
	s := setup(t)
	activate(t, s, "claude-builder", model.PrincipalAgent)
	if _, err := s.Execute("claude-builder", "agent.switch-role", "claude-builder", model.AgentRoleSwitched{Role: model.Role("Frontend-Architect")}); err != nil {
		t.Fatalf("expected a non-elevated self-switch to succeed: %v", err)
	}
	state, err := s.State()
	if err != nil {
		t.Fatal(err)
	}
	if state.Agents["claude-builder"].Role != "Frontend-Architect" {
		t.Fatalf("expected builder's role to become Frontend-Architect, got %+v", state.Agents["claude-builder"])
	}
	if _, err := s.Execute("claude-builder", "agent.switch-role", "someone-else", model.AgentRoleSwitched{Role: model.Role("Tester")}); err == nil {
		t.Fatal("expected switching a different principal's role to fail end-to-end too")
	}
}

// TestSwitchRoleToOrchestratorRequiresPassphrasePromptOnceElevatedKeyIsRegistered
// is the switch-role sibling of
// TestExecuteRequiresPassphrasePromptOnceElevatedKeyIsRegistered: switching
// yourself to ORCHESTRATOR goes through the identical PassphrasePrompt path
// as being granted it via agent.activate, once you've registered your own
// elevated key.
func TestSwitchRoleToOrchestratorRequiresPassphrasePromptOnceElevatedKeyIsRegistered(t *testing.T) {
	s := setup(t)
	activate(t, s, "human-candidate", model.PrincipalHuman)
	if _, err := s.ElevateKey("human-candidate", "correct passphrase"); err != nil {
		t.Fatal(err)
	}

	approvalID := protocol.OrchestratorGrantApprovalID("human-candidate")
	action := protocol.OrchestratorGrantApprovalAction("human-candidate")
	must(t, s, "owner", "approval.request", approvalID, model.ApprovalRequested{Tier: "HUMAN", Action: action, Reason: "test"})
	must(t, s, "owner", "approval.approve", approvalID, model.ApprovalResponse{})

	// No prompt wired up: must fail clearly.
	if _, err := s.Execute("human-candidate", "agent.switch-role", "human-candidate", model.AgentRoleSwitched{Role: model.RoleOrchestrator}); err == nil {
		t.Fatal("expected agent.switch-role to fail with no PassphrasePrompt configured")
	} else if !strings.Contains(err.Error(), "passphrase") {
		t.Fatalf("expected a passphrase-shaped error, got: %v", err)
	}

	// Wrong passphrase: fails via AES-GCM authentication, not a garbage key.
	s.PassphrasePrompt = func(string) (string, error) { return "wrong passphrase", nil }
	if _, err := s.Execute("human-candidate", "agent.switch-role", "human-candidate", model.AgentRoleSwitched{Role: model.RoleOrchestrator}); err == nil {
		t.Fatal("expected agent.switch-role to fail with an incorrect passphrase")
	}

	// Correct passphrase: succeeds end-to-end, genuinely ORCHESTRATOR, not
	// just "no error."
	s.PassphrasePrompt = func(string) (string, error) { return "correct passphrase", nil }
	if _, err := s.Execute("human-candidate", "agent.switch-role", "human-candidate", model.AgentRoleSwitched{Role: model.RoleOrchestrator}); err != nil {
		t.Fatalf("expected the self-switch to orchestrator to succeed with the correct passphrase: %v", err)
	}
	state, err := s.State()
	if err != nil {
		t.Fatal(err)
	}
	if state.Agents["human-candidate"].Role != model.RoleOrchestrator {
		t.Fatalf("expected human-candidate to become ORCHESTRATOR, got %+v", state.Agents["human-candidate"])
	}
}

// TestExecuteRequiresPassphrasePromptToRevokeOrchestrator is the revoke-side
// sibling of TestExecuteRequiresPassphrasePromptOnceElevatedKeyIsRegistered:
// revoking an orchestrator is exactly as sensitive as granting the role and
// goes through the identical client-side PassphrasePrompt path.
func TestExecuteRequiresPassphrasePromptToRevokeOrchestrator(t *testing.T) {
	s := setup(t)
	activate(t, s, "claude-candidate", model.PrincipalAgent)
	if _, err := s.ElevateKey("owner", "correct passphrase"); err != nil {
		t.Fatal(err)
	}
	s.PassphrasePrompt = func(string) (string, error) { return "correct passphrase", nil }
	grantOrchestrator(t, s, "owner", "claude-candidate", []string{"src"})

	s.PassphrasePrompt = nil
	if _, err := s.Execute("owner", "agent.revoke", "claude-candidate", model.AgentRevoked{}); err == nil {
		t.Fatal("expected revoking an orchestrator to fail with no PassphrasePrompt configured")
	} else if !strings.Contains(err.Error(), "passphrase") {
		t.Fatalf("expected a passphrase-shaped error, got: %v", err)
	}

	s.PassphrasePrompt = func(string) (string, error) { return "correct passphrase", nil }
	if _, err := s.Execute("owner", "agent.revoke", "claude-candidate", model.AgentRevoked{}); err != nil {
		t.Fatalf("expected the revoke to succeed with the correct passphrase: %v", err)
	}
	state, err := s.State()
	if err != nil {
		t.Fatal(err)
	}
	if state.Agents["claude-candidate"].Status != "REVOKED" {
		t.Fatalf("expected candidate to be revoked, got %+v", state.Agents["claude-candidate"])
	}
}

func TestExecuteRequiresPassphrasePromptToDeleteRevokedAgent(t *testing.T) {
	s := setup(t)
	activate(t, s, "claude-candidate", model.PrincipalAgent)
	if _, err := s.ElevateKey("owner", "correct passphrase"); err != nil {
		t.Fatal(err)
	}
	// Revoking another principal is itself elevated (RFC 0052).
	if _, err := s.ExecuteWithPassphrase("owner", "agent.revoke", "claude-candidate",
		model.AgentRevoked{Reason: "retired"}, "correct passphrase"); err != nil {
		t.Fatalf("revoke candidate: %v", err)
	}

	if _, err := s.Execute("owner", "agent.delete", "claude-candidate",
		model.AgentDeleted{Reason: "remove retired identity"}); err == nil {
		t.Fatal("expected deleting a revoked principal to fail with no PassphrasePrompt configured")
	} else if !strings.Contains(err.Error(), "passphrase") {
		t.Fatalf("expected a passphrase-shaped error, got: %v", err)
	}
	s.PassphrasePrompt = func(string) (string, error) { return "correct passphrase", nil }
	event, err := s.Execute("owner", "agent.delete", "claude-candidate",
		model.AgentDeleted{Reason: "remove retired identity"})
	if err != nil {
		t.Fatalf("expected deletion to succeed with the correct passphrase: %v", err)
	}
	if event.KeyFingerprint == "" {
		t.Fatal("service result did not expose the authority-attested signing-key fingerprint")
	}
	state, err := s.State()
	if err != nil {
		t.Fatal(err)
	}
	if _, exists := state.Agents["claude-candidate"]; exists {
		t.Fatal("deleted principal remained in state")
	}
}

// TestExecuteDoesNotPromptForRoutineActions guards against the passphrase
// prompt leaking into ordinary, non-sensitive writes once an elevated key
// exists -- the whole point of scoping this narrowly rather than
// blanket-protecting every signature.
func TestExecuteDoesNotPromptForRoutineActions(t *testing.T) {
	s := setup(t)
	if _, err := s.ElevateKey("owner", "correct passphrase"); err != nil {
		t.Fatal(err)
	}
	s.PassphrasePrompt = func(string) (string, error) {
		t.Fatal("PassphrasePrompt must not be called for a routine, non-elevated action")
		return "", nil
	}
	must(t, s, "owner", "task.create", "task-1", model.TaskCreated{
		Title: "Routine", Repository: "local", Branch: "feature", Resources: []string{"src/x"},
	})
	must(t, s, "owner", "message.post", "note-1", model.MessagePosted{Kind: "FYI", To: []string{"owner"}, Subject: "routine"})
}

// TestGrantNeedsThePassphraseOnceAnElevatedKeyExists pins RFC 0052 option
// B on the client: inviting an agent decrypts the elevated key.
func TestGrantNeedsThePassphraseOnceAnElevatedKeyExists(t *testing.T) {
	s := setup(t)
	if _, _, err := s.Grant("owner", "codex-a", "IMPLEMENTER", []string{"src"}, time.Hour); err != nil {
		t.Fatalf("an owner without an elevated key grants with the everyday key: %v", err)
	}
	if _, err := s.ElevateKey("owner", "correct passphrase"); err != nil {
		t.Fatal(err)
	}
	if _, _, err := s.Grant("owner", "codex-b", "IMPLEMENTER", []string{"src"}, time.Hour); err == nil || !strings.Contains(err.Error(), "passphrase") {
		t.Fatalf("expected the grant to need the passphrase, got %v", err)
	}
	prompted := false
	s.PassphrasePrompt = func(string) (string, error) { prompted = true; return "correct passphrase", nil }
	if _, _, err := s.Grant("owner", "codex-b", "IMPLEMENTER", []string{"src"}, time.Hour); err != nil || !prompted {
		t.Fatalf("grant with the passphrase: err=%v prompted=%v", err, prompted)
	}
}

// failingPuts makes Put fail while broken is set, as a full or locked
// credential store would.
type failingPuts struct {
	identity.Store
	broken bool
}

func (f *failingPuts) Put(c identity.Credential) error {
	if f.broken {
		return errors.New("credential store unavailable")
	}
	return f.Store.Put(c)
}

// TestJoinNeverActivatesAnAgentWhoseKeyWasNotStored is codex's R6 review
// repro: a credential-store failure used to leave the agent ACTIVE with
// its private key lost, and the retry then failed. The key is now stored
// first, and a retry after a committed join reports it.
func TestJoinNeverActivatesAnAgentWhoseKeyWasNotStored(t *testing.T) {
	s := setup(t)
	_, token, err := s.Grant("owner", "codex-a", "IMPLEMENTER", []string{"src"}, time.Hour)
	if err != nil {
		t.Fatal(err)
	}
	store := &failingPuts{Store: s.Store.Credentials, broken: true}
	s.Store.Credentials = store
	if _, _, err = s.Join("codex-a", "", token); err == nil || !strings.Contains(err.Error(), "grant is still unused") {
		t.Fatalf("a failed key store must stop the join, got %v", err)
	}
	state, err := s.State()
	if err != nil {
		t.Fatal(err)
	}
	if _, exists := state.Agents["codex-a"]; exists || state.Grants["codex-a"].Status != model.GrantStatusIssued {
		t.Fatalf("nothing may be committed when the key can't be stored: agent=%+v grant=%+v", state.Agents["codex-a"], state.Grants["codex-a"])
	}

	store.broken = false
	event, joined, err := s.Join("codex-a", "", token)
	if err != nil || !joined || event.Type != "agent.join" {
		t.Fatalf("retry after the store recovers: joined=%v err=%v", joined, err)
	}
	// The same command again, as after a commit whose reply was lost,
	// reports the earlier join rather than failing.
	if _, joined, err = s.Join("codex-a", "", token); err != nil || joined {
		t.Fatalf("a retry after a committed join must report it: joined=%v err=%v", joined, err)
	}
	stored, err := s.Store.Credentials.Get(mustProjectID(t, s), "codex-a")
	if err != nil {
		t.Fatal(err)
	}
	state, err = s.State()
	if err != nil {
		t.Fatal(err)
	}
	if state.Agents["codex-a"].PublicKey != stored.PublicKey {
		t.Fatal("the active agent's key is not the stored one")
	}
}

func mustProjectID(t *testing.T, s *service.Service) string {
	t.Helper()
	cfg, err := s.Store.Config()
	if err != nil {
		t.Fatal(err)
	}
	return cfg.ProjectID
}

// TestConcurrentJoinsShareOneKey is codex's R6 re-review repro: two joins
// for the same agent each generated a key, and the loser overwrote the
// winner's stored key. Key creation is now locked per agent, so every
// attempt signs with the same key and the stored key stays the active one.
func TestConcurrentJoinsShareOneKey(t *testing.T) {
	s := setup(t)
	_, token, err := s.Grant("owner", "codex-a", "IMPLEMENTER", []string{"src"}, time.Hour)
	if err != nil {
		t.Fatal(err)
	}
	const attempts = 8
	type outcome struct {
		joined bool
		err    error
	}
	results := make(chan outcome, attempts)
	start := make(chan struct{})
	for i := 0; i < attempts; i++ {
		go func() {
			<-start
			_, joined, joinErr := s.Join("codex-a", "", token)
			results <- outcome{joined, joinErr}
		}()
	}
	close(start)
	fresh := 0
	for i := 0; i < attempts; i++ {
		r := <-results
		if r.joined {
			fresh++
		}
		if r.err != nil && !strings.Contains(r.err.Error(), "principal already exists") {
			t.Errorf("unexpected join error: %v", r.err)
		}
	}
	if fresh != 1 {
		t.Fatalf("%d joins committed, want exactly 1", fresh)
	}
	stored, err := s.Store.Credentials.Get(mustProjectID(t, s), "codex-a")
	if err != nil {
		t.Fatal(err)
	}
	state, err := s.State()
	if err != nil {
		t.Fatal(err)
	}
	if state.Agents["codex-a"].PublicKey != stored.PublicKey {
		t.Fatal("the stored key no longer matches the joined agent's key")
	}
}

// TestJoinRecoveryIsOnlyForARedeemedGrant: an existing principal is never
// reported as joined unless it joined through its own grant with the
// stored key. Joining as the owner fails and leaves its profile HUMAN.
func TestJoinRecoveryIsOnlyForARedeemedGrant(t *testing.T) {
	s := setup(t)
	spy := &credentialReads{Store: s.Store.Credentials}
	s.Store.Credentials = spy
	if _, _, err := s.Join("owner", "", "any-token"); err == nil || !strings.Contains(err.Error(), "principal already exists") {
		t.Fatalf("joining as the owner must fail, got %v", err)
	}
	if spy.reads["owner"] != 0 {
		t.Fatalf("a refused join read the owner's credential %d times; RFC 0052 allows none", spy.reads["owner"])
	}
	s.Store.Credentials = spy.Store
	activate(t, s, "codex-legacy", model.PrincipalAgent)
	if _, _, err := s.Join("codex-legacy", "", "any-token"); err == nil || !strings.Contains(err.Error(), "principal already exists") {
		t.Fatalf("an agent registered without a grant is not a join to recover, got %v", err)
	}
	config, err := identity.LoadUserConfig()
	if err != nil {
		t.Fatal(err)
	}
	if p := config.Profiles[mustProjectID(t, s)+":owner"]; p.PrincipalType != identity.PrincipalTypeHuman {
		t.Fatalf("owner profile = %+v, want HUMAN", p)
	}
}

// credentialReads counts Get calls per actor.
type credentialReads struct {
	identity.Store
	reads map[string]int
}

func (c *credentialReads) Get(projectID, actor string) (identity.Credential, error) {
	if c.reads == nil {
		c.reads = map[string]int{}
	}
	c.reads[actor]++
	return c.Store.Get(projectID, actor)
}

func TestTakeLeaseRenewAndNamedReview(t *testing.T) {
	s := setup(t)
	for _, actor := range []string{"codex-builder", "codex-reviewer"} {
		activate(t, s, actor, model.PrincipalAgent)
	}
	must(t, s, "owner", "task.create", "work", model.TaskCreated{
		Title: "Work", Repository: "local", Branch: "dev", Resources: []string{"src/work"},
	})
	must(t, s, "codex-builder", "task.take", "work", model.TaskClaimed{})
	before, err := s.StateSelection("work", "tasks")
	if err != nil || before.Tasks["work"].Status != "IN_PROGRESS" {
		t.Fatalf("take must start the claimed task: %+v, %v", before.Tasks, err)
	}
	must(t, s, "codex-builder", "message.post", "progress", model.MessagePosted{
		Kind: "FYI", To: []string{"owner"}, Subject: "Progress", TaskID: "work",
	})
	after, err := s.StateSelection("work", "tasks")
	if err != nil || !after.Tasks["work"].LeaseUntil.After(before.Tasks["work"].LeaseUntil) {
		t.Fatalf("task-linked write did not extend holder's lease: %+v, %v", after.Tasks, err)
	}
	must(t, s, "codex-builder", "task.review", "work", model.TaskStatus{Reviewer: "codex-reviewer"})
	if _, err := s.Execute("codex-builder", "task.complete", "work", model.TaskStatus{}); err == nil {
		t.Fatal("the holder completed its own named review")
	}
	must(t, s, "codex-reviewer", "task.complete", "work", model.TaskStatus{})
	must(t, s, "owner", "task.create", "release", model.TaskCreated{
		Title: "Release", Repository: "local", Branch: "dev", Resources: []string{"src/release"},
	})
	must(t, s, "codex-builder", "task.take", "release", model.TaskClaimed{})
	must(t, s, "codex-builder", "task.release", "release", model.TaskStatus{})
	must(t, s, "codex-reviewer", "task.take", "release", model.TaskClaimed{})
}
