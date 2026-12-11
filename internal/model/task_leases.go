package model

import "time"

// HasLapsedLease marks a nonterminal claim that can be taken again. Honor
// the configured grace period recorded in the original signed claim. A task
// in REVIEW is waiting on its reviewer, not its holder, so it never lapses:
// otherwise a slow review would drop it from the reviewer's queue and let
// anyone claim it, discarding the review.
func (t Task) HasLapsedLease(now time.Time) bool {
	if t.Owner == "" || t.Archived || t.Status == "COMPLETED" || t.Status == "CANCELLED" || t.Status == "REVIEW" {
		return false
	}
	deadline := t.StaleUntil
	if deadline.IsZero() {
		deadline = t.LeaseUntil
	}
	return !deadline.IsZero() && !now.Before(deadline)
}
