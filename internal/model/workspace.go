package model

import "time"

// OpenAction describes the current recipient's obligation. Aggregate message
// status can be different when a message has multiple recipients.
type OpenAction struct {
	Subject      string    `json:"subject"`
	From         string    `json:"from"`
	Status       string    `json:"status"`
	CreatedAt    time.Time `json:"created_at,omitzero"`
	AgeSeconds   int64     `json:"age_seconds"`
	LastActivity time.Time `json:"last_activity,omitzero"`
	TaskID       string    `json:"task_id,omitempty"`
	ExternalRef  string    `json:"external_ref,omitempty"`
}

func OpenActions(state State, actor string, now time.Time) map[string]OpenAction {
	actions := make(map[string]OpenAction)
	for id, message := range state.Messages {
		if message.Kind != "ACTION" {
			continue
		}
		for _, recipient := range message.Recipients {
			if recipient.Principal != actor || (recipient.Status != "PENDING" && recipient.Status != "ACCEPTED") {
				continue
			}
			action := OpenAction{
				Subject: message.Subject, From: message.From, Status: recipient.Status,
				TaskID: message.TaskID, ExternalRef: state.Tasks[message.TaskID].ExternalRef,
				CreatedAt: message.CreatedAt, LastActivity: message.CreatedAt,
			}
			if !message.CreatedAt.IsZero() {
				action.AgeSeconds = int64(max(0, now.Sub(message.CreatedAt)) / time.Second)
			}
			if recipient.At != nil {
				action.LastActivity = *recipient.At
			}
			actions[id] = action
			break
		}
	}
	return actions
}

// Attention describes the work that the current principal can act on.
type Attention struct {
	AssignedTasks    map[string]Task       `json:"assigned_tasks"`
	OfferedTasks     map[string]Task       `json:"offered_tasks"`
	ReviewTasks      map[string]Task       `json:"review_tasks"`
	ExpiredLeases    map[string]Task       `json:"expired_leases"`
	BlockedTasks     map[string]Task       `json:"blocked_tasks"`
	PendingApprovals map[string]Approval   `json:"pending_approvals"`
	OpenActions      map[string]OpenAction `json:"open_actions"`
	// Truncated counts, per section, the items a capped view left out.
	Truncated map[string]int `json:"truncated,omitempty"`
}

func AttentionFor(state State, actor string, now time.Time) Attention {
	result := Attention{
		AssignedTasks: map[string]Task{}, OfferedTasks: map[string]Task{},
		ReviewTasks: map[string]Task{}, ExpiredLeases: map[string]Task{},
		BlockedTasks: map[string]Task{}, PendingApprovals: map[string]Approval{},
		OpenActions: OpenActions(state, actor, now),
	}
	role := state.Agents[actor].Role
	operator := role == RoleOwner || role == RoleOrchestrator
	for id, task := range state.Tasks {
		if task.Archived || task.Status == "COMPLETED" || task.Status == "CANCELLED" {
			continue
		}
		if task.HasLapsedLease(now) {
			if operator || task.Owner == actor {
				result.ExpiredLeases[id] = task
			}
			continue
		}
		if task.Owner == actor || task.HandoffTo == actor {
			result.AssignedTasks[id] = task
		}
		if task.Status == "REVIEW" && task.Reviewer == actor {
			result.ReviewTasks[id] = task
		}
		if task.Status == "BLOCKED" && (operator || task.Owner == actor) {
			result.BlockedTasks[id] = task
		}
		for _, offer := range task.Offers {
			if offer.To == actor && offer.Status == "PENDING" && now.Before(offer.ExpiresAt) {
				result.OfferedTasks[id] = task
				break
			}
		}
	}
	for id, approval := range state.Approvals {
		if approval.Status == "PENDING" && (operator || approval.Requester == actor) {
			result.PendingApprovals[id] = approval
		}
	}
	return result
}
