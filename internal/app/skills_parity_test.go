package app

import (
	"fmt"
	"io"
	"regexp"
	"sort"
	"strings"
	"testing"

	"github.com/DhanushSantosh/OutBuild/internal/onboarding"
	"github.com/DhanushSantosh/OutBuild/internal/skills"
	"github.com/spf13/cobra"
)

var placeholder = regexp.MustCompile(`<[^>]+>`)

// shellWords splits a command line the way a shell would for the simple
// quoting the skills use, after filling placeholders with a stand-in value.
func shellWords(line string) []string {
	line = placeholder.ReplaceAllString(line, "1")
	var words []string
	var current strings.Builder
	inWord, quote := false, rune(0)
	for _, r := range line {
		switch {
		case quote != 0 && r == quote:
			quote = 0
		case quote != 0:
			current.WriteRune(r)
		case r == '"' || r == '\'':
			quote, inWord = r, true
		case r == ' ':
			if inWord {
				words = append(words, current.String())
				current.Reset()
				inWord = false
			}
		default:
			current.WriteRune(r)
			inWord = true
		}
	}
	if inWord {
		words = append(words, current.String())
	}
	return words
}

// parseCommand finds line's command in the CLI tree and parses its flags,
// returning the command path.
func parseCommand(t *testing.T, root *cobra.Command, line string) (string, error) {
	t.Helper()
	words := shellWords(line)
	cmd, rest, err := root.Find(words)
	if err != nil {
		return "", err
	}
	if cmd == root {
		return "", errorf("%q names no command", line)
	}
	cmd.InitDefaultHelpFlag()
	if err = cmd.ParseFlags(rest); err != nil {
		return "", err
	}
	if args := cmd.Flags().Args(); cmd.Args != nil {
		if err = cmd.Args(cmd, args); err != nil {
			return "", err
		}
	}
	return strings.TrimPrefix(cmd.CommandPath(), "outbuild "), nil
}

type errorString string

func (e errorString) Error() string { return string(e) }
func errorf(format string, args ...any) error {
	return errorString(strings.TrimSpace(strings.ReplaceAll(fmt.Sprintf(format, args...), "\n", " ")))
}

// commandPaths parses every command in text and returns their paths.
func commandPaths(t *testing.T, source, text string) map[string]bool {
	t.Helper()
	paths := map[string]bool{}
	for _, line := range skills.Commands(text) {
		if strings.HasPrefix(line, "<") {
			continue // a pattern such as `outbuild <command> --json`
		}
		// A fresh tree per line: parsed flags persist on a command.
		root := (&cli{out: io.Discard, err: io.Discard}).root()
		path, err := parseCommand(t, root, line)
		if err != nil {
			t.Errorf("%s shows `outbuild %s`, which doesn't parse: %v", source, line, err)
			continue
		}
		paths[path] = true
	}
	return paths
}

// TestSkillsAndGuideTeachRealCommandsInParity is RFC 0053's parity check:
// every command the skills or the agent guide show exists and parses, and
// the guide covers every command the skills teach, and no other.
func TestSkillsAndGuideTeachRealCommandsInParity(t *testing.T) {
	all, err := skills.All()
	if err != nil {
		t.Fatal(err)
	}
	skillPaths := map[string]bool{}
	for _, skill := range all {
		for path := range commandPaths(t, "skill "+skill.Name, skill.Content) {
			skillPaths[path] = true
		}
	}
	guide, err := onboarding.Render(onboarding.StaticData(""))
	if err != nil {
		t.Fatal(err)
	}
	guidePaths := commandPaths(t, "the agent guide", guide)
	// The guide also points at commands for finding things out, which
	// aren't part of a skill's workflow.
	guideOnly := map[string]bool{"agent-instructions": true, "skill list": true, "skill show": true, "tui": true, "command-catalog": true, "agent list": true}
	var missing, extra []string
	for path := range skillPaths {
		if !guidePaths[path] {
			missing = append(missing, path)
		}
	}
	for path := range guidePaths {
		if !skillPaths[path] && !guideOnly[path] {
			extra = append(extra, path)
		}
	}
	sort.Strings(missing)
	sort.Strings(extra)
	if len(missing) > 0 || len(extra) > 0 {
		t.Fatalf("guide and skills are out of parity: skill commands missing from the guide %v; guide commands in no skill %v", missing, extra)
	}
	for _, skill := range all {
		if !strings.Contains(guide, "`"+skill.Name+"`") {
			t.Errorf("the guide doesn't name skill %s", skill.Name)
		}
	}
}
