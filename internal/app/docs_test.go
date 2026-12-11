package app

import (
	"bytes"
	"encoding/json"
	"strings"
	"testing"
)

func TestCommandDocumentationIncludesVisibleSurfaceAndExcludesDaemon(t *testing.T) {
	documents := CommandDocumentation()
	foundTaskClaim := false
	for _, document := range documents {
		switch document.Path {
		case "outbuild task claim":
			foundTaskClaim = true
		case "outbuild daemon", "outbuild daemon serve":
			t.Fatalf("hidden daemon command leaked into documentation: %s", document.Path)
		}
		if strings.HasPrefix(document.Path, "outbuild invocation") || strings.HasPrefix(document.Path, "outbuild runtime") ||
			strings.HasPrefix(document.Path, "outbuild env") || strings.HasPrefix(document.Path, "outbuild live") {
			t.Fatalf("removed command leaked into documentation: %s", document.Path)
		}
	}
	if !foundTaskClaim {
		t.Fatal("task claim command missing from documentation")
	}
}

func TestCommandCatalogMatchesPublicTreeWithoutOpeningProject(t *testing.T) {
	var out, diagnostics bytes.Buffer
	if err := Run([]string{"--project", t.TempDir(), "--json", "command-catalog"}, &out, &diagnostics); err != nil {
		t.Fatalf("catalog: %v %s", err, diagnostics.String())
	}
	var response struct {
		OK     bool           `json:"ok"`
		Result []catalogEntry `json:"result"`
	}
	if err := json.Unmarshal(out.Bytes(), &response); err != nil || !response.OK {
		t.Fatalf("invalid catalog response: %v %s", err, out.String())
	}
	expected := CommandDocumentation()
	if len(response.Result) != len(expected) {
		t.Fatalf("catalog contains %d routes, documentation contains %d", len(response.Result), len(expected))
	}
	byPath := make(map[string]catalogEntry, len(expected))
	for _, entry := range response.Result {
		byPath[entry.Path] = entry
	}
	for _, entry := range expected {
		if _, ok := byPath[entry.Path]; !ok {
			t.Errorf("catalog is missing %s", entry.Path)
		}
	}
	if claim := byPath["outbuild task claim"]; !claim.Runnable || !claim.RequiresProject || claim.RequiresTerminal {
		t.Errorf("unexpected task claim metadata: %+v", claim)
	}
	if !byPath["outbuild watch"].RequiresTerminal || !byPath["outbuild history"].LocalActorFlag {
		t.Error("catalog lost stream and local flag metadata")
	}
}
