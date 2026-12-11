package model

import (
	"fmt"
	"regexp"
	"strings"
)

type DocumentSectionPatch struct {
	Heading     string `json:"heading"`
	Body        string `json:"body"`
	BaseVersion int    `json:"base_version"`
}

var (
	atxHeading    = regexp.MustCompile(`^ {0,3}(#{1,6})[ \t]+(.+?)\s*$`)
	codeFence     = regexp.MustCompile(`^ {0,3}(` + "\x60" + `{3,}|~{3,})(.*)$`)
	closingHashes = regexp.MustCompile(`[ \t]+#+$`)
)

// PatchDocumentSection replaces the content beneath one unique ATX heading.
// The heading and every other section are retained. Child headings are part
// of the selected section, and headings in fenced code blocks are ignored.
func PatchDocumentSection(doc Document, patch DocumentSectionPatch) (string, error) {
	if patch.BaseVersion < 1 || doc.Version != patch.BaseVersion {
		return "", fmt.Errorf("document version conflict: expected %d, current version is %d", patch.BaseVersion, doc.Version)
	}
	heading := strings.TrimSpace(patch.Heading)
	if heading == "" {
		return "", fmt.Errorf("section heading is required")
	}
	lines := strings.SplitAfter(doc.Body, "\n")
	match, end, level := -1, len(lines), 0
	var openFence string
	for i, line := range lines {
		line = strings.TrimSuffix(line, "\n")
		if found := codeFence.FindStringSubmatch(line); found != nil {
			switch {
			case openFence == "":
				openFence = found[1]
			case found[1][0] == openFence[0] && len(found[1]) >= len(openFence) && strings.TrimSpace(found[2]) == "":
				openFence = ""
			}
			continue
		}
		if openFence != "" {
			continue
		}
		found := atxHeading.FindStringSubmatch(line)
		if found == nil {
			continue
		}
		if match >= 0 && end == len(lines) && len(found[1]) <= level {
			end = i
		}
		if closingHashes.ReplaceAllString(found[2], "") != heading {
			continue
		}
		if match >= 0 {
			return "", fmt.Errorf("section heading %q is ambiguous", heading)
		}
		match, level = i, len(found[1])
	}
	if match < 0 {
		return "", fmt.Errorf("section heading %q was not found", heading)
	}
	before := strings.Join(lines[:match+1], "")
	after := strings.Join(lines[end:], "")
	if patch.Body == "" {
		return before + after, nil
	}
	if !strings.HasSuffix(before, "\n") {
		before += "\n"
	}
	body := patch.Body
	if !strings.HasSuffix(body, "\n") && (after != "" || strings.HasSuffix(doc.Body, "\n")) {
		body += "\n"
	}
	return before + body + after, nil
}
