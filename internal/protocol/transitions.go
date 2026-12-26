package protocol

import (
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/model"
)

func overlap(a, b []string) bool {
	for _, x := range a {
		for _, y := range b {
			if x == y || x == "*" || y == "*" || strings.HasPrefix(x, y+"/") || strings.HasPrefix(y, x+"/") {
				return true
			}
		}
	}
	return false
}
func active(st model.State, actor string) (model.Agent, error) {
	a, ok := st.Agents[actor]
	if !ok || a.Status != "ACTIVE" {
		return a, errors.New("active principal required")
	}
	return a, nil
}
func elevated(typ string) bool {
	// env.set/env.delete write into the shared, append-only signed log with
	// no undo -- even an OBSERVER-role principal (intended read-only) could
	// otherwise write or delete arbitrary key/value data there. Owner-or-
	// orchestrator only, matching every other write with log-wide
	// consequences.
	return typ == "approval.approve" || typ == "approval.reject" || typ == "agent.activate" || typ == "agent.suspend" || typ == "agent.rotate-key" || typ == "agent.rename" || typ == "agent.revoke" || typ == "agent.delete" || typ == "project.settings.update" || typ == "env.set" || typ == "env.delete" ||
		// RFC 0050: widening which agent identities a project accepts is a
		// log-wide governance write, open to the owner or an active
		// orchestrator, human or agent.
		typ == "provider.register" || typ == "provider.retire" ||
		// RFC 0052: inviting or uninviting an agent.
		typ == "agent.grant" || typ == "agent.grant-revoke"
}

// TakeoverApprovalAction is the approval action that authorizes
// `task.takeover` of one task. Takeover matches approvals by this action
// alone; it does not read the approval's subject or digest.
func TakeoverApprovalAction(taskID string) string { return "task.takeover:" + taskID }

func eligibleActionApprovalID(st model.State, action string, now time.Time) (string, bool) {
	chosen := ""
	expired := false
	for id, approval := range st.Approvals {
		if approval.Action != action || approval.Status != "APPROVED" {
			continue
		}
		if approval.ExpiresAt != nil && !approval.ExpiresAt.After(now) {
			expired = true
			continue
		}
		if chosen == "" || id < chosen {
			chosen = id
		}
	}
	return chosen, expired
}

// ApprovalSubjectDigest returns the canonical digest that an approval must
// carry for a later transition. It includes the requester, transition type,
// entity ID, and submitted payload so an approval cannot be replayed for a
// different principal or operation.
func ApprovalSubjectJSON(actor, typ, id string, payload any) string {
	canonical, err := json.Marshal(struct {
		Actor   string `json:"actor"`
		Type    string `json:"type"`
		ID      string `json:"id"`
		Payload any    `json:"payload"`
	}{actor, typ, id, payload})
	if err != nil {
		return ""
	}
	return string(canonical)
}

func ApprovalSubjectDigestFromJSON(subject string) string {
	digest := sha256.Sum256([]byte(subject))
	return hex.EncodeToString(digest[:])
}

func ApprovalSubjectDigest(actor, typ, id string, payload any) string {
	return ApprovalSubjectDigestFromJSON(ApprovalSubjectJSON(actor, typ, id, payload))
}

func hasBoundApproval(st model.State, action, digest, requiredTier string, now time.Time) bool {
	for _, approval := range st.Approvals {
		if approval.Action == action && approval.Status == "APPROVED" && approval.SubjectDigest == digest && approval.ExpiresAt != nil && approval.ExpiresAt.After(now) && (requiredTier == "" || approval.Tier == requiredTier) {
			return true
		}
	}
	return false
}

// OrchestratorGrantApprovalAction is the approval.request Action string that
// must be APPROVED (tier HUMAN) before agent.activate may grant id the
// ORCHESTRATOR role. Exported so the CLI/MCP/TUI can point a caller at the
// exact command instead of duplicating the "agent.activate:"+id format.
func OrchestratorGrantApprovalAction(id string) string { return "agent.activate:" + id }

// OrchestratorGrantApprovalID is the approval.request --id for
// OrchestratorGrantApprovalAction(id)'s HUMAN-tier approval record -- the
// *only* ID hasOrchestratorGrantApproval will accept (see RFC 0023; before
// that RFC, approval IDs for this purpose were freely chosen by the caller
// and this was merely a suggestion for the "run this command" text in error
// messages and docs, so it was copy-pasteable as-is instead of silently
// omitting the required --id flag).
func OrchestratorGrantApprovalID(id string) string { return "grant-orchestrator-" + id }

// hasOrchestratorGrantApproval reports whether a HUMAN-tier approval
// specifically authorizing principalID's ORCHESTRATOR grant exists and is
// APPROVED. Looked up by the exact conventional ID
// (OrchestratorGrantApprovalID(principalID)), not scanned for by action
// string alone across every approval in state -- a different approval that
// happens to share the same action string (requested for an unrelated
// reason, or a stale leftover from a much earlier grant) can never
// substitute for it. See RFC 0023: this used to be hasApproval narrowed to
// HUMAN tier, action-string-matched against every approval in state, which
// meant any HUMAN-tier approval ever approved for this exact action --
// however long ago, however unrelated its original purpose -- permanently
// pre-authorized every future grant of the same role to the same
// principal, including a fully unattended one with no human anywhere in
// the loop at that later moment. internal/projection's apply() consumes
// (APPROVED -> CONSUMED) exactly the approval this function required to
// exist and be APPROVED, the moment it authorizes a grant, so it can never
// satisfy this check a second time.
func hasOrchestratorGrantApproval(st model.State, principalID string, now time.Time) bool {
	approval, exists := st.Approvals[OrchestratorGrantApprovalID(principalID)]
	return exists && approval.Tier == "HUMAN" && approval.Status == "APPROVED" &&
		approval.Action == OrchestratorGrantApprovalAction(principalID) &&
		(approval.ExpiresAt == nil || approval.ExpiresAt.After(now))
}

