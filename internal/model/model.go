package model

import (
	"encoding/json"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
)

const SchemaVersion = "2.2.0"

type Event struct {
	SchemaVersion  string                `json:"schema_version"`
	PayloadVersion int                   `json:"payload_version"`
	ID             string                `json:"id"`
	Sequence       uint64                `json:"sequence"`
	Time           time.Time             `json:"time"`
	Actor          string                `json:"actor"`
	Type           string                `json:"type"`
	EntityID       string                `json:"entity_id,omitempty"`
	Data           json.RawMessage       `json:"data,omitempty"`
	PreviousHash   string                `json:"previous_hash,omitempty"`
	Hash           string                `json:"hash"`
	Signature      string                `json:"signature"`
	KeyFingerprint string                `json:"key_fingerprint"`
	ServerReceipt  *controlplane.Receipt `json:"server_receipt,omitempty"`
	Consistency    string                `json:"consistency,omitempty"`
	Connectivity   string                `json:"connectivity,omitempty"`
}

// EntityClock is derived only from signed event time and sequence. The
// sequence preserves causal order when wall-clock timestamps tie or regress.
type EntityClock struct {
	CreatedAt       time.Time `json:"created_at,omitzero"`
	UpdatedAt       time.Time `json:"updated_at,omitzero"`
	CreatedSequence uint64    `json:"created_sequence,omitempty"`
	UpdatedSequence uint64    `json:"updated_sequence,omitempty"`
}

type Agent struct {
	EntityClock
	ID             string        `json:"id"`
	DisplayName    string        `json:"display_name"`
	Status         string        `json:"status"`
	Role           Role          `json:"role"`
	PrincipalType  PrincipalType `json:"principal_type"`
	PublicKey      string        `json:"public_key"`
	KeyFingerprint string        `json:"key_fingerprint"`
	Capabilities   []string      `json:"capabilities"`
	Scopes         []string      `json:"scopes"`
	// ElevatedPublicKey, when set, must sign the security-sensitive
	// transitions classified by internal/protocol.RequiresElevatedKey
	// instead of PublicKey. Registered self-service via agent.elevate-key;
	// empty means no elevated key exists yet and those transitions still
	// verify against PublicKey.
	ElevatedPublicKey      string `json:"elevated_public_key,omitempty"`
	ElevatedKeyFingerprint string `json:"elevated_key_fingerprint,omitempty"`
}
type Offer struct {
	ID        string    `json:"id"`
	To        string    `json:"to"`
	ExpiresAt time.Time `json:"expires_at"`
	Status    string    `json:"status"`
}
type Task struct {
	EntityClock
	ID          string     `json:"id"`
	Title       string     `json:"title"`
	Summary     string     `json:"summary,omitempty"`
	Status      string     `json:"status"`
	Owner       string     `json:"owner,omitempty"`
	Repository  string     `json:"repository"`
	Branch      string     `json:"branch"`
	Worktree    string     `json:"worktree,omitempty"`
	Resources   []string   `json:"resources"`
	ExternalRef string     `json:"external_ref,omitempty"`
	Risk        string     `json:"risk"`
	LeaseUntil  time.Time  `json:"lease_until,omitempty"`
	StaleUntil  time.Time  `json:"stale_until,omitempty"`
	HandoffTo   string     `json:"handoff_to,omitempty"`
	Reviewer    string     `json:"reviewer,omitempty"`
	Offers      []Offer    `json:"offers,omitempty"`
	CompletedAt *time.Time `json:"completed_at,omitempty"`
	Archived    bool       `json:"archived"`
}
type Message struct {
	ID              string           `json:"id"`
	Kind            string           `json:"kind"`
	From            string           `json:"from"`
	To              []string         `json:"to"`
	Subject         string           `json:"subject"`
	Body            string           `json:"body"`
	TaskID          string           `json:"task_id,omitempty"`
	Status          string           `json:"status"`
	Recipients      []RecipientState `json:"recipients"`
	CreatedAt       time.Time        `json:"created_at,omitzero"`
	UpdatedAt       time.Time        `json:"updated_at,omitzero"`
	CreatedSequence uint64           `json:"created_sequence,omitempty"`
	UpdatedSequence uint64           `json:"updated_sequence,omitempty"`
}
type Approval struct {
	EntityClock
	ID            string     `json:"id"`
	Tier          string     `json:"tier"`
	Action        string     `json:"action"`
	SubjectDigest string     `json:"subject_digest,omitempty"`
	Subject       string     `json:"subject,omitempty"`
	Reason        string     `json:"reason"`
	Status        string     `json:"status"`
	Requester     string     `json:"requester"`
	Affected      []string   `json:"affected,omitempty"`
	ExpiresAt     *time.Time `json:"expires_at,omitempty"`
	Approver      string     `json:"approver,omitempty"`
}
type Artifact struct {
	CreatedAt       time.Time `json:"created_at,omitzero"`
	CreatedSequence uint64    `json:"created_sequence,omitempty"`
	SHA256          string    `json:"sha256"`
	Size            int64     `json:"size"`
	Name            string    `json:"name"`
	MediaType       string    `json:"media_type"`
	Storage         string    `json:"storage"`
}
type Document struct {
	EntityClock
	ID         string   `json:"id"`
	Title      string   `json:"title"`
	Body       string   `json:"body"`
	Tags       []string `json:"tags,omitempty"`
	Status     string   `json:"status"`
	Version    int      `json:"version"`
	Author     string   `json:"author"`
	Supersedes string   `json:"supersedes,omitempty"`
}

