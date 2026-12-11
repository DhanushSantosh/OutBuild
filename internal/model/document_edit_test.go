package model

import (
	"math/rand"
	"strings"
	"testing"
	"unicode/utf8"
)

// TestDocumentBodyEditReproducesEveryUpdate is R1 D7: whatever the change,
// applying the recorded edit to the base body gives exactly the new body,
// cuts fall on line boundaries, and the inserted text stays valid UTF-8.
func TestDocumentBodyEditReproducesEveryUpdate(t *testing.T) {
	random := rand.New(rand.NewSource(7))
	words := []string{"alpha", "beta", "gamma", "δέλτα", "😀", "", "## Heading", "- item"}
	line := func() string {
		var parts []string
		for i := random.Intn(6); i > 0; i-- {
			parts = append(parts, words[random.Intn(len(words))])
		}
		return strings.Join(parts, " ")
	}
	body := func(lines int) string {
		var out []string
		for i := 0; i < lines; i++ {
			out = append(out, line())
		}
		return strings.Join(out, "\n")
	}
	for trial := 0; trial < 3000; trial++ {
		current := body(random.Intn(60))
		lines := strings.Split(current, "\n")
		// Replace, insert or delete a random run of lines, sometimes twice.
		for edits := 1 + random.Intn(2); edits > 0; edits-- {
			at := random.Intn(len(lines) + 1)
			end := min(len(lines), at+random.Intn(4))
			replacement := strings.Split(body(random.Intn(4)), "\n")
			lines = append(append(append([]string{}, lines[:at]...), replacement...), lines[end:]...)
		}
		next := strings.Join(lines, "\n")
		if random.Intn(5) == 0 {
			next += "\n"
		}
		edit, _ := DiffDocumentBody(current, next, 3)
		got, err := ApplyDocumentBodyEdit(Document{Body: current, Version: 3}, edit)
		if err != nil || got != next {
			t.Fatalf("trial %d: edit %+v gave %q, %v; want %q from %q", trial, edit, got, err, next, current)
		}
		if !utf8.ValidString(edit.Insert) {
			t.Fatalf("trial %d: inserted text is not valid UTF-8: %q", trial, edit.Insert)
		}
		if edit.KeepPrefix > 0 && current[edit.KeepPrefix-1] != '\n' {
			t.Fatalf("trial %d: prefix cut is mid-line", trial)
		}
		if start := len(current) - edit.KeepSuffix; edit.KeepSuffix > 0 && start > 0 && current[start-1] != '\n' {
			t.Fatalf("trial %d: suffix cut is mid-line", trial)
		}
	}
}

func TestDocumentBodyEditIsOnlyUsedWhenItIsSmaller(t *testing.T) {
	large := strings.Repeat("unchanged line of the plan\n", 400)
	edit, smaller := DiffDocumentBody(large, large+"## 2026-12-11\nnew notes\n", 1)
	if !smaller || len(edit.Insert) > 64 {
		t.Fatalf("appending to a large body must be a small edit: %d bytes, smaller=%v", len(edit.Insert), smaller)
	}
	if _, smaller = DiffDocumentBody("short\n", "shorter\n", 1); smaller {
		t.Fatal("a small body stays a full update")
	}
	if _, smaller = DiffDocumentBody(large, strings.Repeat("rewritten\n", 900), 1); smaller {
		t.Fatal("a rewrite stays a full update")
	}
	for _, bad := range []DocumentBodyEdit{
		{BaseVersion: 2, ResultSHA256: edit.ResultSHA256},
		{BaseVersion: 1, KeepPrefix: len(large) + 1, ResultSHA256: edit.ResultSHA256},
		{BaseVersion: 1, Insert: "tampered", ResultSHA256: edit.ResultSHA256},
	} {
		if _, err := ApplyDocumentBodyEdit(Document{Body: large, Version: 1}, bad); err == nil {
			t.Fatalf("edit %+v must be refused", bad)
		}
	}
}

// JSON replaces invalid UTF-8, so such a body is never sent as an edit.
func TestDocumentBodyWithInvalidUTF8StaysAFullUpdate(t *testing.T) {
	large := strings.Repeat("an unchanged line\n", 300)
	if _, smaller := DiffDocumentBody(large, large+"bad byte \xff\n", 1); smaller {
		t.Fatal("a next body with invalid UTF-8 was sent as an edit")
	}
	if _, smaller := DiffDocumentBody(large+"\xfe\n", large+"\xfe\nmore\n", 1); smaller {
		t.Fatal("a current body with invalid UTF-8 was sent as an edit")
	}
}

// Counts whose sum overflows must be refused, not sliced (codex review of
// fca9945).
func TestDocumentEditRefusesOverflowingCounts(t *testing.T) {
	doc := Document{Version: 1, Body: "hello world"}
	const maxInt = int(^uint(0) >> 1)
	for _, edit := range []DocumentBodyEdit{
		{BaseVersion: 1, KeepPrefix: maxInt, KeepSuffix: maxInt},
		{BaseVersion: 1, KeepPrefix: 5, KeepSuffix: maxInt},
		{BaseVersion: 1, KeepPrefix: maxInt, KeepSuffix: 2},
		{BaseVersion: 1, KeepPrefix: 12, KeepSuffix: 0},
		{BaseVersion: 1, KeepPrefix: 6, KeepSuffix: 6},
		{BaseVersion: 1, KeepPrefix: -1, KeepSuffix: 0},
	} {
		func() {
			defer func() {
				if recovered := recover(); recovered != nil {
					t.Fatalf("%+v panicked: %v", edit, recovered)
				}
			}()
			if _, err := ApplyDocumentBodyEdit(doc, edit); err == nil {
				t.Fatalf("%+v was accepted", edit)
			}
		}()
	}
}