// canReplaceOrchestratorGrantApproval is the sole exception to
// approval IDs being immutable. RFC 0023 requires each later orchestrator
// grant to use a fresh approval, while also requiring the one conventional
// ID for that principal. Re-requesting that exact ID after its previous
// record reached CONSUMED, or expired while PENDING/APPROVED (RFC 0046),
// starts a new PENDING lifecycle; the event log retains the complete history.
// No unrelated or rejected approval can be replaced.
func canReplaceOrchestratorGrantApproval(id string, existing model.Approval, request model.ApprovalRequested, now time.Time) bool {
	expired := existing.ExpiresAt != nil && !existing.ExpiresAt.After(now)
	recoverable := existing.Status == "CONSUMED" ||
		(expired && (existing.Status == "PENDING" || existing.Status == "APPROVED"))
	if !recoverable || existing.Tier != "HUMAN" || request.Tier != "HUMAN" ||
		existing.Action != request.Action {
		return false
	}
	principalID, ok := strings.CutPrefix(request.Action, "agent.activate:")
	return ok && principalID != "" && id == OrchestratorGrantApprovalID(principalID)
}

// RequiresElevatedKey reports whether actor/typ/id/payload is one of the
// transitions that must be signed with the actor's passphrase-protected
// elevated key (internal/identity.ElevatedActor) rather than its everyday
// key, when one is registered (model.Agent.ElevatedPublicKey != ""). This is
// the single classification both the client-side signer
// (internal/service.Service) and every server-side verifier (personal and
// Postgres authority backends) call, so they can never disagree about which
// key a given transition needed. Only ever reads st.Approvals[id] and
// st.Agents[id] (the target, never the actor's own record) -- see the
// comment on scopedElevationState in internal/authority/postgres.go before
// adding a read of any other field, since that backend deliberately passes
// a minimal, targeted state rather than the full project state here.
func RequiresElevatedKey(st model.State, actor, typ, id string, payload any) bool {
	switch typ {
	case "agent.elevate-key":
		return true
	// RFC 0052 option B: every change to who is in the project, or to how
	// it is governed, is signed with the elevated key once the signer has
	// one. Acting on yourself (rotating your own key, revoking yourself) is
	// not an escalation and stays on the everyday key.
	case "agent.grant", "agent.grant-revoke", "agent.activate", "project.settings.update", "provider.register", "provider.retire":
		return true
	case "agent.suspend", "agent.rename", "agent.rotate-key", "agent.revoke":
		return id != actor
	case "agent.switch-role":
		switched, ok := payload.(model.AgentRoleSwitched)
		return ok && switched.Role == model.RoleOrchestrator
	case "approval.approve":
		return st.Approvals[id].Tier == "HUMAN"
	case "agent.delete":
		target, found := st.Agents[id]
		return found && target.Status == "REVOKED"
	default:
		return false
	}
}

// maxRoleLength bounds a custom role label -- generous enough for any
// real descriptive name ("Frontend-Architect", "Backend-Designer",
// "Tester"), short enough to keep it out of a signed event log and every
// table/list that renders it as an unbounded value. See RFC 0018.
// validateAgentID applies the provider rules (RFC 0039, RFC 0050) to a new
// AGENT principal ID.
func validateAgentID(st model.State, id string) error {
	providers := model.RegistrableProviders(st)
	if err := providers.ValidateAgentActorID(id); err != nil {
		// "gemini-main" names a provider the project lacks; a bare
		// name like "reviewer" keeps RFC 0039's suggestion instead.
		if name, _, hyphenated := strings.Cut(id, "-"); hyphenated && !providers.Has(name) && model.ValidateProviderName(name) == nil {
			if existing, ok := st.Providers[name]; ok && existing.Status == model.ProviderStatusRetired {
				return fmt.Errorf("%w: provider %q is retired; reactivate it with `outbuild provider add %s` before registering %q",
					model.ErrProviderNotRegistered, name, name, id)
			}
			return fmt.Errorf("%w: provider %q; register it with `outbuild provider add %s` (known providers: %s)",
				model.ErrProviderNotRegistered, name, name, strings.Join(providers.Names(), ", "))
		}
		return err
	}
	return nil
}

// maxGrantLifetime bounds how long an unused join grant stays redeemable.
const maxGrantLifetime = 24 * time.Hour

// validateGrantTransition checks RFC 0052's grant, revoke and join events.
// The owner-or-orchestrator rule for agent.grant and agent.grant-revoke is
// the shared elevated() check.
func validateGrantTransition(st model.State, actor, typ, id string, payload any, now time.Time) error {
	switch typ {
	case "agent.grant":
		grant, ok := payload.(model.AgentGranted)
		if !ok {
			return errors.New("invalid agent grant payload")
		}
		if _, exists := st.Agents[id]; exists {
			return fmt.Errorf("principal %q already exists; a grant is only for a new agent", id)
		}
		if err := validateAgentID(st, id); err != nil {
			return err
		}
		if existing, ok := st.Grants[id]; ok && existing.Usable(now) {
			return fmt.Errorf("%q already has an unused grant until %s; revoke it first with `outbuild agent grant --revoke --id %s`",
				id, existing.ExpiresAt.UTC().Format(time.RFC3339), id)
		}
		role := normalizeRole(grant.Role)
		if err := validateRoleValue(role); err != nil {
			return err
		}
		if role == model.RoleOwner || role == model.RoleOrchestrator {
			return fmt.Errorf("a grant can't confer the %s role; activate orchestrators with `outbuild agent activate`", role)
		}
		if len(grant.SecretHash) != 64 || strings.Trim(grant.SecretHash, "0123456789abcdef") != "" {
			return errors.New("grant secret hash must be a hex SHA-256")
		}
		if !grant.ExpiresAt.After(now) || grant.ExpiresAt.Sub(now) > maxGrantLifetime {
			return fmt.Errorf("a grant must expire within %s", maxGrantLifetime)
		}
	case "agent.grant-revoke":
		grant, ok := st.Grants[id]
		if !ok || grant.Status != model.GrantStatusIssued {
			return fmt.Errorf("no unused grant for %q", id)
		}
	case "agent.join":
		joined, ok := payload.(model.AgentJoined)
		if !ok || joined.PublicKey == "" {
			return errors.New("a join needs the agent's new public key")
		}
		if actor != id {
			return errors.New("an agent joins only as itself")
		}
		if _, exists := st.Agents[id]; exists {
			return errors.New("principal already exists")
		}
		grant, ok := st.Grants[id]
		if !ok || grant.Status != model.GrantStatusIssued {
			return fmt.Errorf("no unused grant for %q; ask the owner to run `outbuild agent grant --id %s`", id, id)
		}
		if !grant.Usable(now) {
			return fmt.Errorf("the grant for %q expired at %s; ask the owner for a new one", id, grant.ExpiresAt.UTC().Format(time.RFC3339))
		}
		sum := sha256.Sum256([]byte(joined.Secret))
		if subtle.ConstantTimeCompare([]byte(hex.EncodeToString(sum[:])), []byte(grant.SecretHash)) != 1 {
			return errors.New("the join token does not match this grant")
		}
		if err := validateAgentID(st, id); err != nil {
			return err
		}
	}
	return nil
}

