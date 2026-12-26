//go:build darwin || linux

package app

import (
	"bufio"
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"golang.org/x/sys/unix"
)

type promptRun struct {
	events   []promptEvent
	echoes   []bool
	terminal string
	stdout   string
	stderr   string
	err      error
}

func (r promptRun) kinds() string {
	var kinds []string
	for _, event := range r.events {
		if event.Event == "prompt" {
			kinds = append(kinds, event.Kind)
		} else {
			kinds = append(kinds, event.Event)
		}
	}
	return strings.Join(kinds, " ")
}

func (r promptRun) errorCode(t *testing.T) string {
	t.Helper()
	var envelope Envelope
	if err := json.Unmarshal([]byte(r.stderr), &envelope); err != nil || envelope.Error == nil {
		t.Fatalf("no error envelope: %v %q", err, r.stderr)
	}
	return envelope.Error.Code
}

// runWithPrompts runs one command the way the Mac app does: a private terminal
// on standard input, and one answer written after each prompt event.
func runWithPrompts(t *testing.T, args []string, answers ...string) promptRun {
	t.Helper()
	master, slave, err := openTerminalPair()
	if err != nil {
		t.Fatal(err)
	}
	defer master.Close()
	original := os.Stdin
	os.Stdin = slave
	defer func() { os.Stdin = original }()

	var result promptRun
	var seen bytes.Buffer
	read := make(chan struct{})
	go func() {
		defer close(read)
		reader := bufio.NewReader(master)
		for {
			line, readErr := reader.ReadString('\n')
			seen.WriteString(line)
			if readErr != nil {
				return
			}
			start := strings.IndexByte(line, promptRecordSeparator)
			var event promptEvent
			if start < 0 || json.Unmarshal([]byte(line[start+1:]), &event) != nil {
				continue
			}
			if event.Event == "end" {
				return
			}
			result.events = append(result.events, event)
			if event.Event != "prompt" {
				continue
			}
			settings, _ := unix.IoctlGetTermios(int(master.Fd()), getTermios)
			result.echoes = append(result.echoes, settings != nil && settings.Lflag&unix.ECHO != 0)
			answer := "\x04"
			if len(answers) > 0 {
				answer, answers = answers[0]+"\n", answers[1:]
			}
			_, _ = master.WriteString(answer)
		}
	}()
	var stdout, stderr bytes.Buffer
	result.err = Run(append([]string{"--json", "--prompt-protocol", "1"}, args...), &stdout, &stderr)
	_, _ = slave.WriteString("\x1e{\"event\":\"end\"}\n")
	select {
	case <-read:
	case <-time.After(10 * time.Second):
		t.Fatal("terminal reader did not finish")
	}
	_ = slave.Close()
	result.terminal, result.stdout, result.stderr = seen.String(), stdout.String(), stderr.String()
	for _, echo := range result.echoes {
		if echo {
			t.Fatal("a prompt was announced while the terminal still echoed")
		}
	}
	if result.stdout != "" && !json.Valid([]byte(result.stdout)) {
		t.Fatalf("standard output is not one JSON envelope: %q", result.stdout)
	}
	return result
}

func promptProject(t *testing.T) (string, func(...string) string) {
	t.Helper()
	project := t.TempDir()
	cleanupProjectDaemon(t, project)
	t.Setenv("OUTBUILD_CONFIG_DIR", filepath.Join(project, "user"))
	t.Setenv("OUTBUILD_CREDENTIAL_DIR", filepath.Join(project, "credentials"))
	run := func(args ...string) string {
		t.Helper()
		var stdout, stderr bytes.Buffer
		if err := Run(append(args, "--project", project, "--json"), &stdout, &stderr); err != nil {
			t.Fatalf("%v: %v\n%s", args, err, stderr.String())
		}
		return stdout.String()
	}
	run("init", "--non-interactive", "--owner", "owner", "--mode", "personal")
	return project, run
}

