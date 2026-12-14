package protocol

import (
	"strings"
	"testing"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/model"
)

func TestRequiresElevatedKeyClassifiesOrchestratorGrant(t *testing.T) {
	st := model.State{}
	if RequiresElevatedKey(st, "owner", "agent.activate", "claude-candidate", model.AgentActivated{Role: model.RoleOrchestrator}) != true {
		t.Fatal("expected an ORCHESTRATOR grant to require the elevated key")
	}
	// RFC 0052 option B: every activation is a governance write.
	if RequiresElevatedKey(st, "owner", "agent.activate", "claude-candidate", model.AgentActivated{Role: model.Role("MEMBER")}) != true {
		t.Fatal("expected every activation to require the elevated key")
	}
}

func TestRequiresElevatedKeyClassifiesHumanTierApproval(t *testing.T) {
	st := model.State{Approvals: map[string]model.Approval{
		"approval-1": {ID: "approval-1", Tier: "HUMAN"},
		"approval-2": {ID: "approval-2", Tier: "ORCHESTRATOR"},
	}}
	if RequiresElevatedKey(st, "owner", "approval.approve", "approval-1", model.ApprovalResponse{}) != true {
		t.Fatal("expected a HUMAN-tier approval to require the elevated key")
	}
	if RequiresElevatedKey(st, "owner", "approval.approve", "approval-2", model.ApprovalResponse{}) != false {
		t.Fatal("expected an ORCHESTRATOR-tier approval not to require the elevated key")
	}
	if RequiresElevatedKey(st, "owner", "approval.approve", "unknown-id", model.ApprovalResponse{}) != false {
		t.Fatal("expected a missing approval to fail closed to false, not panic on a nil map read")
	}
}

func TestRequiresElevatedKeyClassifiesRevokeOfOrchestratorOrHuman(t *testing.T) {
	st := model.State{Agents: map[string]model.Agent{
		"agent-orch":  agentOrchestrator("agent-orch"),
		"human-agent": {ID: "human-agent", Status: "ACTIVE", Role: model.Role("MEMBER"), PrincipalType: model.PrincipalHuman},
		"plain-agent": {ID: "plain-agent", Status: "ACTIVE", Role: model.Role("MEMBER"), PrincipalType: model.PrincipalAgent},
	}}
	if RequiresElevatedKey(st, "owner", "agent.revoke", "agent-orch", model.AgentRevoked{}) != true {
		t.Fatal("expected revoking an orchestrator to require the elevated key")
	}
	if RequiresElevatedKey(st, "owner", "agent.revoke", "human-agent", model.AgentRevoked{}) != true {
		t.Fatal("expected revoking a human principal to require the elevated key")
	}
	if RequiresElevatedKey(st, "owner", "agent.revoke", "plain-agent", model.AgentRevoked{}) != true {
		t.Fatal("expected revoking any other principal to require the elevated key (RFC 0052)")
	}
	if RequiresElevatedKey(st, "agent-orch", "agent.revoke", "agent-orch", model.AgentRevoked{}) != false {
		t.Fatal("expected self-revocation to bypass the elevated-key requirement, mirroring the human-only check's self-bypass")
	}
}

func TestRequiresElevatedKeyClassifiesAgentDeletion(t *testing.T) {
	st := model.State{Agents: map[string]model.Agent{
		"revoked": {ID: "revoked", Status: "REVOKED", Role: model.Role("MEMBER"), PrincipalType: model.PrincipalAgent},
		"active":  {ID: "active", Status: "ACTIVE", Role: model.Role("MEMBER"), PrincipalType: model.PrincipalAgent},
	}}
	if !RequiresElevatedKey(st, "owner", "agent.delete", "revoked", model.AgentDeleted{Reason: "cleanup"}) {
		t.Fatal("expected deletion of a revoked principal to require the elevated key")
	}
	if RequiresElevatedKey(st, "owner", "agent.delete", "active", model.AgentDeleted{Reason: "cleanup"}) {
		t.Fatal("expected an invalid active-target deletion not to be classified as an elevated transition")
	}
}

