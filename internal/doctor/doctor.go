// Package doctor computes the health findings shown by `outbuild doctor`
// so the CLI command and the TUI's Audit & health panel share exactly one
// implementation rather than risking the two silently drifting apart.
package doctor

import (
	"context"
	"fmt"
	"strings"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/buildinfo"
	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/DhanushSantosh/OutBuild/internal/service"
	"github.com/DhanushSantosh/OutBuild/internal/store"
)

// Finding mirrors the shape `outbuild doctor --json` has always emitted,
// plus Fix: what `doctor --fix` would do about it, empty when nothing can be
// done automatically.
type Finding struct {
	Severity string `json:"severity"`
	Code     string `json:"code"`
	Message  string `json:"message"`
	Guidance string `json:"guidance"`
	Fix      string `json:"fix,omitempty"`
}

// Fixable reports whether `doctor --fix` can resolve this finding without a
// human decision.
func (f Finding) Fixable() bool { return f.Fix != "" }

// reconcileFix is the one remediation doctor performs: re-running the
// project lifecycle, which regenerates managed files and records the
// current toolkit against the project.
//
// Deliberately the only one. Every other finding needs something doctor
// must not decide on its own -- a stale lease needs an orchestrator to
// judge whether the work was abandoned, an elevated key needs a passphrase
// only the owner has, an invalid connector config needs a human to say what
// it should have said. Guessing at those would turn a diagnostic into a
// second incident.
const reconcileFix = "run the project lifecycle (same as `outbuild project upgrade`)"

// FixableCodes are the findings reconcileFix resolves. Kept as a set so the
// CLI, the TUI and the tests agree on one answer rather than each deciding
// for itself.
var FixableCodes = map[string]string{
	"MANAGED_BOOTSTRAP_MISSING":       reconcileFix,
	"AGENT_INSTRUCTIONS_MISSING":      reconcileFix,
	"BINARY_RUNTIME_VERSION_MISMATCH": reconcileFix,
	"RUNTIME_VERSION_UNKNOWN":         reconcileFix,
	"PROJECT_UPGRADE_AVAILABLE":       reconcileFix,
	"PROJECT_LIFECYCLE_INVALID":       reconcileFix,
}

