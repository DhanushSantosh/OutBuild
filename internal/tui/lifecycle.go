//go:build !js

package tui

import (
	"fmt"

	"github.com/DhanushSantosh/OutBuild/internal/projectlifecycle"
)

// lifecycleCompatibility renders the "Compatibility" line of the audit
// view's project-lifecycle summary from an inspected plan.
func lifecycleCompatibility(plan projectlifecycle.Plan) string {
	if len(plan.Actions) > 0 {
		return fmt.Sprintf("%d UPGRADE ACTION(S)", len(plan.Actions))
	}
	return "CURRENT"
}