func TestAgentDeleteRequiresRevokedTargetAndHumanActor(t *testing.T) {
	humanOwner := humanAgent("owner")
	agentLead := agentOrchestrator("claude-agent-lead")
	activeTarget := model.Agent{ID: "target", Status: "ACTIVE", Role: model.Role("MEMBER"), PrincipalType: model.PrincipalAgent}
	st := model.State{Agents: map[string]model.Agent{
		"owner": humanOwner, "claude-agent-lead": agentLead, "target": activeTarget,
	}}
	if _, err := ValidateTransition(st, "owner", "agent.delete", "target",
		model.AgentDeleted{Reason: "cleanup"}, time.Now()); err == nil {
		t.Fatal("expected deletion of an active principal to be rejected")
	}
	pendingTarget := activeTarget
	pendingTarget.Status = "PENDING"
	st.Agents["target"] = pendingTarget
	if _, err := ValidateTransition(st, "owner", "agent.delete", "target",
		model.AgentDeleted{Reason: "cleanup"}, time.Now()); err == nil {
		t.Fatal("expected deletion of a pending principal to be rejected")
	}
	revokedTarget := activeTarget
	revokedTarget.Status = "REVOKED"
	st.Agents["target"] = revokedTarget
	if _, err := ValidateTransition(st, "claude-agent-lead", "agent.delete", "target",
		model.AgentDeleted{Reason: "cleanup"}, time.Now()); err == nil {
		t.Fatal("expected an agent principal to be rejected deleting a principal")
	}
	if _, err := ValidateTransition(st, "owner", "agent.delete", "target",
		model.AgentDeleted{}, time.Now()); err == nil {
		t.Fatal("expected deletion without an audit reason to be rejected")
	}
	if _, err := ValidateTransition(st, "owner", "agent.delete", "target",
		model.AgentDeleted{Reason: "cleanup"}, time.Now()); err != nil {
		t.Fatalf("expected a human owner to delete a revoked principal: %v", err)
	}
}

func TestRequiresElevatedKeyFalseForUnrelatedTransitions(t *testing.T) {
	st := model.State{}
	for _, typ := range []string{"task.create", "message.post", "agent.register", "agent.join", "document.create"} {
		if RequiresElevatedKey(st, "owner", typ, "x", nil) {
			t.Fatalf("expected %q not to require the elevated key", typ)
		}
	}
	// Acting on yourself is never an escalation.
	for _, typ := range []string{"agent.rotate-key", "agent.revoke", "agent.suspend", "agent.rename"} {
		if RequiresElevatedKey(st, "owner", typ, "owner", nil) {
			t.Fatalf("expected %q on yourself not to require the elevated key", typ)
		}
	}
}

// TestRequiresElevatedKeyCoversGovernance pins RFC 0052 option B: changes
// to who is in the project, or how it is governed, need the elevated key
// once the signer has one.
func TestRequiresElevatedKeyCoversGovernance(t *testing.T) {
	st := model.State{}
	for _, typ := range []string{"agent.grant", "agent.grant-revoke", "agent.activate", "agent.suspend", "agent.rename", "agent.rotate-key", "agent.revoke",
		"project.settings.update", "provider.register", "provider.retire"} {
		if !RequiresElevatedKey(st, "owner", typ, "codex-2", nil) {
			t.Fatalf("expected %q to require the elevated key", typ)
		}
	}
}

func humanAgent(id string) model.Agent {
	return model.Agent{ID: id, Status: "ACTIVE", Role: model.RoleOwner, PrincipalType: model.PrincipalHuman}
}

func TestValidateTransitionElevateKeyRequiresSelf(t *testing.T) {
	st := model.State{Agents: map[string]model.Agent{"owner": humanAgent("owner")}}
	if _, err := ValidateTransition(st, "owner", "agent.elevate-key", "someone-else",
		model.AgentElevatedKeyRegistered{PublicKey: "pk"}, time.Now()); err == nil {
		t.Fatal("expected registering an elevated key for a different id to be rejected")
	}
}

