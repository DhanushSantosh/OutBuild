//go:build darwin && cgo

package identity

import (
	"context"
	"os/exec"
	"path/filepath"
	"testing"
	"time"
)

func TestKeychainBlocksSilentReadsAndDetectsReadableItems(t *testing.T) {
	ctx, cancel := context.WithTimeout(t.Context(), 30*time.Second)
	defer cancel()
	dir := t.TempDir()
	probe := filepath.Join(dir, "probe")
	for _, cmd := range []*exec.Cmd{
		exec.CommandContext(ctx, "xcrun", "clang", "-Wno-deprecated-declarations", "testdata/keychain.c", "-framework", "Security", "-framework", "CoreFoundation", "-o", probe),
		exec.CommandContext(ctx, probe, filepath.Join(dir, "disposable.keychain")),
	} {
		if output, err := cmd.CombinedOutput(); err != nil {
			t.Fatalf("%s: %v: %s", cmd.Path, err, output)
		}
	}
}