// Provider is a project-registered agent provider (RFC 0050). The
// built-ins are not stored here; they are accepted by every project.
type Provider struct {
	EntityClock
	Name         string `json:"name"`
	DisplayName  string `json:"display_name,omitempty"`
	Description  string `json:"description,omitempty"`
	Status       string `json:"status"`
	AddedBy      string `json:"added_by"`
	RetiredBy    string `json:"retired_by,omitempty"`
	RetireReason string `json:"retire_reason,omitempty"`
}

// Grant is an owner-issued, single-use invitation for one agent ID to
// register and activate itself with a fixed role and scope (RFC 0052).
// Only the SHA-256 hash of its join secret is recorded.
type Grant struct {
	EntityClock
	AgentID    string    `json:"agent_id"`
	Role       Role      `json:"role"`
	Scopes     []string  `json:"scopes"`
	SecretHash string    `json:"secret_hash"`
	ExpiresAt  time.Time `json:"expires_at"`
	Status     string    `json:"status"`
	IssuedBy   string    `json:"issued_by"`
	RevokedBy  string    `json:"revoked_by,omitempty"`
}

// Grant statuses. An ISSUED grant past ExpiresAt is expired; nothing
// rewrites it.
const (
	GrantStatusIssued  = "ISSUED"
	GrantStatusUsed    = "USED"
	GrantStatusRevoked = "REVOKED"
)

// Usable reports whether g can still be redeemed at now.
func (g Grant) Usable(now time.Time) bool {
	return g.Status == GrantStatusIssued && now.Before(g.ExpiresAt)
}

type Integrity struct {
	Verified       bool   `json:"verified"`
	EventCount     int    `json:"event_count"`
	Head           string `json:"head,omitempty"`
	Remote         string `json:"remote,omitempty"`
	SyncState      string `json:"sync_state"`
	Consistency    string `json:"consistency,omitempty"`
	ServerSequence uint64 `json:"server_sequence,omitempty"`
	CacheSequence  uint64 `json:"cache_sequence,omitempty"`
	Connectivity   string `json:"connectivity,omitempty"`
}
type ProjectSettings struct {
	DefaultLease       string    `json:"default_lease"`
	StaleGrace         string    `json:"stale_grace"`
	ActiveRetention    string    `json:"active_retention"`
	SummaryLimit       int       `json:"summary_limit"`
	ArtifactLimitBytes int64     `json:"artifact_limit_bytes"`
	RequireReview      bool      `json:"require_review"`
	UpdatedBy          string    `json:"updated_by,omitempty"`
	UpdatedAt          time.Time `json:"updated_at,omitzero"`
}

func DefaultProjectSettings() ProjectSettings {
	return ProjectSettings{
		DefaultLease: "4h", StaleGrace: "1h", ActiveRetention: "168h",
		SummaryLimit: 1200, ArtifactLimitBytes: 5 * 1024 * 1024,
	}
}

func EffectiveProjectSettings(settings ProjectSettings) ProjectSettings {
	defaults := DefaultProjectSettings()
	if settings.DefaultLease == "" {
		settings.DefaultLease = defaults.DefaultLease
	}
	if settings.StaleGrace == "" {
		settings.StaleGrace = defaults.StaleGrace
	}
	if settings.ActiveRetention == "" {
		settings.ActiveRetention = defaults.ActiveRetention
	}
	if settings.SummaryLimit == 0 {
		settings.SummaryLimit = defaults.SummaryLimit
	}
	if settings.ArtifactLimitBytes == 0 {
		settings.ArtifactLimitBytes = defaults.ArtifactLimitBytes
	}
	return settings
}

type State struct {
	Agents          map[string]Agent    `json:"agents"`
	Tasks           map[string]Task     `json:"tasks"`
	Messages        map[string]Message  `json:"messages"`
	Approvals       map[string]Approval `json:"approvals"`
	Documents       map[string]Document `json:"documents"`
	Artifacts       map[string]Artifact `json:"artifacts"`
	Providers       map[string]Provider `json:"providers"`
	Grants          map[string]Grant    `json:"grants,omitempty"`
	ProjectSettings ProjectSettings     `json:"project_settings"`
	Integrity       Integrity           `json:"integrity"`
}

// EmptyState returns a State with every collection allocated and default
// project settings applied. Every authority backend and the projection
// cache start from this; keeping one constructor means a new State
// collection can never be silently left nil in one backend out of four.
func EmptyState() State {
	return State{
		Agents:          map[string]Agent{},
		Tasks:           map[string]Task{},
		Messages:        map[string]Message{},
		Approvals:       map[string]Approval{},
		Documents:       map[string]Document{},
		Artifacts:       map[string]Artifact{},
		Providers:       map[string]Provider{},
		Grants:          map[string]Grant{},
		ProjectSettings: DefaultProjectSettings(),
	}
}