func TestValidateTransitionElevateKeyRequiresHumanPrincipal(t *testing.T) {
	agentPrincipal := model.Agent{ID: "worker", Status: "ACTIVE", Role: model.Role("MEMBER"), PrincipalType: model.PrincipalAgent}
	st := model.State{Agents: map[string]model.Agent{"worker": agentPrincipal}}
	if _, err := ValidateTransition(st, "worker", "agent.elevate-key", "worker",
		model.AgentElevatedKeyRegistered{PublicKey: "pk"}, time.Now()); err == nil {
		t.Fatal("expected an AGENT-principal to be rejected registering an elevated key")
	}
}

func TestValidateTransitionElevateKeyRequiresPublicKey(t *testing.T) {
	st := model.State{Agents: map[string]model.Agent{"owner": humanAgent("owner")}}
	if _, err := ValidateTransition(st, "owner", "agent.elevate-key", "owner",
		model.AgentElevatedKeyRegistered{}, time.Now()); err == nil {
		t.Fatal("expected an empty public key to be rejected")
	}
}

func TestValidateTransitionElevateKeySucceedsForSelfHuman(t *testing.T) {
	st := model.State{Agents: map[string]model.Agent{"owner": humanAgent("owner")}}
	if _, err := ValidateTransition(st, "owner", "agent.elevate-key", "owner",
		model.AgentElevatedKeyRegistered{PublicKey: "pk"}, time.Now()); err != nil {
		t.Fatalf("expected a human principal registering its own elevated key to succeed: %v", err)
	}
}

// TestValidateTransitionElevateKeyIsNotElevationGated proves agent.elevate-key
// is deliberately absent from elevated() -- an ordinary, non-owner,
// non-orchestrator human principal can still register its own elevated key,
// since this is inherently self-scoped and grants no authority over anyone
// else.
func TestValidateTransitionElevateKeyIsNotElevationGated(t *testing.T) {
	plainHuman := model.Agent{ID: "human-agent", Status: "ACTIVE", Role: model.Role("MEMBER"), PrincipalType: model.PrincipalHuman}
	st := model.State{Agents: map[string]model.Agent{"human-agent": plainHuman}}
	if _, err := ValidateTransition(st, "human-agent", "agent.elevate-key", "human-agent",
		model.AgentElevatedKeyRegistered{PublicKey: "pk"}, time.Now()); err != nil {
		t.Fatalf("expected a non-elevated human principal to register its own elevated key: %v", err)
	}
}

func agentOrchestrator(id string) model.Agent {
	return model.Agent{ID: id, Status: "ACTIVE", Role: model.RoleOrchestrator, PrincipalType: model.PrincipalAgent}
}

// TestAgentSuspendNeverPermitsOwnerTarget is the suspend-side sibling of the
// existing agent.revoke owner protection: a suspended principal fails
// active() on every subsequent action, including trying to reactivate
// itself, so an unprotected owner-target is a full lockout primitive for a
// project with only one human -- arguably worse than revoke, since revoke
// was already guarded and suspend wasn't.
// TestElevationRejectionNamesTheResolvedActorAndItsRole is the regression
// test for a real, confirmed live gap: "owner or orchestrator role
// required" gave no way to tell whether the actor genuinely lacked
// standing or (just as common in practice) simply resolved to the wrong
// actor in the first place -- a stale `profile use`, a leftover env var,
// or picking the wrong identity from the TUI's actor switcher. The
// rejection looked identical either way. Naming the actor and its actual
// role turns that into a one-line diagnosis.
func TestElevationRejectionNamesTheResolvedActorAndItsRole(t *testing.T) {
	st := model.State{Agents: map[string]model.Agent{
		"plain-agent": {ID: "plain-agent", Status: "ACTIVE", Role: model.Role("MEMBER"), PrincipalType: model.PrincipalAgent},
	}}
	_, err := ValidateTransition(st, "plain-agent", "agent.activate", "target",
		model.AgentActivated{Role: model.Role("MEMBER")}, time.Now())
	if err == nil {
		t.Fatal("expected a non-elevated actor to be rejected")
	}
	msg := err.Error()
	if !strings.Contains(msg, "plain-agent") {
		t.Fatalf("error %q does not name the actor that was actually resolved", msg)
	}
	if !strings.Contains(msg, "role is member") {
		t.Fatalf("error %q does not name the actor's actual current role", msg)
	}
}

