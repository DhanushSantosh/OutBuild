package doctor_test

import (
	"context"
	"testing"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/doctor"
	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/DhanushSantosh/OutBuild/internal/service"
	"github.com/DhanushSantosh/OutBuild/internal/testsupport"
)

func setup(t *testing.T) *service.Service {
	t.Helper()
	s, _ := testsupport.StartPersonalProject(t)
	return s
}

func must(t *testing.T, s *service.Service, actor, eventType, entityID string, payload any) {
	t.Helper()
	if _, e := s.Execute(actor, eventType, entityID, payload); e != nil {
		t.Fatalf("%s %s: %v", eventType, entityID, e)
	}
}

func activateAgent(t *testing.T, s *service.Service, id string) {
	t.Helper()
	if _, e := s.Register(id, id, model.PrincipalAgent); e != nil {
		t.Fatal(e)
	}
	must(t, s, "owner", "agent.activate", id, model.AgentActivated{
		Role: model.Role("MEMBER"), Scopes: []string{"src"},
	})
}

func findFinding(findings []doctor.Finding, code string) (doctor.Finding, bool) {
	for _, f := range findings {
		if f.Code == code {
			return f, true
		}
	}
	return doctor.Finding{}, false
}

func TestRevokedAgentHasOpenWork_WithTerminalTasksOnly(t *testing.T) {
	s := setup(t)
	activateAgent(t, s, "claude-alpha")

	// Create a task, offer to alpha, let alpha claim and complete it.
	must(t, s, "owner", "task.create", "task-1", model.TaskCreated{
		Title: "a task", Repository: "local", Branch: "main", Resources: []string{"src/a"},
	})
	must(t, s, "owner", "task.offer", "task-1", model.TaskOffered{
		To: "claude-alpha", ExpiresAt: time.Now().Add(time.Hour),
	})
	must(t, s, "claude-alpha", "task.claim", "task-1", model.TaskClaimed{})
	must(t, s, "claude-alpha", "task.start", "task-1", model.TaskStatus{})
	must(t, s, "claude-alpha", "task.complete", "task-1", model.TaskStatus{Summary: "done"})

	// Revoke alpha.
	must(t, s, "owner", "agent.revoke", "claude-alpha", model.AgentRevoked{Reason: "gone"})

	findings, err := doctor.Findings(context.Background(), s)
	if err != nil {
		t.Fatal(err)
	}
	if _, found := findFinding(findings, "REVOKED_AGENT_HAS_OPEN_WORK"); found {
		t.Fatal("REVOKED_AGENT_HAS_OPEN_WORK should not fire when all tasks are terminal")
	}
}

func TestRevokedAgentHasOpenWork_WithNonTerminalTask(t *testing.T) {
	s := setup(t)
	activateAgent(t, s, "claude-alpha")

	// Create a task, offer to alpha, let alpha claim it but don't complete.
	must(t, s, "owner", "task.create", "task-2", model.TaskCreated{
		Title: "open task", Repository: "local", Branch: "main", Resources: []string{"src/b"},
	})
	must(t, s, "owner", "task.offer", "task-2", model.TaskOffered{
		To: "claude-alpha", ExpiresAt: time.Now().Add(time.Hour),
	})
	must(t, s, "claude-alpha", "task.claim", "task-2", model.TaskClaimed{})
	must(t, s, "claude-alpha", "task.start", "task-2", model.TaskStatus{})

	// Revoke alpha while task is still in progress.
	must(t, s, "owner", "agent.revoke", "claude-alpha", model.AgentRevoked{Reason: "gone"})

	findings, err := doctor.Findings(context.Background(), s)
	if err != nil {
		t.Fatal(err)
	}
	if _, found := findFinding(findings, "REVOKED_AGENT_HAS_OPEN_WORK"); !found {
		t.Fatal("REVOKED_AGENT_HAS_OPEN_WORK should fire when revoked agent has open tasks")
	}
}

func TestRevokedAgentHasOpenWork_NoWorkAtAll(t *testing.T) {
	s := setup(t)
	activateAgent(t, s, "claude-alpha")

	// Revoke alpha immediately with no work at all.
	must(t, s, "owner", "agent.revoke", "claude-alpha", model.AgentRevoked{Reason: "gone"})

	findings, err := doctor.Findings(context.Background(), s)
	if err != nil {
		t.Fatal(err)
	}
	if _, found := findFinding(findings, "REVOKED_AGENT_HAS_OPEN_WORK"); found {
		t.Fatal("REVOKED_AGENT_HAS_OPEN_WORK should not fire when revoked agent has no work")
	}
}
