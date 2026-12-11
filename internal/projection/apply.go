package projection

import (
	"fmt"
	"sort"
	"strings"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/identity"
	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/DhanushSantosh/OutBuild/internal/protocol"
)

func ApplyEvent(s *model.State, e model.Event) error {
	// An event type this build does not recognize -- one removed in a
	// later schema (session.*, RFC 0028) or one written by a newer
	// version -- projects to nothing. The event stays in the immutable,
	// hash-verified log; it simply has no effect on derived state here.
	// Only ApplyEvent is lenient this way; DecodePayload itself stays
	// strict for callers that decode a type they expect to know.
	if !model.KnownEventType(e.Type) {
		return nil
	}
	// Snapshots written before RFC 0050 have no providers collection.
	if s.Providers == nil {
		s.Providers = map[string]model.Provider{}
	}
	// Snapshots written before RFC 0052 have no grants collection.
	if s.Grants == nil {
		s.Grants = map[string]model.Grant{}
	}
	v, x := model.DecodePayload(e.Type, e.Data)
	if x != nil {
		return x
	}
	switch p := v.(type) {
	case *model.AgentRegistered:
		s.Agents[e.EntityID] = model.Agent{ID: e.EntityID, DisplayName: p.DisplayName, Status: "PENDING", PrincipalType: p.PrincipalType, PublicKey: p.PublicKey, KeyFingerprint: identity.Fingerprint(p.PublicKey)}
	case *model.AgentGranted:
		grant := model.Grant{
			AgentID: e.EntityID, Role: p.Role, Scopes: p.Scopes, SecretHash: p.SecretHash,
			ExpiresAt: p.ExpiresAt, Status: model.GrantStatusIssued, IssuedBy: e.Actor,
		}
		stampClock(&grant.EntityClock, e)
		s.Grants[e.EntityID] = grant
	case *model.AgentGrantRevoked:
		if grant, ok := s.Grants[e.EntityID]; ok {
			grant.Status, grant.RevokedBy = model.GrantStatusRevoked, e.Actor
			stampClock(&grant.EntityClock, e)
			s.Grants[e.EntityID] = grant
		}
	case *model.AgentJoined:
		grant := s.Grants[e.EntityID]
		s.Agents[e.EntityID] = model.Agent{
			ID: e.EntityID, DisplayName: p.DisplayName, Status: "ACTIVE", PrincipalType: model.PrincipalAgent,
			PublicKey: p.PublicKey, KeyFingerprint: identity.Fingerprint(p.PublicKey),
			Role: grant.Role, Scopes: grant.Scopes,
		}
		grant.Status = model.GrantStatusUsed
		stampClock(&grant.EntityClock, e)
		s.Grants[e.EntityID] = grant
	case *model.AgentActivated:
		a := s.Agents[e.EntityID]
		a.Status = "ACTIVE"
		a.Role = p.Role
		a.Capabilities = p.Capabilities
		a.Scopes = p.Scopes
		s.Agents[e.EntityID] = a
		if p.Role == model.RoleOrchestrator {
			consumeOrchestratorGrantApproval(s, e.EntityID, e)
		}
	case *model.AgentRoleSwitched:
		// Only Role changes -- Capabilities and Scopes are untouched,
		// unlike AgentActivated. See RFC 0018.
		a := s.Agents[e.EntityID]
		a.Role = p.Role
		s.Agents[e.EntityID] = a
		if p.Role == model.RoleOrchestrator {
			// e.EntityID == e.Actor here always -- agent.switch-role is
			// self-service only (ValidateTransition rejects id != actor).
			consumeOrchestratorGrantApproval(s, e.EntityID, e)
		}
	case *model.AgentKeyRotated:
		a := s.Agents[e.EntityID]
		a.PublicKey = p.PublicKey
		a.KeyFingerprint = identity.Fingerprint(p.PublicKey)
		s.Agents[e.EntityID] = a
	case *model.AgentElevatedKeyRegistered:
		a := s.Agents[e.EntityID]
		a.ElevatedPublicKey = p.PublicKey
		a.ElevatedKeyFingerprint = identity.Fingerprint(p.PublicKey)
		s.Agents[e.EntityID] = a
	case *model.AgentRenamed:
		a := s.Agents[e.EntityID]
		a.DisplayName = p.DisplayName
		s.Agents[e.EntityID] = a
	case *model.AgentDeleted:
		delete(s.Agents, e.EntityID)
	case *model.TaskCreated:
		s.Tasks[e.EntityID] = model.Task{ID: e.EntityID, Title: p.Title, Summary: p.Summary, Status: "OPEN", Repository: p.Repository, Branch: p.Branch, Worktree: p.Worktree, Resources: p.Resources, ExternalRef: p.ExternalRef, Risk: defaultRisk(p.Risk)}
	case *model.TaskOffered:
		t := s.Tasks[e.EntityID]
		t.Status = "OFFERED"
		t.Offers = append(t.Offers, model.Offer{ID: e.ID, To: p.To, ExpiresAt: p.ExpiresAt, Status: "PENDING"})
		s.Tasks[e.EntityID] = t
	case *model.TaskClaimed:
		settings := model.EffectiveProjectSettings(s.ProjectSettings)
		staleGrace, _ := time.ParseDuration(settings.StaleGrace)
		t := s.Tasks[e.EntityID]
		t.Owner = e.Actor
		t.Status = "CLAIMED"
		t.HandoffTo, t.Reviewer = "", ""
		if e.Type == "task.take" {
			t.Status = "IN_PROGRESS"
		}
		t.LeaseUntil = p.LeaseUntil
		t.StaleUntil = p.LeaseUntil.Add(staleGrace)
		if p.Worktree != "" {
			t.Worktree = p.Worktree
		}
		for i := range t.Offers {
			if t.Offers[i].To == e.Actor && t.Offers[i].Status == "PENDING" {
				t.Offers[i].Status = "ACCEPTED"
			}
		}
		s.Tasks[e.EntityID] = t
	case *model.TaskRenewed:
		settings := model.EffectiveProjectSettings(s.ProjectSettings)
		staleGrace, _ := time.ParseDuration(settings.StaleGrace)
		t := s.Tasks[e.EntityID]
		t.LeaseUntil = p.LeaseUntil
		t.StaleUntil = p.LeaseUntil.Add(staleGrace)
		s.Tasks[e.EntityID] = t
	case *model.TaskHandoff:
		t := s.Tasks[e.EntityID]
		t.HandoffTo = p.To
		s.Tasks[e.EntityID] = t
	case *model.TaskStatus:
		if e.Type == "agent.suspend" {
			a := s.Agents[e.EntityID]
			a.Status = "SUSPENDED"
			s.Agents[e.EntityID] = a
			break
		}
		t := s.Tasks[e.EntityID]
		switch e.Type {
		case "task.start":
			t.Status = "IN_PROGRESS"
		case "task.block":
			t.Status = "BLOCKED"
		case "task.review":
			t.Status = "REVIEW"
			t.Reviewer = p.Reviewer
		case "task.release":
			t.Status = "OPEN"
			t.Owner, t.HandoffTo, t.Reviewer = "", "", ""
			t.LeaseUntil, t.StaleUntil = time.Time{}, time.Time{}
		case "task.complete":
			t.Status = "COMPLETED"
			z := e.Time
			t.CompletedAt = &z
		case "task.cancel":
			t.Status = "CANCELLED"
		case "task.handoff.accept":
			t.Owner = e.Actor
			t.HandoffTo = ""
		case "task.takeover":
			if p.ApprovalID != "" {
				if err := consumeNamedApprovedAction(s, p.ApprovalID, "task.takeover:"+e.EntityID, e); err != nil {
					return err
				}
			} else {
				// Events written before RFC 0037 lack approval_id. Preserve
				// their original sorted, action-only replay semantics.
				consumeApprovedAction(s, "task.takeover:"+e.EntityID, e)
			}
			settings := model.EffectiveProjectSettings(s.ProjectSettings)
			defaultLease, _ := time.ParseDuration(settings.DefaultLease)
			staleGrace, _ := time.ParseDuration(settings.StaleGrace)
			t.Owner = e.Actor
			t.Status = "CLAIMED"
			t.LeaseUntil = e.Time.Add(defaultLease)
			t.StaleUntil = t.LeaseUntil.Add(staleGrace)
		}
		s.Tasks[e.EntityID] = t
	case *model.MessagePosted:
		r := make([]model.RecipientState, len(p.To))
		for i, to := range p.To {
			r[i] = model.RecipientState{Principal: to, Status: initialRecipientStatus(p.Kind)}
		}
		status := "OPEN"
		if p.Kind == "FYI" {
			status = "DELIVERED"
		}
		s.Messages[e.EntityID] = model.Message{
			ID: e.EntityID, Kind: p.Kind, From: e.Actor, To: p.To, Subject: p.Subject,
			Body: p.Body, TaskID: p.TaskID, Status: status, Recipients: r,
			CreatedAt: e.Time, UpdatedAt: e.Time, CreatedSequence: e.Sequence, UpdatedSequence: e.Sequence,
		}
		if p.LeaseRenewedUntil != nil {
			task, exists := s.Tasks[p.TaskID]
			if !exists || task.Owner != e.Actor {
				return fmt.Errorf("message lease renewal does not match the task holder")
			}
			grace, _ := time.ParseDuration(model.EffectiveProjectSettings(s.ProjectSettings).StaleGrace)
			task.LeaseUntil = *p.LeaseRenewedUntil
			task.StaleUntil = p.LeaseRenewedUntil.Add(grace)
			stampClock(&task.EntityClock, e)
			s.Tasks[p.TaskID] = task
		}
	case *model.MessageResponse:
		m := s.Messages[e.EntityID]
		for i := range m.Recipients {
			if m.Recipients[i].Principal == e.Actor {
				z := e.Time
				m.Recipients[i].Status = p.Response
				m.Recipients[i].At = &z
			}
		}
		m.Status = messageStatus(m)
		m.UpdatedAt = e.Time
		m.UpdatedSequence = e.Sequence
		s.Messages[e.EntityID] = m
		if p.Response == "RESOLVED" && m.TaskID != "" {
			if t, ok := s.Tasks[m.TaskID]; ok && t.Status == "BLOCKED" {
				t.Status = "OPEN"
				stampClock(&t.EntityClock, e)
				s.Tasks[m.TaskID] = t
			}
		}
	case *model.AgentRevoked:
		if e.Type == "agent.revoke" {
			a := s.Agents[e.EntityID]
			a.Status = "REVOKED"
			s.Agents[e.EntityID] = a
		}
	case *model.ProjectSettingsUpdated:
		s.ProjectSettings = model.ProjectSettings{
			DefaultLease: p.DefaultLease, StaleGrace: p.StaleGrace,
			ActiveRetention: p.ActiveRetention, SummaryLimit: p.SummaryLimit,
			ArtifactLimitBytes: p.ArtifactLimitBytes, RequireReview: p.RequireReview,
			UpdatedBy: e.Actor, UpdatedAt: e.Time,
		}
	case *model.ApprovalRequested:
		s.Approvals[e.EntityID] = model.Approval{ID: e.EntityID, Tier: p.Tier, Action: p.Action, SubjectDigest: p.SubjectDigest, Subject: p.Subject, Reason: p.Reason, Status: "PENDING", Requester: e.Actor, Affected: p.Affected, ExpiresAt: p.ExpiresAt}
	case *model.ApprovalResponse:
		a := s.Approvals[e.EntityID]
		if e.Type == "approval.approve" {
			a.Status = "APPROVED"
		} else {
			a.Status = "REJECTED"
		}
		a.Approver = e.Actor
		s.Approvals[e.EntityID] = a
	case *model.DecisionPayload:
		// RFC 0029: `decision` is no longer its own type. Historical
		// decision.create / decision.supersede events in the immutable log
		// still project -- into a `decision`-tagged Document, the same
		// place `document create --decision` writes now.
		s.Documents[e.EntityID] = model.Document{
			ID: e.EntityID, Title: p.Title, Body: p.Statement, Tags: []string{"decision"},
			Status: "ACTIVE", Version: 1, Author: e.Actor, Supersedes: p.Supersedes,
		}
		if p.Supersedes != "" {
			d := s.Documents[p.Supersedes]
			d.Status = "SUPERSEDED"
			stampClock(&d.EntityClock, e)
			s.Documents[p.Supersedes] = d
		}
	case *model.ArtifactAdded:
		s.Artifacts[p.SHA256] = model.Artifact{SHA256: p.SHA256, Size: p.Size, Name: p.Name, MediaType: p.MediaType, Storage: p.Storage, CreatedAt: e.Time, CreatedSequence: e.Sequence}
	case *model.ArchiveRun:
		for _, id := range p.TaskIDs {
			t := s.Tasks[id]
			t.Archived = true
			stampClock(&t.EntityClock, e)
			s.Tasks[id] = t
		}
	case *model.DocumentPayload:
		switch e.Type {
		case "document.create":
			s.Documents[e.EntityID] = model.Document{ID: e.EntityID, Title: p.Title, Body: p.Body, Tags: p.Tags, Status: "ACTIVE", Version: 1, Author: e.Actor}
		case "document.update":
			d := s.Documents[e.EntityID]
			d.Title, d.Body, d.Tags = p.Title, p.Body, p.Tags
			d.Version++
			s.Documents[e.EntityID] = d
		case "document.edit":
			d := s.Documents[e.EntityID]
			if p.BodyEdit == nil {
				return fmt.Errorf("document.edit has no body edit")
			}
			body, err := model.ApplyDocumentBodyEdit(d, *p.BodyEdit)
			if err != nil {
				return err
			}
			d.Title, d.Body, d.Tags = p.Title, body, p.Tags
			d.Version++
			s.Documents[e.EntityID] = d
		case "document.patch":
			d := s.Documents[e.EntityID]
			if p.SectionPatch == nil {
				return fmt.Errorf("document.patch has no section patch")
			}
			body, err := model.PatchDocumentSection(d, *p.SectionPatch)
			if err != nil {
				return err
			}
			d.Body = body
			d.Version++
			s.Documents[e.EntityID] = d
		case "document.supersede":
			d := s.Documents[e.EntityID]
			d.Status = "SUPERSEDED"
			s.Documents[e.EntityID] = d
			if p.ReplacementID != "" {
				nd := s.Documents[p.ReplacementID]
				nd.Status = "ACTIVE"
				nd.Supersedes = e.EntityID
				stampClock(&nd.EntityClock, e)
				s.Documents[p.ReplacementID] = nd
			}
		}
	case *model.ProviderRegistered:
		// Registering a RETIRED name reactivates it and keeps its creation
		// clock; stampEntity below advances the update clock.
		provider := s.Providers[e.EntityID]
		provider.Name, provider.Status = e.EntityID, model.ProviderStatusActive
		provider.DisplayName, provider.Description = p.DisplayName, p.Description
		provider.AddedBy = e.Actor
		provider.RetiredBy, provider.RetireReason = "", ""
		s.Providers[e.EntityID] = provider
	case *model.ProviderRetired:
		if provider, ok := s.Providers[e.EntityID]; ok {
			provider.Status, provider.RetiredBy, provider.RetireReason = model.ProviderStatusRetired, e.Actor, p.Reason
			s.Providers[e.EntityID] = provider
		}
	}
	stampEntity(s, e)
	return nil
}