func TestAgentSuspendNeverPermitsOwnerTarget(t *testing.T) {
	st := model.State{Agents: map[string]model.Agent{
		"owner":      humanAgent("owner"),
		"agent-orch": agentOrchestrator("agent-orch"),
	}}
	if _, err := ValidateTransition(st, "agent-orch", "agent.suspend", "owner", model.TaskStatus{}, time.Now()); err == nil {
		t.Fatal("expected suspending the owner to be rejected, even by an elevated actor")
	}
}

// TestAgentSuspendOfOrchestratorRequiresHumanActor mirrors
// TestAgentRevokeOfOrchestratorRequiresHumanActor: an AGENT-principal
// orchestrator must not be able to unilaterally suspend a different
// orchestrator or any human principal, only a human actor can.
func TestAgentSuspendOfOrchestratorRequiresHumanActor(t *testing.T) {
	st := model.State{Agents: map[string]model.Agent{
		"owner":           humanAgent("owner"),
		"agent-orch":      agentOrchestrator("agent-orch"),
		"other-orch":      agentOrchestrator("other-orch"),
		"human-non-owner": {ID: "human-non-owner", Status: "ACTIVE", Role: model.Role("MEMBER"), PrincipalType: model.PrincipalHuman},
	}}
	if _, err := ValidateTransition(st, "agent-orch", "agent.suspend", "other-orch", model.TaskStatus{}, time.Now()); err == nil {
		t.Fatal("expected an agent-principal orchestrator to be rejected suspending another orchestrator")
	}
	if _, err := ValidateTransition(st, "agent-orch", "agent.suspend", "human-non-owner", model.TaskStatus{}, time.Now()); err == nil {
		t.Fatal("expected an agent-principal orchestrator to be rejected suspending a human principal")
	}
	if _, err := ValidateTransition(st, "owner", "agent.suspend", "other-orch", model.TaskStatus{}, time.Now()); err != nil {
		t.Fatalf("expected a human owner to be permitted suspending an orchestrator: %v", err)
	}
}

// TestAgentSuspendSelfBypassesHumanGate proves self-suspension bypasses the
// human-only gate, mirroring agent.revoke's self-revoke bypass -- an
// AGENT-principal orchestrator can voluntarily suspend itself.
func TestAgentSuspendSelfBypassesHumanGate(t *testing.T) {
	st := model.State{Agents: map[string]model.Agent{"agent-orch": agentOrchestrator("agent-orch")}}
	if _, err := ValidateTransition(st, "agent-orch", "agent.suspend", "agent-orch", model.TaskStatus{}, time.Now()); err != nil {
		t.Fatalf("expected self-suspension to bypass the human-only gate: %v", err)
	}
}

// TestAgentSuspendOfPlainAgentNeedsOnlyOrdinaryElevation confirms the new
// protection doesn't overreach: suspending a plain AGENT- or OBSERVER-role
// principal still needs only the ordinary owner-or-orchestrator elevation
// this transition already required.
func TestAgentSuspendOfPlainAgentNeedsOnlyOrdinaryElevation(t *testing.T) {
	st := model.State{Agents: map[string]model.Agent{
		"agent-orch":       agentOrchestrator("agent-orch"),
		"claude-bystander": {ID: "claude-bystander", Status: "ACTIVE", Role: model.Role("MEMBER"), PrincipalType: model.PrincipalAgent},
	}}
	if _, err := ValidateTransition(st, "agent-orch", "agent.suspend", "claude-bystander", model.TaskStatus{}, time.Now()); err != nil {
		t.Fatalf("expected an agent-principal orchestrator to suspend a plain agent: %v", err)
	}
}

