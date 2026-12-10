package service

import (
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/model"
)

type WorkspaceIdentity struct {
	Actor       string `json:"actor"`
	ProjectRoot string `json:"project_root"`
}

type WorkspaceAgent struct {
	DisplayName string `json:"display_name"`
	Status      string `json:"status"`
}

type WorkspaceTask struct {
	ID       string `json:"id"`
	Title    string `json:"title"`
	Status   string `json:"status"`
	Owner    string `json:"owner,omitempty"`
	Archived bool   `json:"archived"`
}

type WorkspaceApproval struct {
	ID     string `json:"id"`
	Action string `json:"action"`
	Tier   string `json:"tier"`
	Status string `json:"status"`
}

// WorkspaceSnapshot contains display data from a single authority read. Local
// profile inventory and mutation authorization stay with the calling surface.
type WorkspaceSnapshot struct {
	ActingAs    WorkspaceIdentity            `json:"acting_as"`
	Integrity   model.Integrity              `json:"integrity"`
	Agents      map[string]WorkspaceAgent    `json:"agents"`
	Tasks       map[string]WorkspaceTask     `json:"tasks"`
	Approvals   map[string]WorkspaceApproval `json:"approvals"`
	OpenActions map[string]model.OpenAction  `json:"open_actions"`
}

func (s *Service) Workspace(actor string) (WorkspaceSnapshot, error) {
	state, err := s.State()
	if err != nil {
		return WorkspaceSnapshot{}, err
	}
	view := WorkspaceSnapshot{
		ActingAs:    WorkspaceIdentity{Actor: actor, ProjectRoot: s.Store.Root},
		Integrity:   state.Integrity,
		Agents:      make(map[string]WorkspaceAgent, len(state.Agents)),
		Tasks:       make(map[string]WorkspaceTask),
		Approvals:   make(map[string]WorkspaceApproval),
		OpenActions: model.OpenActions(state, actor, time.Now().UTC()),
	}
	for id, agent := range state.Agents {
		view.Agents[id] = WorkspaceAgent{DisplayName: agent.DisplayName, Status: agent.Status}
	}
	for id, task := range state.Tasks {
		if task.Archived || task.Status == "COMPLETED" || task.Status == "CANCELLED" {
			continue
		}
		view.Tasks[id] = WorkspaceTask{ID: id, Title: task.Title, Status: task.Status, Owner: task.Owner}
	}
	for id, approval := range state.Approvals {
		if approval.Status == "PENDING" {
			view.Approvals[id] = WorkspaceApproval{ID: id, Action: approval.Action, Tier: approval.Tier, Status: approval.Status}
		}
	}
	return view, nil
}
