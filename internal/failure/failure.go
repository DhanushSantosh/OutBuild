package failure

import (
	"errors"
	"strings"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/identity"
	"github.com/DhanushSantosh/OutBuild/internal/projectlifecycle"
)

const CodeExternal = "EXTERNAL"

// CodePassphraseRejected means an elevated key did not decrypt. Nothing was
// signed or sent, so the same action can safely be tried again (RFC 0054).
const CodePassphraseRejected = "PASSPHRASE_REJECTED"

// CodeElevatedKeyNotStored means a new elevated key was registered with the
// project but this machine cannot use it.
const CodeElevatedKeyNotStored = "ELEVATED_KEY_NOT_STORED"

// Code classifies err into one of this project's stable error codes. This
// is the one shared classifier CLI and MCP both use (internal/app/app.go's
// errorCode, internal/mcp/server.go's rpcFail) -- unwrapping
// *projectlifecycle.Error here, not per-interface, is what keeps
// UPGRADE_REQUIRED/PROJECT_TOO_NEW/UPGRADE_UNSUPPORTED/UPGRADE_FAILED
// reported identically over both transports instead of MCP falling back to
// a generic default the CLI doesn't.
func Code(err error) string {
	if errors.Is(err, identity.ErrIncorrectPassphrase) {
		return CodePassphraseRejected
	}
	if errors.Is(err, identity.ErrElevatedKeyNotStored) {
		return CodeElevatedKeyNotStored
	}
	var lifecycleError *projectlifecycle.Error
	if errors.As(err, &lifecycleError) {
		return string(lifecycleError.Code)
	}
	var controlError *controlplane.Error
	if errors.As(err, &controlError) {
		return string(controlError.Code)
	}
	message := strings.ToLower(err.Error())
	switch {
	case strings.Contains(message, "credential") ||
		strings.Contains(message, "active principal") ||
		strings.Contains(message, "role required") ||
		strings.Contains(message, "human principal"):
		return string(controlplane.CodeAuthorization)
	case strings.Contains(message, "signature") ||
		strings.Contains(message, "hash") ||
		strings.Contains(message, "chain"):
		return string(controlplane.CodeIntegrity)
	case strings.Contains(message, "remote"):
		return CodeExternal
	default:
		return string(controlplane.CodeValidation)
	}
}

// Details returns err's machine-readable partial-outcome facts, if any --
// currently only *projectlifecycle.Error carries them (see its own Details
// field comment). nil means there is nothing beyond Code/Message to report,
// which callers should treat as "omit," not "the operation had no partial
// state."
func Details(err error) any {
	var lifecycleError *projectlifecycle.Error
	if errors.As(err, &lifecycleError) {
		return lifecycleError.Details
	}
	return nil
}

func ExitStatus(err error) int {
	switch Code(err) {
	case string(controlplane.CodeValidation), string(projectlifecycle.CodeNotAProject):
		return 2
	case string(controlplane.CodeAuthorization), CodePassphraseRejected, CodeElevatedKeyNotStored:
		return 3
	case string(controlplane.CodeIntegrity):
		return 5
	case CodeExternal:
		return 7
	case string(controlplane.CodeOffline), string(controlplane.CodeUnavailable):
		return 8
	case string(projectlifecycle.CodeUpgradeRequired), string(projectlifecycle.CodeProjectTooNew), string(projectlifecycle.CodeUpgradeUnsupported):
		return 11
	case string(projectlifecycle.CodeUpgradeFailed):
		return 12
	case string(controlplane.CodeConflict), string(controlplane.CodeStalePrecondition):
		return 9
	case string(controlplane.CodeRateLimited):
		return 10
	default:
		return 1
	}
}