// TestAgentRotateKeyRejectsCrossActorTarget closes a latent identity-hijack
// primitive: rotating a DIFFERENT principal's key had no consent check at
// all -- the reducer applies the new public key to the target
// unconditionally. Even the project owner (maximal elevation) must not be
// able to do this to someone else; there is no legitimate use case for it
// anywhere in the shipped system, so it's removed outright rather than
// gated.
func TestAgentRotateKeyRejectsCrossActorTarget(t *testing.T) {
	st := model.State{Agents: map[string]model.Agent{
		"owner":  humanAgent("owner"),
		"victim": {ID: "victim", Status: "ACTIVE", Role: model.Role("MEMBER"), PrincipalType: model.PrincipalAgent},
	}}
	if _, err := ValidateTransition(st, "owner", "agent.rotate-key", "victim",
		model.AgentKeyRotated{PublicKey: "attacker-controlled-key"}, time.Now()); err == nil {
		t.Fatal("expected rotating a different principal's key to be rejected, even by the owner")
	}
}

// TestAgentRotateKeySelfStillWorks confirms the new protection doesn't
// overreach: ordinary self-service key rotation, the only case any shipped
// interface has ever used, is unaffected.
func TestAgentRotateKeySelfStillWorks(t *testing.T) {
	st := model.State{Agents: map[string]model.Agent{
		"claude-bystander": {ID: "claude-bystander", Status: "ACTIVE", Role: model.Role("MEMBER"), PrincipalType: model.PrincipalAgent},
	}}
	if _, err := ValidateTransition(st, "claude-bystander", "agent.rotate-key", "claude-bystander",
		model.AgentKeyRotated{PublicKey: "new-key"}, time.Now()); err != nil {
		t.Fatalf("expected self key rotation to still succeed: %v", err)
	}
}

func validSettings() model.ProjectSettingsUpdated {
	return model.ProjectSettingsUpdated{
		DefaultLease: "90m", StaleGrace: "30m", ActiveRetention: "720h",
		SummaryLimit: 2048, ArtifactLimitBytes: 8 * 1024 * 1024, RequireReview: true,
	}
}

// TestProjectSettingsUpdateRequiresHumanPrincipal closes a gap where an
// AGENT-principal orchestrator could unilaterally weaken project-wide safety
// settings (e.g. disabling RequireReview) -- combined with task.create's
// self-declared, ungated Risk field, enough to let an orchestrator agent
// label its own work ROUTINE and turn off the review requirement that would
// otherwise have caught it.
func TestProjectSettingsUpdateRequiresHumanPrincipal(t *testing.T) {
	st := model.State{Agents: map[string]model.Agent{
		"owner":      humanAgent("owner"),
		"agent-orch": agentOrchestrator("agent-orch"),
	}}
	if _, err := ValidateTransition(st, "agent-orch", "project.settings.update", "project", validSettings(), time.Now()); err == nil {
		t.Fatal("expected an agent-principal orchestrator to be rejected updating project settings")
	}
	if _, err := ValidateTransition(st, "owner", "project.settings.update", "project", validSettings(), time.Now()); err != nil {
		t.Fatalf("expected a human owner to update project settings: %v", err)
	}
}

// -- agent.switch-role (RFC 0018) ------------------------------------------

func switchRoleState(extra ...func(*model.State)) model.State {
	st := model.State{Agents: map[string]model.Agent{
		"owner":        humanAgent("owner"),
		"human-member": {ID: "human-member", Status: "ACTIVE", Role: model.Role("MEMBER"), PrincipalType: model.PrincipalHuman},
		"agent-member": {ID: "agent-member", Status: "ACTIVE", Role: model.Role("MEMBER"), PrincipalType: model.PrincipalAgent},
	}}
	for _, f := range extra {
		f(&st)
	}
	return st
}

func TestSwitchRoleIsSelfOnly(t *testing.T) {
	st := switchRoleState()
	if _, err := ValidateTransition(st, "agent-member", "agent.switch-role", "human-member",
		model.AgentRoleSwitched{Role: model.Role("Tester")}, time.Now()); err == nil {
		t.Fatal("expected switching a DIFFERENT principal's role to be rejected")
	}
}