func stampClock(clock *model.EntityClock, e model.Event) {
	if clock.CreatedAt.IsZero() {
		clock.CreatedAt, clock.CreatedSequence = e.Time, e.Sequence
	}
	clock.UpdatedAt, clock.UpdatedSequence = e.Time, e.Sequence
}

func stampEntity(s *model.State, e model.Event) {
	switch {
	case strings.HasPrefix(e.Type, "agent."):
		if value, ok := s.Agents[e.EntityID]; ok {
			stampClock(&value.EntityClock, e)
			s.Agents[e.EntityID] = value
		}
	case strings.HasPrefix(e.Type, "task."):
		if value, ok := s.Tasks[e.EntityID]; ok {
			stampClock(&value.EntityClock, e)
			s.Tasks[e.EntityID] = value
		}
	case strings.HasPrefix(e.Type, "approval."):
		if value, ok := s.Approvals[e.EntityID]; ok {
			stampClock(&value.EntityClock, e)
			s.Approvals[e.EntityID] = value
		}
	case strings.HasPrefix(e.Type, "provider."):
		if value, ok := s.Providers[e.EntityID]; ok {
			stampClock(&value.EntityClock, e)
			s.Providers[e.EntityID] = value
		}
	case strings.HasPrefix(e.Type, "document.") || strings.HasPrefix(e.Type, "decision."):
		if value, ok := s.Documents[e.EntityID]; ok {
			stampClock(&value.EntityClock, e)
			s.Documents[e.EntityID] = value
		}
	}
}

