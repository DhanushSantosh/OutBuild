package app

import "testing"

func TestCommandDocumentationIncludesVisibleSurfaceAndExcludesDaemon(t *testing.T) {
	documents := CommandDocumentation()
	foundInvocation := false
	for _, document := range documents {
		switch document.Path {
		case "outbuild invocation request":
			foundInvocation = true
		case "outbuild daemon", "outbuild daemon serve":
			t.Fatalf("hidden daemon command leaked into documentation: %s", document.Path)
		}
	}
	if !foundInvocation {
		t.Fatal("invocation request command missing from documentation")
	}
}
