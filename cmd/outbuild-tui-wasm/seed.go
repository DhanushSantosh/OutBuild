package main

import (
	"fmt"

	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/DhanushSantosh/OutBuild/internal/protocol"
	"github.com/DhanushSantosh/OutBuild/internal/service"
)

// The reviewer/developer/tester demo agents and the story they tell,
// reproduced through real service.Execute transition calls -- not
// hand-authored fixtures -- matching
// sites/landing/src/components/ControlRoomFrame.tsx's workforce/activity
// arrays. These are generic, role-descriptive identities (not a real
// project's actual agent names) deliberately, so nothing here reads as a
// canonical or reserved example id -- docs/site's own CLI examples use
// placeholder tokens for the same reason. Kept short on purpose:
// internal/tui/model.go's real workforce table truncates the AGENT column
// to 13 characters (see workforce()'s `truncate(name, 13)`), a genuine
// constraint any real user's agent ids are already subject to. Under RFC
// 0039 these ids carry their provider ("claude-reviewer"), which no longer
// fits that column. These are seeded with the id as their display name, so
// they render through the id path and middle-truncate -- "claude…viewer",
// "claude…eloper", distinct from each other. That is the point of eliding
// the middle rather than the tail: the "agent-"-prefixed forms first tried
// here end-truncated to "agent-develo…" mid-word, losing exactly the part
// that told two agents apart. Seed a distinct DisplayName if a future demo
// needs these rendered in full.
//
//   - reviewer (Release-Coordinator): requesting its own HUMAN-tier
//     ORCHESTRATOR approval -- left PENDING for a live visitor to approve or
//     reject.
//   - developer (Frontend-Architect): self-switched into its role and
//     holding a claimed task (test/auth).
//   - tester (Tester): registered and activated, with no work yet.
const (
	agentReviewer  = "claude-reviewer"
	agentDeveloper = "claude-developer"
	agentTester    = "claude-tester"

	authTaskID        = "task-auth-session"
	pendingApprovalID = "approval-orchestrator-reviewer"
	reviewMessageID   = "msg-reviewer-tester"
)

// seedDemoProject drives the reviewer/developer/tester story into s through
// real Execute/Register calls, in narrative order, and returns the first
// error encountered -- a broken seed should never silently produce a
// half-empty demo. Leaves one HUMAN-tier approval genuinely pending so a live visitor has something real to act on.
func seedDemoProject(s *service.Service) error {
	if err := seedAgents(s); err != nil {
		return fmt.Errorf("seed agents: %w", err)
	}
	if err := seedTaskHandoff(s); err != nil {
		return fmt.Errorf("seed task handoff: %w", err)
	}
	if err := seedActivityPrelude(s); err != nil {
		return fmt.Errorf("seed activity prelude: %w", err)
	}
	if err := seedPendingApproval(s); err != nil {
		return fmt.Errorf("seed pending approval: %w", err)
	}
	if err := seedMessage(s); err != nil {
		return fmt.Errorf("seed message: %w", err)
	}
	return nil
}

// seedAgents registers and activates reviewer, developer, and tester.
// developer is activated under a placeholder role here -- seedActivityPrelude
// switches it to its real "Frontend-Architect" label, mirroring
// ControlRoomFrame.tsx's activity seq 0142 (agent.switch-role).
func seedAgents(s *service.Service) error {
	if _, err := s.Register(agentReviewer, agentReviewer, model.PrincipalAgent); err != nil {
		return err
	}
	if _, err := s.Execute(demoOwner, "agent.activate", agentReviewer, model.AgentActivated{
		Role: model.Role("Release-Coordinator"), Capabilities: []string{"*"}, Scopes: []string{"*"},
	}); err != nil {
		return err
	}

	if _, err := s.Register(agentDeveloper, agentDeveloper, model.PrincipalAgent); err != nil {
		return err
	}
	if _, err := s.Execute(demoOwner, "agent.activate", agentDeveloper, model.AgentActivated{
		Role: model.Role("MEMBER"), Capabilities: []string{"*"}, Scopes: []string{"*"},
	}); err != nil {
		return err
	}

	if _, err := s.Register(agentTester, agentTester, model.PrincipalAgent); err != nil {
		return err
	}
	if _, err := s.Execute(demoOwner, "agent.activate", agentTester, model.AgentActivated{
		Role: model.Role("Tester"), Capabilities: []string{"*"}, Scopes: []string{"*"},
	}); err != nil {
		return err
	}
	return nil
}

// seedTaskHandoff creates the test/auth task and has developer claim it,
// matching the workforce table's "test/auth" current-work entry.
func seedTaskHandoff(s *service.Service) error {
	if _, err := s.Execute(demoOwner, "task.create", authTaskID, model.TaskCreated{
		Title: "test/auth", Repository: "outbuild-demo", Branch: "test/auth",
		Resources: []string{"auth"}, Risk: "ROUTINE",
	}); err != nil {
		return err
	}
	_, err := s.Execute(agentDeveloper, "task.claim", authTaskID, model.TaskClaimed{})
	return err
}

// seedActivityPrelude switches developer into its real "Frontend-Architect"
// label -- ControlRoomFrame.tsx's activity seq 0142 (agent.switch-role,
// actor "developer · OWNER").
func seedActivityPrelude(s *service.Service) error {
	_, err := s.Execute(agentDeveloper, "agent.switch-role", agentDeveloper, model.AgentRoleSwitched{
		Role: model.Role("Frontend-Architect"),
	})
	return err
}

// seedPendingApproval has reviewer request the exact HUMAN-tier approval
// protocol.OrchestratorGrantApprovalAction expects for its own ORCHESTRATOR
// grant, matching ControlRoomFrame.tsx's attention panel (REQUESTER
// reviewer, ACTION agent.activate:reviewer, ROLE ORCHESTRATOR, REASON
// "Coordinate the auth-session release"). Left PENDING -- approval.approve
// is never called here, so a live visitor has a real decision to make.
func seedPendingApproval(s *service.Service) error {
	_, err := s.Execute(agentReviewer, "approval.request", pendingApprovalID, model.ApprovalRequested{
		Tier: "HUMAN", Action: protocol.OrchestratorGrantApprovalAction(agentReviewer),
		Reason: "Coordinate the auth-session release",
	})
	return err
}

// seedMessage posts reviewer's FYI to tester, the real-transition
// equivalent of ControlRoomFrame.tsx's activity seq 0148 ("reviewer →
// tester") -- there is no "message.deliver" transition type in this
// codebase; message.post is the real primitive a delivered message is built
// from.
func seedMessage(s *service.Service) error {
	_, err := s.Execute(agentReviewer, "message.post", reviewMessageID, model.MessagePosted{
		Kind: "FYI", To: []string{agentTester}, Subject: "Auth/session release coordination",
		Body: "Flagging the auth/session release for your visibility once you're back online.",
	})
	return err
}