const maxRoleLength = 64

// normalizeRole trims a role value and canonicalizes it to model.RoleOwner
// or model.RoleOrchestrator when it case-insensitively matches either, so
// a caller typing "orchestrator" reaches the same reserved value
// regardless of case. Any other role (a freeform custom label) keeps
// exactly the casing its owner chose -- "Frontend-Architect" stays
// "Frontend-Architect", never forced to any particular case. See RFC 0018.
func normalizeRole(r model.Role) model.Role {
	trimmed := strings.TrimSpace(string(r))
	switch strings.ToUpper(trimmed) {
	case string(model.RoleOwner):
		return model.RoleOwner
	case string(model.RoleOrchestrator):
		return model.RoleOrchestrator
	default:
		return model.Role(trimmed)
	}
}

// validateRoleValue rejects an empty or unreasonably long role -- called
// after normalizeRole, on both agent.activate and agent.switch-role. Does
// not reject OWNER itself: each caller enforces that separately, since the
// two transitions differ on whether OWNER is ever a legal target at all
// (agent.activate: never, outside the one bootstrap event this validator
// never even sees; agent.switch-role: never, full stop). See RFC 0018.
func validateRoleValue(r model.Role) error {
	if r == "" {
		return errors.New("a role is required")
	}
	if len(r) > maxRoleLength {
		return fmt.Errorf("role exceeds %d characters", maxRoleLength)
	}
	return nil
}

func scopeAllows(scopes, resources []string) bool {
	for _, resource := range resources {
		allowed := false
		for _, scope := range scopes {
			if scope == "*" || scope == resource || strings.HasPrefix(resource, scope+"/") {
				allowed = true
				break
			}
		}
		if !allowed {
			return false
		}
	}
	return true
}