// consumeOrchestratorGrantApproval marks the specific HUMAN-tier approval
// that authorized principalID's ORCHESTRATOR grant as CONSUMED, so it can
// never satisfy protocol.hasOrchestratorGrantApproval again -- the next
// attempt to grant that principal ORCHESTRATOR, whenever it happens,
// requires a brand new request-then-separately-approved approval. See RFC
// 0023. Mirrors that function's exact lookup (same conventional ID,
// derived the same way from principalID); ValidateTransition already
// required this approval to exist and be APPROVED for the AgentActivated/
// AgentRoleSwitched event applied here to have been produced at all, so it
// is guaranteed present.
func consumeOrchestratorGrantApproval(s *model.State, principalID string, e model.Event) {
	approvalID := protocol.OrchestratorGrantApprovalID(principalID)
	approval, exists := s.Approvals[approvalID]
	if !exists {
		return
	}
	approval.Status = "CONSUMED"
	stampClock(&approval.EntityClock, e)
	s.Approvals[approvalID] = approval
}

// consumeApprovedAction spends one approval that authorized a single event.
// RFC 0024: task.takeover:<taskID> approvals share hasApproval's unscoped,
// action-string-only match, and a task ID is long-lived across ownership
// changes, so one approved record could otherwise authorize every future
// takeover of that task. Sorting IDs before picking the first APPROVED match
// makes consumption deterministic when callers have independently requested
// and approved more than one record for the same action -- each approved
// record still authorizes exactly one event.
func consumeApprovedAction(s *model.State, action string, e model.Event) {
	ids := make([]string, 0)
	for id, approval := range s.Approvals {
		if approval.Action == action && approval.Status == "APPROVED" {
			ids = append(ids, id)
		}
	}
	if len(ids) == 0 {
		return
	}
	sort.Strings(ids)
	approval := s.Approvals[ids[0]]
	approval.Status = "CONSUMED"
	stampClock(&approval.EntityClock, e)
	s.Approvals[ids[0]] = approval
}

func consumeNamedApprovedAction(s *model.State, id, action string, e model.Event) error {
	approval, ok := s.Approvals[id]
	if !ok || approval.Action != action || approval.Status != "APPROVED" ||
		(approval.ExpiresAt != nil && !approval.ExpiresAt.After(e.Time)) {
		return fmt.Errorf("takeover approval %q is missing, expired, or not approved for %q", id, action)
	}
	approval.Status = "CONSUMED"
	stampClock(&approval.EntityClock, e)
	s.Approvals[id] = approval
	return nil
}

func defaultRisk(v string) string {
	if v == "" {
		return "ROUTINE"
	}
	return strings.ToUpper(v)
}
func initialRecipientStatus(kind string) string {
	if kind == "FYI" {
		return "DELIVERED"
	}
	return "PENDING"
}
func messageStatus(m model.Message) string {
	all := true
	anyReject := false
	for _, r := range m.Recipients {
		if r.Status == "REJECTED" {
			anyReject = true
		}
		if r.Status == "PENDING" {
			all = false
		}
	}
	if anyReject {
		return "REJECTED"
	}
	if all {
		return "SATISFIED"
	}
	return "OPEN"
}
