//go:build js

package tui

import "github.com/DhanushSantosh/OutBuild/internal/projectlifecycle"

// lifecycleCompatibility reports the lifecycle plan as un-inspectable in a
// js/wasm build: project lifecycle inspection reads schema versions out of
// on-disk SQLite databases, which a browser sandbox does not have, so an
// empty action list is not a clean bill of health.
func lifecycleCompatibility(plan projectlifecycle.Plan) string {
	_ = plan
	return "UNAVAILABLE IN THIS BUILD"
}