func TestSwitchRoleNeverTargetsOwner(t *testing.T) {
	st := switchRoleState()
	if _, err := ValidateTransition(st, "agent-member", "agent.switch-role", "agent-member",
		model.AgentRoleSwitched{Role: model.RoleOwner}, time.Now()); err == nil {
		t.Fatal("expected switching to OWNER to be rejected")
	}
	// Case-insensitive too -- normalizeRole canonicalizes before the check.
	if _, err := ValidateTransition(st, "agent-member", "agent.switch-role", "agent-member",
		model.AgentRoleSwitched{Role: model.Role("owner")}, time.Now()); err == nil {
		t.Fatal("expected switching to owner (lowercase) to be rejected too")
	}
}

func TestSwitchRoleRejectsWhenCurrentRoleIsOwner(t *testing.T) {
	st := switchRoleState()
	if _, err := ValidateTransition(st, "owner", "agent.switch-role", "owner",
		model.AgentRoleSwitched{Role: model.Role("Tester")}, time.Now()); err == nil {
		t.Fatal("expected the owner principal to be rejected switching its own role, even to something harmless")
	}
}

func TestSwitchRoleToCustomLabelNeedsNoElevationAndPreservesCasing(t *testing.T) {
	st := switchRoleState()
	payload, err := ValidateTransition(st, "agent-member", "agent.switch-role", "agent-member",
		model.AgentRoleSwitched{Role: model.Role("Frontend-Architect")}, time.Now())
	if err != nil {
		t.Fatalf("expected a non-elevated principal to switch its own role freely: %v", err)
	}
	switched, ok := payload.(model.AgentRoleSwitched)
	if !ok || switched.Role != "Frontend-Architect" {
		t.Fatalf("expected the custom label's casing to be preserved exactly, got %#v", payload)
	}
}

func TestSwitchRoleRejectsEmptyOrOverlongRole(t *testing.T) {
	st := switchRoleState()
	if _, err := ValidateTransition(st, "agent-member", "agent.switch-role", "agent-member",
		model.AgentRoleSwitched{Role: model.Role("   ")}, time.Now()); err == nil {
		t.Fatal("expected a whitespace-only role to be rejected")
	}
	if _, err := ValidateTransition(st, "agent-member", "agent.switch-role", "agent-member",
		model.AgentRoleSwitched{Role: model.Role(strings.Repeat("x", 65))}, time.Now()); err == nil {
		t.Fatal("expected a role over 64 characters to be rejected")
	}
}

func TestSwitchRoleToOrchestratorRequiresHumanPrincipal(t *testing.T) {
	st := switchRoleState()
	if _, err := ValidateTransition(st, "agent-member", "agent.switch-role", "agent-member",
		model.AgentRoleSwitched{Role: model.RoleOrchestrator}, time.Now()); err == nil {
		t.Fatal("expected an AGENT principal to be rejected self-switching to orchestrator")
	}
}

func TestSwitchRoleToOrchestratorRequiresApproval(t *testing.T) {
	st := switchRoleState()
	if _, err := ValidateTransition(st, "human-member", "agent.switch-role", "human-member",
		model.AgentRoleSwitched{Role: model.RoleOrchestrator}, time.Now()); err == nil {
		t.Fatal("expected switching to orchestrator without a prior HUMAN-tier approval to be rejected")
	}
	approved := switchRoleState(func(s *model.State) {
		s.Approvals = map[string]model.Approval{
			OrchestratorGrantApprovalID("human-member"): {
				Action: OrchestratorGrantApprovalAction("human-member"), Status: "APPROVED", Tier: "HUMAN",
			},
		}
	})
	if _, err := ValidateTransition(approved, "human-member", "agent.switch-role", "human-member",
		model.AgentRoleSwitched{Role: model.RoleOrchestrator}, time.Now()); err != nil {
		t.Fatalf("expected switching to orchestrator with an approved HUMAN-tier approval to succeed: %v", err)
	}
}

func TestRequiresElevatedKeyClassifiesSwitchRoleToOrchestrator(t *testing.T) {
	st := model.State{}
	if RequiresElevatedKey(st, "human-member", "agent.switch-role", "human-member", model.AgentRoleSwitched{Role: model.RoleOrchestrator}) != true {
		t.Fatal("expected a self-switch to ORCHESTRATOR to require the elevated key")
	}
	if RequiresElevatedKey(st, "agent-member", "agent.switch-role", "agent-member", model.AgentRoleSwitched{Role: model.Role("Tester")}) != false {
		t.Fatal("expected a self-switch to a custom label not to require the elevated key")
	}
	if RequiresElevatedKey(st, "agent-member", "agent.switch-role", "agent-member", "not-a-payload") != false {
		t.Fatal("expected a malformed payload to fail closed to false, not panic")
	}
}

