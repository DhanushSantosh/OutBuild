package model

import "time"

// HasLapsedLease marks a nonterminal claim that can be taken again. Honor
// the configured grace period recorded in the original signed claim.
func (t Task) HasLapsedLease(now time.Time) bool {
	if t.Owner == "" || t.Archived || t.Status == "COMPLETED" || t.Status == "CANCELLED" {
		return false
	}
	deadline := t.StaleUntil
	if deadline.IsZero() {
		deadline = t.LeaseUntil
	}
	return !deadline.IsZero() && !now.Before(deadline)
}
