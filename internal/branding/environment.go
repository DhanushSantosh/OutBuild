package branding

import (
	"os"
	"strings"
)

// ApplyEnvironment accepts the OutBuild prefix at process entry points.
// Existing configuration readers continue to understand legacy installations.
func ApplyEnvironment() {
	for _, entry := range os.Environ() {
		key, value, ok := strings.Cut(entry, "=")
		if ok && strings.HasPrefix(key, "OUTBUILD_") {
			_ = os.Setenv("AGENT_COMMS_"+strings.TrimPrefix(key, "OUTBUILD_"), value)
		}
	}
}