// TestAgentActivateNeverGrantsOwnerOutsideBootstrap closes the gap RFC 0018
// identified: the general agent.activate path (this validator) previously
// accepted RoleOwner for any target, silently -- unintended, since OWNER
// is meant to be reachable only through the one special bootstrap event
// (sequence == 1), handled entirely outside this validator by
// internal/personalauthority/engine.go and internal/authority/postgres.go.
func TestAgentActivateNeverGrantsOwnerOutsideBootstrap(t *testing.T) {
	st := model.State{Agents: map[string]model.Agent{
		"owner":            humanAgent("owner"),
		"claude-candidate": {ID: "claude-candidate", Status: "PENDING", PrincipalType: model.PrincipalAgent},
	}}
	if _, err := ValidateTransition(st, "owner", "agent.activate", "claude-candidate",
		model.AgentActivated{Role: model.RoleOwner}, time.Now()); err == nil {
		t.Fatal("expected agent.activate to reject OWNER as a target outside the bootstrap event")
	}
}

// TestAgentActivateNeverChangesAnExistingOwnersRole closes the symmetric
// gap: agent.activate never blocked changing a target whose CURRENT role
// is already OWNER to something else -- an owner or orchestrator acting
// administratively could otherwise strip every one of OWNER's protections
// (immune to suspend/revoke, always elevated) from the real owner with a
// single ordinary call. Mirrors agent.suspend/agent.revoke's identical,
// unconditional protection of an OWNER target, and agent.switch-role's own
// refusal to let the owner switch away from itself.
func TestAgentActivateNeverChangesAnExistingOwnersRole(t *testing.T) {
	st := model.State{Agents: map[string]model.Agent{
		"owner":        humanAgent("owner"),
		"orchestrator": {ID: "orchestrator", Status: "ACTIVE", Role: model.RoleOrchestrator, PrincipalType: model.PrincipalHuman},
	}}
	if _, err := ValidateTransition(st, "owner", "agent.activate", "owner",
		model.AgentActivated{Role: model.Role("Tester")}, time.Now()); err == nil {
		t.Fatal("expected the owner to be rejected changing its own role via agent.activate")
	}
	if _, err := ValidateTransition(st, "orchestrator", "agent.activate", "owner",
		model.AgentActivated{Role: model.Role("Tester")}, time.Now()); err == nil {
		t.Fatal("expected an orchestrator to be rejected changing the owner's role via agent.activate")
	}
}

// TestTaskCreateReportsExactlyTheMissingFields is the regression test for
// UX-09's reproduced bug: a task.create payload missing only --branch used
// to get one combined "title, repository, branch, and resources are
// required" error naming all four fields regardless of which was actually
// missing, so a fixture omitting only branch couldn't tell that from the
// message alone.
func TestTaskCreateReportsExactlyTheMissingFields(t *testing.T) {
	st := model.State{Agents: map[string]model.Agent{"owner": humanAgent("owner")}}
	_, err := ValidateTransition(st, "owner", "task.create", "task-1", model.TaskCreated{
		Title: "A title", Repository: "local", Resources: []string{"src/x"},
		// Branch deliberately omitted -- the audit's own fixture.
	}, time.Now())
	if err == nil {
		t.Fatal("expected an error for a missing branch")
	}
	if err.Error() != "branch required" {
		t.Fatalf("error = %q, want it to name exactly the missing field (branch required)", err.Error())
	}

	_, err = ValidateTransition(st, "owner", "task.create", "task-2", model.TaskCreated{}, time.Now())
	if err == nil {
		t.Fatal("expected an error when every field is missing")
	}
	if err.Error() != "title, repository, branch, resources required" {
		t.Fatalf("error = %q, want every missing field named", err.Error())
	}
}