// Findings computes every runtime/bootstrap/state finding doctor reports,
// except the project-lifecycle ones (PROJECT_LIFECYCLE_INVALID,
// PROJECT_UPGRADE_AVAILABLE) and RUNTIME_SCHEMA_MISMATCH: those need a
// binaryVersion/buildID pair the caller already resolves for its own
// purposes (installed binary version, buildinfo.ResolvedBuildID()), so
// callers append them after calling Findings rather than passing them
// through.
func Findings(ctx context.Context, svc *service.Service) ([]Finding, error) {
	cfg, e := svc.Store.Config()
	if e != nil {
		return nil, e
	}
	var findings []Finding
	add := func(severity, code, message, guidance string) {
		findings = append(findings, Finding{
			Severity: severity, Code: code, Message: message,
			Guidance: guidance, Fix: FixableCodes[code],
		})
	}
	if cfg.SchemaVersion != model.SchemaVersion {
		add("ERROR", "RUNTIME_SCHEMA_MISMATCH", fmt.Sprintf("binary expects schema %s but runtime is %s", model.SchemaVersion, cfg.SchemaVersion), "Use the OutBuild version that created this project or initialize a new project.")
	}
	if cfg.ToolkitVersion == "" {
		add("WARNING", "RUNTIME_VERSION_UNKNOWN", "runtime does not record the toolkit version that created it", "Use the OutBuild version that initialized this project.")
	} else if cfg.ToolkitVersion != buildinfo.Version {
		add("WARNING", "BINARY_RUNTIME_VERSION_MISMATCH", fmt.Sprintf("installed binary is %s but runtime was prepared by %s", buildinfo.Version, cfg.ToolkitVersion), "Install the intended release before normal work.")
	}
	if !svc.Store.ManagedBootstrapValid() {
		add("ERROR", "MANAGED_BOOTSTRAP_MISSING", fmt.Sprintf("project root %s does not match the configured authority mode", store.Bootstrap), "Restore the bootstrap for this project before normal work.")
	}
	if !svc.Store.InstructionsPresent() {
		add("ERROR", "AGENT_INSTRUCTIONS_MISSING", ".outbuild/AGENT_INSTRUCTIONS.md is missing or empty", "Restore the generated instructions with the matching OutBuild release.")
	}
	if cfg.SchemaVersion != model.SchemaVersion {
		return findings, nil
	}
	st, x := svc.State()
	if x != nil {
		return findings, nil
	}
	now := time.Now().UTC()
	for id, task := range st.Tasks {
		if !task.LeaseUntil.IsZero() && now.After(task.LeaseUntil) && task.Status != "COMPLETED" && task.Status != "CANCELLED" {
			add("WARNING", "STALE_LEASE", fmt.Sprintf("task %s lease expired at %s", id, task.LeaseUntil.Format(time.RFC3339)), "An orchestrator must review it; stale work is never reassigned automatically.")
		}
	}
	for id := range st.Agents {
		// RFC 0039 puts the provider in front of every agent ID, so a
		// placeholder identity now reads "claude-builder" rather than
		// "builder". Match on the part after the provider, or this warning
		// silently stops firing for exactly the names it exists to catch.
		suffix := id
		if provider, ok := model.RecognizedProviders(st).ProviderOf(id); ok {
			suffix = strings.TrimPrefix(strings.TrimPrefix(id, provider), "-")
		}
		if strings.EqualFold(suffix, "builder") || strings.Contains(strings.ToLower(id), "test") || strings.Contains(strings.ToLower(id), "smoke") {
			add("WARNING", "TEST_LIKE_RUNTIME", "runtime contains test-like agent identity "+id, "Verify every identity explicitly before activation.")
			break
		}
	}
	for id := range st.Tasks {
		if strings.EqualFold(id, "task-001") || strings.Contains(strings.ToLower(id), "test") || strings.Contains(strings.ToLower(id), "smoke") {
			add("WARNING", "TEST_LIKE_RUNTIME", "runtime contains test-like task "+id, "Verify or remove synthetic state through governed commands.")
			break
		}
	}
	taskTerminal := map[string]bool{"COMPLETED": true, "CANCELLED": true}
	for id, agent := range st.Agents {
		if agent.Status != "REVOKED" {
			continue
		}
		openTasks := 0
		for _, task := range st.Tasks {
			if task.Owner == id && !taskTerminal[task.Status] {
				openTasks++
			}
		}
		if openTasks > 0 {
			add("WARNING", "REVOKED_AGENT_HAS_OPEN_WORK",
				fmt.Sprintf("revoked agent %s still owns %d open task(s)", id, openTasks),
				"Use `task takeover` or `task handoff` to resolve this; revocation does not auto-reassign work.")
		}
	}
	// Persistent, not one-time: `init` offers to set this up interactively,
	// but a non-interactive init (scripts, CI, tests) always skips it, and a
	// human can always decline the prompt too. Without this check the gap it
	// leaves behind -- ORCHESTRATOR grants, HUMAN-tier approvals,
	// orchestrator/human revocation, and principal deletion all protected by
	// nothing more than ordinary credential possession -- has no way to
	// resurface later.
	if owner, ok := st.Agents[cfg.Owner]; ok && owner.PrincipalType == model.PrincipalHuman && owner.ElevatedPublicKey == "" {
		add("WARNING", "NO_ELEVATED_KEY",
			"owner "+cfg.Owner+" has no elevated key registered",
			"Run `outbuild agent elevate-key` -- without it, granting ORCHESTRATOR, approving a HUMAN-tier approval, revoking an orchestrator or human principal, and deleting a revoked principal are all protected only by ordinary credential possession, not a passphrase only you can supply.")
	}
	return findings, nil
}