func ValidateTransition(st model.State, actor, typ, id string, payload any, now time.Time) (any, error) {
	if actor == "" {
		return nil, errors.New("actor is required")
	}
	if !model.Writable(typ) {
		// Retired (decision.*, message.resolve) and removed (invocation.*,
		// runtime.*, env.*) types: their historical events still verify, and
		// retired ones still project, but no new command may write them.
		return nil, fmt.Errorf("event type %q is no longer supported", typ)
	}
	if typ == "agent.register" {
		registered, ok := payload.(model.AgentRegistered)
		if !ok {
			return nil, errors.New("invalid agent registration payload")
		}
		if id == "" || registered.PublicKey == "" ||
			(registered.PrincipalType != model.PrincipalHuman && registered.PrincipalType != model.PrincipalAgent) {
			return nil, errors.New("agent ID, public key, and valid principal type are required")
		}
		if _, exists := st.Agents[id]; exists {
			return nil, errors.New("principal already exists")
		}
		// RFC 0052: an unused grant reserves its ID for whoever holds the
		// token, so plain registration can't take it first.
		if grant, ok := st.Grants[id]; ok && grant.Usable(now) {
			return nil, fmt.Errorf("%q is reserved by an unused grant until %s; join with its token (`outbuild agent join`), or the owner withdraws it with `outbuild agent grant --revoke --id %s`",
				id, grant.ExpiresAt.UTC().Format(time.RFC3339), id)
		}
		// RFC 0039: an AGENT's actor ID names the runtime behind it, so
		// "which provider produced this event" is answerable from the
		// identity that appears in every event, table and log line. HUMAN
		// principals are exempt -- a person is not a provider.
		//
		// Enforced here rather than in the CLI because this validator is
		// shared by CLI, MCP, TUI and both authority backends. Replay is
		// unaffected: projection.ApplyEvent does not call this, so
		// principals registered before this rule keep projecting.
		//
		// RFC 0050: the accepted providers are the built-ins plus the
		// project's ACTIVE registered providers, derived from the same
		// signed state every authority holds.
		if registered.PrincipalType == model.PrincipalAgent {
			if err := validateAgentID(st, id); err != nil {
				return nil, err
			}
		}
	}
	if err := validateGrantTransition(st, actor, typ, id, payload, now); err != nil {
		return nil, err
	}
	if !model.SelfRegistration(typ) {
		a, x := active(st, actor)
		if x != nil {
			return nil, x
		}
		selfKeyRotation := typ == "agent.rotate-key" && id == actor
		selfRevoke := typ == "agent.revoke" && id == actor
		if elevated(typ) && !selfKeyRotation && !selfRevoke && a.Role != model.RoleOwner && a.Role != model.RoleOrchestrator {
			// Confirmed live as a real, genuinely confusing dead end without
			// this: this check is correct whenever it fires, but a bare
			// "owner or orchestrator role required" gives no way to tell
			// *why* -- the rejection looks identical whether the actor
			// genuinely lacks standing or (just as commonly, in practice) the
			// caller simply resolved to the wrong actor in the first place
			// (a stale `profile use`, a leftover OUTBUILD_ACTOR/
			// OUTBUILD_HOST_LABEL env var, or picking the wrong identity
			// from the TUI's actor switcher). Naming the resolved actor and
			// its actual current role turns that into a one-line diagnosis
			// instead of a silent puzzle -- this validator is the one shared
			// by CLI, MCP, TUI, and both authority backends, so the fix
			// reaches all of them from a single place.
			role := strings.ToLower(string(a.Role))
			if role == "" {
				role = "none"
			}
			return nil, fmt.Errorf(
				"owner or orchestrator role required (acting as %s, whose current role is %s -- run `outbuild profile current` at the CLI, or check the TUI's status rail, if this isn't who you meant to be)",
				actor, role,
			)
		}
		if typ == "approval.approve" {
			ap := st.Approvals[id]
			if ap.Tier == "HUMAN" && a.PrincipalType != model.PrincipalHuman {
				return nil, errors.New("human principal required for this approval")
			}
		}
	}
	if typ == "agent.activate" {
		target, ok := st.Agents[id]
		if !ok {
			return nil, errors.New("pending principal not found")
		}
		if target.Status == "REVOKED" {
			return nil, errors.New("cannot activate a revoked principal")
		}
		// The owner principal's role can never be changed, by anyone,
		// including another owner/orchestrator acting administratively --
		// symmetric with agent.suspend and agent.revoke's identical,
		// unconditional protection of an OWNER target elsewhere in this
		// function, and with agent.switch-role's own refusal to let the
		// owner switch itself away from OWNER. Confirmed live as a real
		// gap this general path left open: nothing previously stopped an
		// owner/orchestrator from re-activating the actual OWNER with a
		// different role, silently stripping every one of OWNER's
		// protections with a single ordinary call.
		if target.Role == model.RoleOwner {
			return nil, errors.New("the owner principal's role can never be changed")
		}
		activation, ok := payload.(model.AgentActivated)
		if !ok {
			return nil, errors.New("valid activation role is required")
		}
		activation.Role = normalizeRole(activation.Role)
		if e := validateRoleValue(activation.Role); e != nil {
			return nil, e
		}
		// OWNER is reachable only through the one special bootstrap event
		// (sequence == 1, handled entirely outside ValidateTransition by
		// internal/personalauthority/engine.go and
		// internal/authority/postgres.go) -- this general path never sees
		// that event at all, so rejecting OWNER here unconditionally closes
		// what was previously a silent, unintended gap: an owner or
		// orchestrator could mint an unintended second OWNER, with all of
		// OWNER's protections (immune to suspend/revoke, always elevated),
		// through an ordinary agent.activate call. See RFC 0018.
		if activation.Role == model.RoleOwner {
			return nil, errors.New("the OWNER role can only be assigned once, at project creation")
		}
		payload = activation
		// Granting the orchestrator role is a hard, human-only check on top
		// of the owner-or-orchestrator elevation already required above: an
		// existing orchestrator that is itself an AGENT principal (not a
		// human) must not be able to mint further orchestrators on its own.
		// Every orchestrator promotion requires a human in the loop, no
		// matter who initiates the call — this is checked here, the one
		// transition validator shared by every interface (CLI, MCP, TUI,
		// daemon) and both authority backends, not duplicated per-interface.
		if activation.Role == model.RoleOrchestrator && st.Agents[actor].PrincipalType != model.PrincipalHuman {
			return nil, errors.New("human principal required to grant the orchestrator role")
		}
		// The principal-type check above is defeated the moment an agent
		// operates over an unregistered, ambient-owner-fallback connection
		// (docs/agent-onboarding.md): the signing credential is genuinely
		// HUMAN by construction, so a fully autonomous agent session can
		// satisfy it without a human ever deciding anything in the moment.
		// Close that gap with a real two-step control: granting ORCHESTRATOR
		// additionally requires a pre-existing, separately-approved,
		// HUMAN-tier approval record for this exact grant. Anyone (including
		// an agent) may "apply" via `approval request --id <id> --tier HUMAN --action
		// agent.activate:<id>`, but the approval itself must be granted in a
		// distinct, later action — giving a human a real request to see and
		// manually approve (e.g. in the TUI) before the grant can proceed,
		// rather than a single self-contained command completing the whole
		// escalation unattended.
		if activation.Role == model.RoleOrchestrator && !hasOrchestratorGrantApproval(st, id, now) {
			return nil, fmt.Errorf("granting the orchestrator role to %s requires an approved, unexpired HUMAN-tier approval first (an expired approval must be re-requested): run `approval request --id %s --tier HUMAN --action %s`, then have a human approve it separately", id, OrchestratorGrantApprovalID(id), OrchestratorGrantApprovalAction(id))
		}
	}
	if typ == "agent.switch-role" {
		// Self-service only -- see RFC 0018. An owner or orchestrator
		// changing someone ELSE's role still goes through the unchanged
		// agent.activate path above; this transition never touches another
		// principal's standing, only the caller's own -- which is also why
		// it needs no owner/orchestrator elevation gate of its own (see
		// elevated()'s doc comment): its blast radius is already bounded to
		// exactly one principal, itself.
		if id != actor {
			return nil, errors.New("a role can only be switched for your own actor")
		}
		// OWNER is the one truly fixed identity in a project (see the
		// agent.activate block above) -- unreachable as a target here, and
		// also unreachable as a SOURCE: an owner using this self-service
		// path to switch itself away from OWNER would leave the project
		// with no owner at all, a strictly worse outcome than any of the
		// elevated, administrator-only paths this project already protects
		// OWNER from (agent.suspend, agent.revoke).
		if st.Agents[actor].Role == model.RoleOwner {
			return nil, errors.New("the owner principal cannot switch its own role")
		}
		switched, ok := payload.(model.AgentRoleSwitched)
		if !ok {
			return nil, errors.New("valid role is required")
		}
		switched.Role = normalizeRole(switched.Role)
		if e := validateRoleValue(switched.Role); e != nil {
			return nil, e
		}
		if switched.Role == model.RoleOwner {
			return nil, errors.New("the OWNER role can only be assigned once, at project creation")
		}
		// Switching to ORCHESTRATOR keeps the exact same two-step,
		// human-only control agent.activate already enforces for the same
		// target role -- see the comments on that block above. A principal
		// switching itself to ORCHESTRATOR must itself be a HUMAN principal
		// (an AGENT principal can never self-promote, symmetric with the
		// rule that only a human can grant the role to someone else), and a
		// pre-existing HUMAN-tier approval record for this exact grant must
		// already be APPROVED -- the same request-then-separately-approve
		// control, never weakened to "passphrase alone."
		if switched.Role == model.RoleOrchestrator {
			if st.Agents[actor].PrincipalType != model.PrincipalHuman {
				return nil, errors.New("human principal required to switch to the orchestrator role")
			}
			if !hasOrchestratorGrantApproval(st, actor, now) {
				return nil, fmt.Errorf("switching to the orchestrator role requires an approved, unexpired HUMAN-tier approval first (an expired approval must be re-requested): run `approval request --id %s --tier HUMAN --action %s`, then have a human approve it separately", OrchestratorGrantApprovalID(actor), OrchestratorGrantApprovalAction(actor))
			}
		}
		payload = switched
	}
	if typ == "agent.elevate-key" {
		// Self-service only: registering (or rotating, by re-registering) an
		// elevated key is never done on someone else's behalf, so this is
		// deliberately absent from elevated() -- no owner/orchestrator gate
		// applies, only the ordinary active-principal check already run
		// above. Restricted to HUMAN principals because it's meaningless
		// for an AGENT one: the transitions that actually consult
		// ElevatedPublicKey (RequiresElevatedKey) already independently
		// require the signing actor to be a HUMAN principal regardless of
		// which key it used, so an AGENT principal's elevated key could
		// never be reached anyway.
		if id != actor {
			return nil, errors.New("an elevated key can only be registered for your own actor")
		}
		if st.Agents[actor].PrincipalType != model.PrincipalHuman {
			return nil, errors.New("only a human principal may register an elevated key")
		}
		registered, ok := payload.(model.AgentElevatedKeyRegistered)
		if !ok || registered.PublicKey == "" {
			return nil, errors.New("a public key is required to register an elevated key")
		}
	}
	if typ == "agent.rotate-key" && id != actor {
		// Rotating a DIFFERENT principal's key is a full identity-hijack
		// primitive: the reducer (internal/projection/apply.go) applies
		// AgentKeyRotated.PublicKey to the target unconditionally, with no
		// proof the target consented to or controls the new key -- an
		// orchestrator could rotate the owner's key to one it holds and
		// permanently lock the real owner out, worse than revoke (which at
		// least leaves the record intact rather than replacing its identity
		// outright). No shipped interface (CLI, MCP, TUI) has ever exposed
		// id != actor here -- every caller already hard-codes self-rotation
		// -- so this closes a latent gap in the shared validator itself
		// rather than removing real functionality.
		return nil, errors.New("a key can only be rotated for your own actor")
	}
	if typ == "agent.rename" {
		target, ok := st.Agents[id]
		if !ok {
			return nil, errors.New("principal not found")
		}
		if target.Status == "REVOKED" {
			return nil, errors.New("cannot rename a revoked principal")
		}
		renamed, ok := payload.(model.AgentRenamed)
		if !ok || strings.TrimSpace(renamed.DisplayName) == "" {
			return nil, errors.New("display name is required")
		}
	}
	if typ == "agent.suspend" {
		target, ok := st.Agents[id]
		if !ok {
			return nil, errors.New("principal not found")
		}
		if target.Status == "REVOKED" {
			return nil, errors.New("cannot suspend a revoked principal")
		}
		// Suspension is temporary, unlike revocation, but an unprotected
		// owner-target is actually the more severe lockout: a suspended
		// principal fails active() (above) on every subsequent action,
		// including trying to reactivate itself -- if the owner is the
		// project's only human and gets suspended by a rogue
		// AGENT-principal orchestrator, there is no path back without
		// trusting some other principal to reactivate them. Mirrors
		// agent.revoke's protection below exactly, for the same reason.
		if target.Role == model.RoleOwner {
			return nil, errors.New("owner principal cannot be suspended")
		}
		if id != actor && (target.Role == model.RoleOrchestrator || target.PrincipalType == model.PrincipalHuman) &&
			st.Agents[actor].PrincipalType != model.PrincipalHuman {
			return nil, errors.New("human principal required to suspend an orchestrator or human principal")
		}
	}
	if typ == "agent.revoke" {
		target, ok := st.Agents[id]
		if !ok {
			return nil, errors.New("principal not found")
		}
		if target.Status == "REVOKED" {
			return nil, errors.New("principal is already revoked")
		}
		if target.Role == model.RoleOwner {
			return nil, errors.New("owner principal cannot be revoked")
		}
		// Revocation is permanent: a revoked principal can never be
		// activated again. Every agent's key sits in the same OS account,
		// so an agent key can be read by another process; an agent
		// orchestrator therefore keeps only governance that can be undone
		// (grant, activate, suspend, rename, approvals) and revoking anyone
		// else needs a human, whose elevated key signs it when registered.
		// Self-revocation (a principal voluntarily removing itself) is not
		// an escalation and always bypasses this.
		if id != actor && st.Agents[actor].PrincipalType != model.PrincipalHuman {
			return nil, errors.New("human principal required to revoke another principal; suspend the agent instead, which can be undone")
		}
	}
	if typ == "agent.delete" {
		target, ok := st.Agents[id]
		if !ok {
			return nil, errors.New("principal not found")
		}
		if target.Status != "REVOKED" {
			return nil, errors.New("principal must be revoked before deletion")
		}
		if st.Agents[actor].PrincipalType != model.PrincipalHuman {
			return nil, errors.New("human principal required to delete a principal")
		}
		deleted, ok := payload.(model.AgentDeleted)
		if !ok || strings.TrimSpace(deleted.Reason) == "" {
			return nil, errors.New("deletion reason is required")
		}
	}
	if typ == "project.settings.update" {
		// An AGENT-principal orchestrator could otherwise unilaterally
		// weaken project-wide safety settings (e.g. disabling RequireReview)
		// -- combined with task.create's self-declared, ungated Risk field,
		// that's enough for an orchestrator agent to label its own work
		// ROUTINE and then turn off the review requirement that would
		// otherwise have caught it. Not gated behind the elevated key (that
		// stays reserved for the narrow RequiresElevatedKey
		// classification), just a
		// human-principal requirement, matching the bar already set for
		// revoking/suspending an orchestrator or human principal.
		if st.Agents[actor].PrincipalType != model.PrincipalHuman {
			return nil, errors.New("human principal required to update project settings")
		}
		settings, ok := payload.(model.ProjectSettingsUpdated)
		if !ok {
			return nil, errors.New("invalid project settings payload")
		}
		lease, leaseErr := time.ParseDuration(settings.DefaultLease)
		grace, graceErr := time.ParseDuration(settings.StaleGrace)
		retention, retentionErr := time.ParseDuration(settings.ActiveRetention)
		if leaseErr != nil || lease < 15*time.Minute || lease > 24*time.Hour {
			return nil, errors.New("default lease must be between 15m and 24h")
		}
		if graceErr != nil || grace < 5*time.Minute || grace > 24*time.Hour {
			return nil, errors.New("stale grace must be between 5m and 24h")
		}
		if retentionErr != nil || retention < 24*time.Hour || retention > 8760*time.Hour {
			return nil, errors.New("active retention must be between 24h and 8760h")
		}
		if settings.SummaryLimit < 256 || settings.SummaryLimit > controlplane.MaxCommandBytes {
			return nil, fmt.Errorf("summary limit must be between 256 and %d", controlplane.MaxCommandBytes)
		}
		const minArtifactBytes = 1024
		if settings.ArtifactLimitBytes < minArtifactBytes || settings.ArtifactLimitBytes > controlplane.MaxDraftStorageBytes {
			return nil, fmt.Errorf("artifact limit must be between %d and %d bytes", minArtifactBytes, controlplane.MaxDraftStorageBytes)
		}
	}
	if strings.HasPrefix(typ, "task.") {
		t, exists := st.Tasks[id]
		if typ != "task.create" && !exists {
			return nil, errors.New("task not found")
		}
		switch p := payload.(type) {
		case model.TaskCreated:
			// UX-09: the CLI marks these required so an interactive `task
			// create` never reaches here missing one, but any other
			// caller (MCP, a script driving Execute directly) still can --
			// naming exactly which field(s) are missing, instead of one
			// combined message regardless of which single field was
			// actually omitted, is what a fixture missing only --branch
			// needs to fix its own call instead of guessing.
			var missing []string
			if p.Title == "" {
				missing = append(missing, "title")
			}
			if p.Repository == "" {
				missing = append(missing, "repository")
			}
			if p.Branch == "" {
				missing = append(missing, "branch")
			}
			if len(p.Resources) == 0 {
				missing = append(missing, "resources")
			}
			if len(missing) > 0 {
				return nil, fmt.Errorf("%s required", strings.Join(missing, ", "))
			}
			if exists {
				return nil, errors.New("task already exists")
			}
		case model.TaskClaimed:
			settings := model.EffectiveProjectSettings(st.ProjectSettings)
			defaultLease, _ := time.ParseDuration(settings.DefaultLease)
			a, _ := active(st, actor)
			if !t.HasLapsedLease(now) && (t.Owner != "" || (t.Status != "OPEN" && t.Status != "OFFERED")) {
				return nil, errors.New("task is no longer available to claim")
			}
			if !scopeAllows(a.Scopes, t.Resources) {
				return nil, errors.New("task resources exceed principal scopes")
			}
			for _, v := range st.Tasks {
				if v.ID != id && v.Owner != "" && !v.Archived && v.Status != "COMPLETED" && v.Status != "CANCELLED" && !v.HasLapsedLease(now) && overlap(t.Resources, v.Resources) {
					forward, forwardExpired := eligibleActionApprovalID(st, "shared-write:"+id+":"+v.ID, now)
					reverse, reverseExpired := eligibleActionApprovalID(st, "shared-write:"+v.ID+":"+id, now)
					if forward == "" && reverse == "" {
						// RFC 0037 item 5 asks the error to distinguish "no
						// approved record" from "all matching approvals have
						// expired". task.takeover already does; without this
						// shared-write reported only the bare overlap, so an
						// operator whose approval had just lapsed debugged the
						// overlap instead of requesting a fresh approval.
						if forwardExpired || reverseExpired {
							return nil, fmt.Errorf("write lease overlaps task %s and the shared-write approval has expired; request a fresh approval", v.ID)
						}
						return nil, fmt.Errorf("write lease overlaps task %s", v.ID)
					}
				}
			}
			p.LeaseUntil = now.Add(defaultLease)
			if t.Worktree != "" && p.Worktree == "" {
				p.Worktree = t.Worktree
			}
			if p.Worktree != "" {
				for _, v := range st.Tasks {
					if v.Worktree == "" || v.Owner == "" || v.Archived || v.Status == "COMPLETED" || v.Status == "CANCELLED" {
						continue
					}
					if v.Worktree == p.Worktree && v.Owner != actor && v.LeaseUntil.After(now) {
						return nil, fmt.Errorf("worktree %s is already leased by %s (task %s, expires %s)", p.Worktree, v.Owner, v.ID, v.LeaseUntil.Local().Format("15:04"))
					}
				}
			}
			payload = p
		case model.TaskRenewed:
			settings := model.EffectiveProjectSettings(st.ProjectSettings)
			defaultLease, _ := time.ParseDuration(settings.DefaultLease)
			if t.Owner != actor {
				return nil, errors.New("task owner required")
			}
			if strings.TrimSpace(p.Progress) == "" {
				return nil, errors.New("progress summary is required")
			}
			p.LeaseUntil = now.Add(defaultLease)
			payload = p
		case model.TaskHandoff:
			if t.Owner != actor {
				return nil, errors.New("task owner required")
			}
		case model.TaskStatus:
			allowedStatus := map[string]map[string]bool{
				"task.start":    {"CLAIMED": true, "BLOCKED": true},
				"task.block":    {"IN_PROGRESS": true},
				"task.review":   {"IN_PROGRESS": true},
				"task.release":  {"CLAIMED": true, "IN_PROGRESS": true, "BLOCKED": true, "REVIEW": true},
				"task.complete": {"IN_PROGRESS": true, "REVIEW": true},
				"task.cancel":   {"OPEN": true, "OFFERED": true, "CLAIMED": true, "IN_PROGRESS": true, "BLOCKED": true, "REVIEW": true},
			}
			if allowed, constrained := allowedStatus[typ]; constrained && !allowed[t.Status] {
				return nil, fmt.Errorf("%s is invalid while task is %s", typ, t.Status)
			}
			if typ == "task.takeover" {
				action := TakeoverApprovalAction(id)
				approvalID, expired := eligibleActionApprovalID(st, action, now)
				if approvalID == "" {
					// Name the exact action: a takeover only matches an
					// approval whose action is task.takeover:<task-id>. The
					// subject JSON and digest are not consulted here.
					if expired {
						return nil, fmt.Errorf("takeover approval has expired; request a fresh approval with a new ID: outbuild approval request --id <new-id> --action %s, then have an owner or orchestrator approve it (a human one if the approval is HUMAN tier)", action)
					}
					return nil, fmt.Errorf("approved takeover is required: no approved, unexpired approval has action %q; request one with outbuild approval request --action %s, then have an owner or orchestrator approve it (a human one if the approval is HUMAN tier)", action, action)
				}
				p.ApprovalID = approvalID
				payload = p
			} else if p.ApprovalID != "" {
				return nil, errors.New("approval_id is reserved for server-normalized task.takeover events")
			}
			principal := st.Agents[actor]
			// An elevated task (non-ROUTINE risk, or review required by the
			// project) may only be completed by an owner or orchestrator, so
			// naming a reviewer must not hand that decision to anyone else.
			elevated := t.Risk != "ROUTINE" || model.EffectiveProjectSettings(st.ProjectSettings).RequireReview
			if typ == "task.review" {
				reviewer, exists := st.Agents[p.Reviewer]
				if !exists || reviewer.Status != "ACTIVE" || p.Reviewer == actor || p.Reviewer == t.Owner {
					return nil, errors.New("an active reviewer other than the task holder is required")
				}
				if elevated && reviewer.Role != model.RoleOwner && reviewer.Role != model.RoleOrchestrator {
					return nil, errors.New("an elevated task needs an owner or orchestrator as its reviewer")
				}
			}
			if typ == "task.release" && actor != t.Owner && principal.Role != model.RoleOwner {
				return nil, errors.New("task owner or project owner required to release the lease")
			}
			if typ == "task.complete" && t.Status == "REVIEW" && t.Reviewer != "" {
				if actor != t.Reviewer && principal.Role != model.RoleOwner {
					return nil, errors.New("the named reviewer or project owner is required to complete this review")
				}
				if elevated && principal.Role != model.RoleOwner && principal.Role != model.RoleOrchestrator {
					return nil, errors.New("eligible reviewer required")
				}
				return payload, nil
			}
			settings := model.EffectiveProjectSettings(st.ProjectSettings)
			if typ == "task.complete" && (t.Risk != "ROUTINE" || settings.RequireReview) {
				if t.Status != "REVIEW" {
					return nil, errors.New("elevated task requires review before completion")
				}
				a, _ := active(st, actor)
				if a.Role != model.RoleOwner && a.Role != model.RoleOrchestrator {
					return nil, errors.New("eligible reviewer required")
				}
			}
			if typ == "task.handoff.accept" && t.HandoffTo != actor {
				return nil, errors.New("handoff target required")
			}
			if typ != "task.handoff.accept" && typ != "task.takeover" && t.Owner != "" && t.Owner != actor {
				a, _ := active(st, actor)
				if a.Role != model.RoleOwner && a.Role != model.RoleOrchestrator {
					return nil, errors.New("task owner or orchestrator required")
				}
			}
		}
	}
	if typ == "message.post" {
		p := payload.(model.MessagePosted)
		validKinds := []string{"FYI", "ACTION", "CONTRACT", "BLOCKER", "DECISION"}
		valid := make(map[string]bool, len(validKinds))
		for _, k := range validKinds {
			valid[k] = true
		}
		if !valid[p.Kind] || len(p.To) == 0 || p.Subject == "" {
			return nil, fmt.Errorf("valid kind (%s), recipient, and subject are required", strings.Join(validKinds, ", "))
		}
		if _, exists := st.Messages[id]; exists {
			return nil, errors.New("message already exists")
		}
		if len(p.To) > controlplane.MaxRecipients {
			return nil, fmt.Errorf("message recipients exceed %d", controlplane.MaxRecipients)
		}
		for _, recipient := range p.To {
			if principal, exists := st.Agents[recipient]; !exists || principal.Status != "ACTIVE" {
				return nil, fmt.Errorf("active message recipient %s is required", recipient)
			}
		}
		// The limit lives here, in the protocol, so it applies however the
		// body arrived -- including `message post --body-file`, which this
		// error used to recommend. That flag only avoids the shell's own
		// argument-length limits; it can never get past this check. The
		// only real path for longer content is a document, which messages
		// are meant to point at. MCP has no document tool, so the advice
		// names the CLI command rather than a tool an agent may not have.
		if len(p.Body) > 1200 {
			return nil, fmt.Errorf("message body exceeds 1200 characters (got %d); the limit applies however the body is supplied, including --body-file. Put longer content in a document (outbuild document create --body-file <path>) and reference its ID in the message", len(p.Body))
		}
		if p.Kind == "CONTRACT" {
			a, _ := active(st, actor)
			if a.Role != model.RoleOwner && a.Role != model.RoleOrchestrator && !hasBoundApproval(st, "contract:"+id, ApprovalSubjectDigest(actor, typ, id, p), "", now) {
				return nil, errors.New("approved contract publication is required")
			}
		}
		if p.LeaseRenewedUntil != nil {
			return nil, errors.New("lease_renewed_until is reserved for the authority")
		}
		if task, exists := st.Tasks[p.TaskID]; exists && task.Owner == actor &&
			!task.Archived && task.Status != "COMPLETED" && task.Status != "CANCELLED" &&
			!task.LeaseUntil.IsZero() && !task.HasLapsedLease(now) {
			duration, _ := time.ParseDuration(model.EffectiveProjectSettings(st.ProjectSettings).DefaultLease)
			if until := now.Add(duration); until.After(task.LeaseUntil) {
				p.LeaseRenewedUntil = &until
			}
		}
		payload = p
	}
	if typ == "message.ack" || typ == "message.reject" || typ == "message.complete" {
		m, ok := st.Messages[id]
		if !ok {
			return nil, errors.New("message not found")
		}
		found := false
		recipientStatus := ""
		for _, r := range m.Recipients {
			if r.Principal == actor {
				found = true
				recipientStatus = r.Status
			}
		}
		if !found {
			return nil, errors.New("message recipient required")
		}
		p := payload.(model.MessageResponse)
		switch typ {
		case "message.ack":
			if recipientStatus != "PENDING" {
				return nil, errors.New("pending message obligation is required")
			}
			if m.Kind == "ACTION" || m.Kind == "CONTRACT" {
				p.Response = "ACCEPTED"
			} else {
				p.Response = "ACKNOWLEDGED"
			}
		case "message.reject":
			if recipientStatus != "PENDING" && recipientStatus != "ACCEPTED" {
				return nil, errors.New("open message obligation is required")
			}
			p.Response = "REJECTED"
		case "message.complete":
			if m.Kind != "ACTION" {
				return nil, errors.New("only ACTION messages can complete")
			}
			if recipientStatus == "PENDING" {
				return nil, errors.New("acknowledge the pending ACTION message before completing it")
			}
			if recipientStatus != "ACCEPTED" {
				return nil, errors.New("accepted ACTION message is required")
			}
			p.Response = "COMPLETED"
		}
		payload = p
	}
	if strings.HasPrefix(typ, "document.") {
		p := payload.(model.DocumentPayload)
		if typ == "document.edit" {
			doc, exists := st.Documents[id]
			if p.BodyEdit == nil || !exists || doc.Status == "SUPERSEDED" {
				return nil, errors.New("only an existing, active document can receive a body edit")
			}
			if strings.TrimSpace(p.Title) == "" || p.Body != "" || p.SectionPatch != nil || p.ReplacementID != "" {
				return nil, errors.New("a body edit carries the title and tags, and only the change to the body")
			}
			if p.BodyEdit.BaseVersion != doc.Version {
				return nil, &controlplane.Error{Code: controlplane.CodeStalePrecondition,
					Message: fmt.Sprintf("document %q changed from version %d to %d; reload before updating", id, p.BodyEdit.BaseVersion, doc.Version)}
			}
			body, err := model.ApplyDocumentBodyEdit(doc, *p.BodyEdit)
			if err != nil {
				return nil, err
			}
			if strings.TrimSpace(body) == "" {
				return nil, errors.New("title and body are required")
			}
			return payload, nil
		}
		if typ == "document.patch" {
			doc, exists := st.Documents[id]
			if p.SectionPatch == nil || !exists || doc.Status == "SUPERSEDED" {
				return nil, errors.New("only an existing, active document can receive a section patch")
			}
			if p.Title != "" || p.Body != "" || len(p.Tags) > 0 || p.ReplacementID != "" {
				return nil, errors.New("a section patch cannot replace document metadata or the whole body")
			}
			if p.SectionPatch.BaseVersion < 1 || p.SectionPatch.BaseVersion != doc.Version {
				return nil, &controlplane.Error{Code: controlplane.CodeStalePrecondition,
					Message: fmt.Sprintf("document %q changed from version %d to %d; reload before updating", id, p.SectionPatch.BaseVersion, doc.Version)}
			}
			if _, err := model.PatchDocumentSection(doc, *p.SectionPatch); err != nil {
				return nil, err
			}
			return payload, nil
		}
		switch typ {
		case "document.create":
			if strings.TrimSpace(p.Title) == "" || strings.TrimSpace(p.Body) == "" {
				return nil, errors.New("title and body are required")
			}
			if _, exists := st.Documents[id]; exists {
				return nil, errors.New("document already exists")
			}
		case "document.update", "document.supersede":
			if _, exists := st.Documents[id]; !exists {
				return nil, errors.New("document not found")
			}
			if typ == "document.update" && (strings.TrimSpace(p.Title) == "" || strings.TrimSpace(p.Body) == "") {
				return nil, errors.New("title and body are required")
			}
			if typ == "document.supersede" {
				if p.ReplacementID == "" || p.ReplacementID == id {
					return nil, errors.New("a different replacement document is required")
				}
				if _, exists := st.Documents[p.ReplacementID]; !exists {
					return nil, errors.New("replacement document not found")
				}
			}
		}
	}
	if typ == "approval.request" {
		request, ok := payload.(model.ApprovalRequested)
		if !ok || (request.Tier != "ORCHESTRATOR" && request.Tier != "HUMAN") ||
			strings.TrimSpace(request.Action) == "" {
			return nil, errors.New("approval tier and action are required")
		}
		// A takeover approval is matched only by its action, which must
		// carry the task ID. A bare "task.takeover" (with the task named
		// in the subject instead) could be approved but never consumed.
		if action := strings.TrimSpace(request.Action); action == "task.takeover" || action == TakeoverApprovalAction("") {
			return nil, errors.New("a takeover approval names its task in the action: use --action task.takeover:<task-id>")
		}
		boundAction := strings.HasPrefix(request.Action, "contract:")
		if request.ExpiresAt != nil && !request.ExpiresAt.After(now) {
			return nil, errors.New("approval expiry must be in the future")
		}
		if boundAction && (request.Subject == "" || request.SubjectDigest == "" || request.SubjectDigest != ApprovalSubjectDigestFromJSON(request.Subject) || request.ExpiresAt == nil || !request.ExpiresAt.After(now)) {
			return nil, errors.New("contract approvals require a subject digest and future expiry")
		}
		if existing, exists := st.Approvals[id]; exists &&
			!canReplaceOrchestratorGrantApproval(id, existing, request, now) {
			return nil, errors.New("approval already exists")
		}
	}
	if typ == "approval.approve" || typ == "approval.reject" {
		approval, exists := st.Approvals[id]
		if !exists || approval.Status != "PENDING" {
			return nil, errors.New("pending approval is required")
		}
	}
	if typ == "provider.register" {
		registered, ok := payload.(model.ProviderRegistered)
		if !ok {
			return nil, errors.New("invalid provider registration payload")
		}
		if err := model.ValidateProviderName(id); err != nil {
			return nil, err
		}
		if err := model.ValidateProviderText("display name", registered.DisplayName, model.MaxProviderDisplayName); err != nil {
			return nil, err
		}
		if err := model.ValidateProviderText("description", registered.Description, model.MaxProviderDescription); err != nil {
			return nil, err
		}
		existing, exists := st.Providers[id]
		if exists && existing.Status == model.ProviderStatusActive {
			return nil, fmt.Errorf("provider %q is already registered", id)
		}
		// A brand-new name must not reinterpret any existing principal:
		// an ID equal to it, or starting with "<name>-", would suddenly
		// read as belonging to the new provider. Reactivating a RETIRED
		// provider skips this -- the agents it matches are its own.
		if !exists {
			for principal := range st.Agents {
				if principal == id || strings.HasPrefix(principal, id+"-") {
					return nil, fmt.Errorf("provider name %q collides with existing principal %q", id, principal)
				}
			}
		}
	}
	if typ == "provider.retire" {
		retired, ok := payload.(model.ProviderRetired)
		if !ok {
			return nil, errors.New("invalid provider retirement payload")
		}
		if model.IsBuiltInProvider(id) {
			return nil, fmt.Errorf("%q is a built-in provider and cannot be retired", id)
		}
		existing, exists := st.Providers[id]
		if !exists {
			return nil, fmt.Errorf("provider %q is not registered", id)
		}
		if existing.Status != model.ProviderStatusActive {
			return nil, fmt.Errorf("provider %q is already retired", id)
		}
		if strings.TrimSpace(retired.Reason) == "" {
			return nil, errors.New("retirement reason is required")
		}
		if err := model.ValidateProviderText("retirement reason", retired.Reason, model.MaxProviderRetireReason); err != nil {
			return nil, err
		}
	}
	return payload, nil
}