// TestOversizedMessageBodyPointsAtDocumentsNotBodyFile: the 1200-character
// limit is enforced here, in the protocol, so it applies however the body
// arrived. The error used to say "use --body-file for longer content" --
// advice that can never work, since --body-file only avoids the shell's
// argument-length limits and its content lands on this same check. People
// followed it, hit the identical error, and were told the same thing again.
func TestOversizedMessageBodyPointsAtDocumentsNotBodyFile(t *testing.T) {
	st := model.State{Agents: map[string]model.Agent{
		"owner":     humanAgent("owner"),
		"recipient": {ID: "recipient", Status: "ACTIVE", Role: model.Role("MEMBER"), PrincipalType: model.PrincipalAgent},
	}}
	post := func(body string) error {
		_, err := ValidateTransition(st, "owner", "message.post", "msg-x",
			model.MessagePosted{Kind: "FYI", To: []string{"recipient"}, Subject: "s", Body: body}, time.Now())
		return err
	}
	if err := post(strings.Repeat("x", 1200)); err != nil {
		t.Fatalf("exactly 1200 characters is within the limit: %v", err)
	}
	err := post(strings.Repeat("x", 1201))
	if err == nil {
		t.Fatal("1201 characters must be rejected")
	}
	message := err.Error()
	if strings.Contains(message, "use --body-file for longer content") {
		t.Errorf("the error must not recommend --body-file as a way past the limit: %s", message)
	}
	for _, want := range []string{"1200", "1201", "document create"} {
		if !strings.Contains(message, want) {
			t.Errorf("the error should mention %q: %s", want, message)
		}
	}
}

// Restructure R4: removed (invocation.*, runtime.*, env.*) and retired
// (decision.*, message.resolve) event types can no longer be written.
func TestRemovedAndRetiredEventTypesAreRejected(t *testing.T) {
	st := model.State{Agents: map[string]model.Agent{"owner": humanAgent("owner")}}
	for _, typ := range []string{
		"invocation.request", "invocation.claim", "invocation.policy.update",
		"runtime.register", "runtime.heartbeat", "env.set", "env.delete",
		"decision.create", "decision.supersede", "message.resolve",
	} {
		_, err := ValidateTransition(st, "owner", typ, "x", struct{}{}, time.Now())
		if err == nil || !strings.Contains(err.Error(), "no longer supported") {
			t.Fatalf("%s: want 'no longer supported', got %v", typ, err)
		}
	}
}

// An agent orchestrator keeps governance that can be undone, but revoking is
// permanent, so revoking anyone else needs a human. A stolen agent key can
// then only suspend, which the owner reverses by activating again.
func TestAgentOrchestratorCannotRevokeButCanSuspendAPlainAgent(t *testing.T) {
	st := model.State{Agents: map[string]model.Agent{
		"owner":        {ID: "owner", Status: "ACTIVE", Role: model.RoleOwner, PrincipalType: model.PrincipalHuman},
		"agent-orch":   agentOrchestrator("agent-orch"),
		"codex-worker": {ID: "codex-worker", Status: "ACTIVE", Role: model.Role("IMPLEMENTER"), PrincipalType: model.PrincipalAgent},
	}}
	now := time.Now()
	if _, err := ValidateTransition(st, "agent-orch", "agent.revoke", "codex-worker", model.AgentRevoked{}, now); err == nil ||
		!strings.Contains(err.Error(), "human principal required to revoke") {
		t.Fatalf("agent orchestrator revoked another agent: %v", err)
	}
	if _, err := ValidateTransition(st, "agent-orch", "agent.suspend", "codex-worker", model.TaskStatus{}, now); err != nil {
		t.Fatalf("agent orchestrator could not suspend: %v", err)
	}
	if _, err := ValidateTransition(st, "agent-orch", "agent.revoke", "agent-orch", model.AgentRevoked{}, now); err != nil {
		t.Fatalf("agent orchestrator could not revoke itself: %v", err)
	}
	if _, err := ValidateTransition(st, "owner", "agent.revoke", "codex-worker", model.AgentRevoked{}, now); err != nil {
		t.Fatalf("owner could not revoke: %v", err)
	}
}
