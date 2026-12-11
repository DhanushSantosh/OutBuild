package model

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"strings"
	"unicode/utf8"
)

// DocumentBodyEdit records a whole-body document update as the change it
// makes (R1 D7): the current body's first KeepPrefix and last KeepSuffix
// bytes are kept and Insert replaces what lies between. Both cut points are
// on line boundaries. ResultSHA256 is the new body's hash, so a replay that
// produces anything else fails loudly instead of diverging.
type DocumentBodyEdit struct {
	BaseVersion  int    `json:"base_version"`
	KeepPrefix   int    `json:"keep_prefix"`
	KeepSuffix   int    `json:"keep_suffix"`
	Insert       string `json:"insert"`
	ResultSHA256 string `json:"result_sha256"`
}

// MinEditedBodyBytes is the smallest body sent as an edit. Below it the
// full body is as cheap as an edit and stays an ordinary document.update.
const MinEditedBodyBytes = 2048

// DiffDocumentBody describes the change from current to next as one edit:
// the unchanged lines before the first change and after the last are kept.
// ok is false when the edit would not be meaningfully smaller than next.
func DiffDocumentBody(current, next string, baseVersion int) (DocumentBodyEdit, bool) {
	// Signed payloads are JSON, which replaces invalid UTF-8. An edit of
	// such a body could not reproduce its hash, so send the full body.
	if !utf8.ValidString(current) || !utf8.ValidString(next) {
		return DocumentBodyEdit{}, false
	}
	prefix := 0
	for prefix < len(current) && prefix < len(next) && current[prefix] == next[prefix] {
		prefix++
	}
	// Back up to the start of the line, so the cut is on a line boundary.
	prefix = strings.LastIndexByte(current[:prefix], '\n') + 1
	suffix := 0
	for suffix < len(current)-prefix && suffix < len(next)-prefix &&
		current[len(current)-1-suffix] == next[len(next)-1-suffix] {
		suffix++
	}
	// Keep only whole trailing lines: unless the kept tail already starts a
	// line, move its start past the next newline.
	if start := len(current) - suffix; suffix > 0 && start > 0 && current[start-1] != '\n' {
		if cut := strings.IndexByte(current[start:], '\n'); cut >= 0 {
			suffix -= cut + 1
		} else {
			suffix = 0
		}
	}
	edit := DocumentBodyEdit{
		BaseVersion: baseVersion, KeepPrefix: prefix, KeepSuffix: suffix,
		Insert:       next[prefix : len(next)-suffix],
		ResultSHA256: bodyHash(next),
	}
	return edit, len(next) >= MinEditedBodyBytes && len(edit.Insert)*2 < len(next)
}

// ApplyDocumentBodyEdit returns the body edit produces from doc.
func ApplyDocumentBodyEdit(doc Document, edit DocumentBodyEdit) (string, error) {
	if edit.BaseVersion < 1 || doc.Version != edit.BaseVersion {
		return "", fmt.Errorf("document version conflict: expected %d, current version is %d", edit.BaseVersion, doc.Version)
	}
	// The counts come from a signed but untrusted payload. Checking each
	// against what is left, rather than their sum, cannot overflow.
	if edit.KeepPrefix < 0 || edit.KeepSuffix < 0 || edit.KeepPrefix > len(doc.Body) || edit.KeepSuffix > len(doc.Body)-edit.KeepPrefix {
		return "", fmt.Errorf("document edit keeps more than the current body")
	}
	body := doc.Body[:edit.KeepPrefix] + edit.Insert + doc.Body[len(doc.Body)-edit.KeepSuffix:]
	if bodyHash(body) != edit.ResultSHA256 {
		return "", fmt.Errorf("document edit does not produce the recorded body")
	}
	return body, nil
}

func bodyHash(body string) string {
	sum := sha256.Sum256([]byte(body))
	return hex.EncodeToString(sum[:])
}