func TestPromptProtocolSignsWithTheElevatedKey(t *testing.T) {
	project, run := promptProject(t)
	const passphrase = `throwaway pä$$ "quoted" value`

	mismatch := runWithPrompts(t, []string{"agent", "elevate-key", "--project", project}, passphrase, "different")
	if mismatch.err == nil || mismatch.kinds() != "new_passphrase confirm_passphrase" {
		t.Fatalf("a mismatched passphrase must stop before sending: %v %q", mismatch.err, mismatch.kinds())
	}

	enrolled := runWithPrompts(t, []string{"agent", "elevate-key", "--project", project}, passphrase, passphrase)
	if enrolled.err != nil || enrolled.kinds() != "new_passphrase confirm_passphrase submitting" {
		t.Fatalf("enroll: %v %q %s", enrolled.err, enrolled.kinds(), enrolled.stderr)
	}
	// The Mac app compares these two when the result of a key setup was lost.
	var status struct {
		Result struct {
			Registered bool   `json:"registered"`
			Ready      bool   `json:"ready"`
			PublicKey  string `json:"public_key"`
		} `json:"result"`
	}
	if err := json.Unmarshal([]byte(run("agent", "elevate-key", "--check")), &status); err != nil {
		t.Fatal(err)
	}
	var history struct {
		Result struct {
			Items []struct {
				Event struct {
					Type    string `json:"type"`
					Payload struct {
						PublicKey string `json:"public_key"`
					} `json:"payload"`
				} `json:"event"`
			} `json:"items"`
		} `json:"result"`
	}
	if err := json.Unmarshal([]byte(run("history", "--all")), &history); err != nil {
		t.Fatal(err)
	}
	registered := ""
	for _, item := range history.Result.Items {
		if item.Event.Type == "agent.elevate-key" {
			registered = item.Event.Payload.PublicKey
		}
	}
	if !status.Result.Registered || !status.Result.Ready || registered == "" || status.Result.PublicKey != registered {
		t.Fatalf("status %+v does not match the registered key %q", status.Result, registered)
	}

	run("approval", "request", "--id", "release", "--action", "ship", "--tier", "HUMAN", "--reason", "test")
	approve := []string{"approval", "approve", "--id", "release", "--project", project}

	wrong := runWithPrompts(t, approve, "not the passphrase")
	if wrong.err == nil || wrong.kinds() != "passphrase" || wrong.errorCode(t) != "PASSPHRASE_REJECTED" {
		t.Fatalf("wrong passphrase: %v %q %s", wrong.err, wrong.kinds(), wrong.stderr)
	}

	approved := runWithPrompts(t, approve, passphrase)
	if approved.err != nil || approved.kinds() != "passphrase submitting" {
		t.Fatalf("approve: %v %q %s", approved.err, approved.kinds(), approved.stderr)
	}
	prompt, submitting := approved.events[0], approved.events[1]
	for _, event := range approved.events {
		if event.Version != 1 || event.ProjectID == "" || event.Actor != "owner" || event.Action != "approval.approve" || event.Target != "release" {
			t.Fatalf("event does not name what is being signed: %+v", event)
		}
	}
	if prompt.Step != 1 || submitting.IdempotencyKey == "" {
		t.Fatalf("unexpected events: %+v", approved.events)
	}
	if !strings.Contains(run("history", "--all"), submitting.IdempotencyKey) {
		t.Fatal("history must contain the idempotency key a lost result is looked up by")
	}
	for _, output := range []string{enrolled.terminal, enrolled.stdout, enrolled.stderr, approved.terminal, approved.stdout, approved.stderr} {
		if strings.Contains(output, "throwaway") {
			t.Fatal("the passphrase appeared in the output")
		}
	}

	replaced := runWithPrompts(t, []string{"agent", "elevate-key", "--project", project}, "second value", "second value", passphrase)
	if replaced.err != nil || replaced.kinds() != "new_passphrase confirm_passphrase passphrase submitting" {
		t.Fatalf("replace: %v %q %s", replaced.err, replaced.kinds(), replaced.stderr)
	}
}

func TestPromptProtocolAsksOnlyWhenTheActionNeedsIt(t *testing.T) {
	project, _ := promptProject(t)
	created := runWithPrompts(t, []string{"task", "create", "--id", "plain", "--title", "Plain", "--branch", "plain", "--resource", "plain", "--project", project})
	if created.err != nil || created.kinds() != "submitting" {
		t.Fatalf("an everyday action must not prompt: %v %q %s", created.err, created.kinds(), created.stderr)
	}
}

func TestPromptProtocolDeletesOnlyWhatWasConfirmed(t *testing.T) {
	project, _ := promptProject(t)
	enrolled := runWithPrompts(t, []string{"agent", "elevate-key", "--project", project}, "throwaway", "throwaway")
	if enrolled.err != nil {
		t.Fatal(enrolled.stderr)
	}
	remove := []string{"project", "delete", "--project", project}
	refused := runWithPrompts(t, remove, "another-folder")
	if refused.err == nil || refused.kinds() != "confirm_project_delete" {
		t.Fatalf("a wrong name must stop before the passphrase: %v %q", refused.err, refused.kinds())
	}
	deleted := runWithPrompts(t, remove, filepath.Base(project), "throwaway")
	if deleted.err != nil || deleted.kinds() != "confirm_project_delete passphrase submitting" {
		t.Fatalf("delete: %v %q %s", deleted.err, deleted.kinds(), deleted.stderr)
	}
	canonical, err := filepath.EvalSymlinks(project)
	if err != nil {
		t.Fatal(err)
	}
	shown := deleted.events[0]
	if shown.Path != canonical || shown.RuntimeMode != "personal" || shown.ProjectID == "" {
		t.Fatalf("confirmation does not describe the project: %+v", shown)
	}
	if !strings.Contains(deleted.stdout, `"runtime_removed":true`) {
		t.Fatalf("unexpected result: %s", deleted.stdout)
	}
}

func TestPromptProtocolRefusesUnsafeCallers(t *testing.T) {
	reader, writer, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	defer reader.Close()
	_, _ = writer.WriteString("passphrase\n")
	_ = writer.Close()
	original := os.Stdin
	os.Stdin = reader
	defer func() { os.Stdin = original }()
	for name, args := range map[string][]string{
		"requires a terminal": {"version", "--json", "--prompt-protocol", "1"},
		"is not supported":    {"version", "--json", "--prompt-protocol", "2"},
		"requires --json":     {"version", "--prompt-protocol", "1"},
	} {
		var stdout, stderr bytes.Buffer
		if err := Run(args, &stdout, &stderr); err == nil || !strings.Contains(stderr.String(), name) {
			t.Fatalf("%v: expected %q, got %v %s", args, name, err, stderr.String())
		}
	}
	for _, document := range CommandDocumentation() {
		for _, flag := range document.Flags {
			if flag.Name == "prompt-protocol" {
				t.Fatal("the prompt protocol flag must stay out of the public reference")
			}
		}
	}
}
