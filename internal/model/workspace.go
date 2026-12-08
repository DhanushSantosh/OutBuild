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
