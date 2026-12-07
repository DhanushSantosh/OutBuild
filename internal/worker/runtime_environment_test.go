//go:build !windows

package worker

import (
	"context"
	"os"
	"path/filepath"
	"testing"

	"github.com/DhanushSantosh/AgentComms/internal/model"
)

func TestCLIRuntimeExportsProjectAndAgentIdentity(t *testing.T) {
	dir := t.TempDir()
	child := filepath.Join(dir, "fixture")
	script := "#!/bin/sh\nprintf '%s/%s/%s' \"$AGENT_COMMS_PROJECT_ID\" \"$AGENT_COMMS_AGENT_ID\" \"$AGENT_COMMS_ACTOR\"\n"
	if err := os.WriteFile(child, []byte(script), 0o700); err != nil {
		t.Fatal(err)
	}
	t.Setenv("AGENT_COMMS_ACTOR", "owner")
	t.Setenv("AGENT_COMMS_AGENT_ID", "older-agent")
	t.Setenv("AGENT_COMMS_PROJECT_ID", "older-project")
	for name, adapter := range map[string]cliAdapter{"codex": codexAdapter{}, "claude": claudeAdapter{}} {
		t.Run(name, func(t *testing.T) {
			config := Config{ProjectID: "fixture-project", Actor: name + "-fixture", WorkDir: dir, Executable: child}
			result, err := runCLIAdapter(context.Background(), config, adapter, model.Invocation{})
			want := "fixture-project/" + config.Actor + "/" + config.Actor
			if err != nil || result != want {
				t.Fatalf("got %q and %v, want %q", result, err, want)
			}
		})
	}
}
