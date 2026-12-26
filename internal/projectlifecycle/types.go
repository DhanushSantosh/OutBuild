package projectlifecycle

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"time"
)

// This file is the pure types layer of internal/projectlifecycle: the
// declarations callers need to NAME lifecycle state, with no dependency on
// SQLite, the filesystem, or a running daemon. It carries no build
// constraint, so it is available on every platform including js/wasm --
// where the SQLite-backed inspection machinery in lifecycle.go cannot exist
// (modernc.org/libc has no js port, and a browser sandbox has no on-disk
// project databases to inspect in the first place).

const (
	// Personal V3 stores one projection row per entity. Cache V4 rebuilt
	// timestamps from signed history (RFC 0041).
	PersonalAuthoritySchemaVersion = 3
	ProjectionCacheSchemaVersion   = 4
	DraftStoreSchemaVersion        = 1
)

type ErrorCode string

const (
	CodeUpgradeRequired    ErrorCode = "UPGRADE_REQUIRED"
	CodeProjectTooNew      ErrorCode = "PROJECT_TOO_NEW"
	CodeUpgradeUnsupported ErrorCode = "UPGRADE_UNSUPPORTED"
	CodeUpgradeFailed      ErrorCode = "UPGRADE_FAILED"
	CodeUpgradePlanChanged ErrorCode = "UPGRADE_PLAN_CHANGED"
	CodeConflict           ErrorCode = "CONFLICT"
	CodeNotAProject        ErrorCode = "NOT_A_PROJECT"
)

type Error struct {
	Code    ErrorCode
	Message string
	// Details carries machine-readable facts about a partially-completed
	// operation that would otherwise only be inferable from Message's
	// prose. UX-14: `update apply` failing after the binary was already
	// replaced but before project reconciliation completed used to leave
	// "was the binary actually updated?" answerable only by parsing the
	// error string -- Details{"binary_updated": true, ...} lets a --json
	// caller check a real field instead.
	Details any
}

func (e *Error) Error() string { return e.Message }

type Action struct {
	Component string `json:"component"`
	From      string `json:"from"`
	To        string `json:"to"`
	Operation string `json:"operation"`
	Automatic bool   `json:"automatic"`
}

type Plan struct {
	ProjectRoot          string   `json:"project_root"`
	ProjectID            string   `json:"project_id"`
	CurrentBuildID       string   `json:"current_build_id,omitempty"`
	TargetBuildID        string   `json:"target_build_id"`
	Actions              []Action `json:"actions"`
	RequiresConfirmation bool     `json:"requires_confirmation"`
	Interrupted          bool     `json:"interrupted"`
}

// Digest identifies everything in the plan: the project, both builds and every
// action. Approving a digest approves that plan and no other (RFC 0054).
func (p Plan) Digest() string {
	raw, err := json.Marshal(p)
	if err != nil {
		return "" // Plan holds only strings, bools and slices of them.
	}
	sum := sha256.Sum256(raw)
	return hex.EncodeToString(sum[:])
}

type Result struct {
	Plan             Plan   `json:"plan"`
	Changed          bool   `json:"changed"`
	Resumed          bool   `json:"resumed"`
	BackupPath       string `json:"backup_path,omitempty"`
	DaemonStopped    bool   `json:"daemon_stopped"`
	CacheInvalidated bool   `json:"cache_invalidated"`
	Verified         bool   `json:"verified"`
}

type Options struct {
	Root     string
	Version  string
	BuildID  string
	Apply    bool
	Approved bool
	// PlanDigest, when set, is the only plan that may be applied, and approves
	// it. Any other pending plan is refused before anything changes.
	PlanDigest string
	Timeout    time.Duration
	StopDaemon bool
}
