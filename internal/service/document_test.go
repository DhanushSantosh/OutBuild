package service_test

import (
	"errors"
	"strings"
	"testing"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"

	"github.com/DhanushSantosh/OutBuild/internal/model"
)

func TestDocumentLifecycleAndValidation(t *testing.T) {
	s := setup(t)
	must(t, s, "owner", "document.create", "guide-v1", model.DocumentPayload{Title: "Guide", Body: "First version", Tags: []string{"reference"}})
	must(t, s, "owner", "document.update", "guide-v1", model.DocumentPayload{Title: "Guide", Body: "Second version", Tags: []string{"reference", "current"}})
	must(t, s, "owner", "document.create", "guide-v2", model.DocumentPayload{Title: "Replacement", Body: "Replacement body"})
	must(t, s, "owner", "document.supersede", "guide-v1", model.DocumentPayload{ReplacementID: "guide-v2"})

	st, e := s.State()
	if e != nil {
		t.Fatal(e)
	}
	if st.Documents["guide-v1"].Status != "SUPERSEDED" || st.Documents["guide-v1"].Version != 2 {
		t.Fatalf("unexpected old document: %#v", st.Documents["guide-v1"])
	}
	if st.Documents["guide-v2"].Status != "ACTIVE" || st.Documents["guide-v2"].Supersedes != "guide-v1" {
		t.Fatalf("unexpected replacement: %#v", st.Documents["guide-v2"])
	}

	for name, tc := range map[string]struct {
		typ, id string
		payload model.DocumentPayload
	}{
		"empty update":        {"document.update", "guide-v2", model.DocumentPayload{}},
		"missing replacement": {"document.supersede", "guide-v2", model.DocumentPayload{ReplacementID: "missing"}},
		"self replacement":    {"document.supersede", "guide-v2", model.DocumentPayload{ReplacementID: "guide-v2"}},
	} {
		t.Run(name, func(t *testing.T) {
			if _, e := s.Execute("owner", tc.typ, tc.id, tc.payload); e == nil {
				t.Fatal("invalid document transition succeeded")
			}
		})
	}
}

func TestUpdateDocumentUsesExistingEventAndRejectsStaleVersion(t *testing.T) {
	s := setup(t)
	first := model.DocumentPayload{Title: "Guide", Body: "First version"}
	second := model.DocumentPayload{Title: "Guide", Body: "Second version"}
	must(t, s, "owner", "document.create", "guide", first)
	event, err := s.UpdateDocument("owner", "guide", 1, second)
	if err != nil || event.Type != "document.update" {
		t.Fatalf("expected a legacy-compatible update, got %s, %v", event.Type, err)
	}
	_, err = s.UpdateDocument("owner", "guide", 1, first)
	var conflict *controlplane.Error
	if !errors.As(err, &conflict) || conflict.Code != controlplane.CodeStalePrecondition {
		t.Fatalf("expected a stale precondition, got %v", err)
	}
	st, err := s.State()
	if err != nil {
		t.Fatal(err)
	}
	if doc := st.Documents["guide"]; doc.Version != 2 || doc.Body != second.Body {
		t.Fatalf("stale writer changed document: %+v", doc)
	}
	if err = s.Verify(0, 0); err != nil {
		t.Fatal(err)
	}
}

func TestDocumentSectionPatchUsesVersionAndKeepsOtherSections(t *testing.T) {
	s := setup(t)
	original := "# Guide\n\n## First\nold\n\n## Second\nleave this\n"
	if _, err := s.Execute("owner", "document.create", "patch-guide",
		model.DocumentPayload{Title: "Guide", Body: original, Tags: []string{"guide"}}); err != nil {
		t.Fatal(err)
	}
	patch := model.DocumentPayload{SectionPatch: &model.DocumentSectionPatch{
		Heading: "First", Body: "new\n\n", BaseVersion: 1,
	}}
	if _, err := s.Execute("owner", "document.patch", "patch-guide", patch); err != nil {
		t.Fatal(err)
	}
	if _, err := s.Execute("owner", "document.patch", "patch-guide", patch); err == nil {
		t.Fatal("a stale patch was accepted")
	}
	state, err := s.StateSelection("patch-guide", "documents")
	if err != nil {
		t.Fatal(err)
	}
	d := state.Documents["patch-guide"]
	if d.Title != "Guide" || d.Version != 2 || len(d.Tags) != 1 ||
		d.Body != "# Guide\n\n## First\nnew\n\n## Second\nleave this\n" {
		t.Fatalf("unexpected patched document: %+v", d)
	}
}

// TestLargeDocumentUpdatesAreSignedAsEdits is R1 D7: a small change to a
// large document is logged as the change, and reads return the full body.
func TestLargeDocumentUpdatesAreSignedAsEdits(t *testing.T) {
	s := setup(t)
	base := strings.Repeat("A line of the long-running plan that rarely changes.\n", 200)
	must(t, s, "owner", "document.create", "plan", model.DocumentPayload{Title: "Plan", Body: base})
	next := base + "## 2026-12-11\nOne new dated section.\n"
	event, err := s.UpdateDocument("owner", "plan", 1, model.DocumentPayload{Title: "Plan", Body: next, Tags: []string{"live"}})
	if err != nil {
		t.Fatal(err)
	}
	if event.Type != "document.edit" || len(event.Data) > 512 {
		t.Fatalf("expected a small document.edit, got %s of %d bytes", event.Type, len(event.Data))
	}
	st, err := s.State()
	if err != nil {
		t.Fatal(err)
	}
	if doc := st.Documents["plan"]; doc.Body != next || doc.Version != 2 || len(doc.Tags) != 1 {
		t.Fatalf("document after the edit: version %d, tags %v, body matches=%v", doc.Version, doc.Tags, doc.Body == next)
	}
	// A rewrite of the body stays an ordinary full update.
	event, err = s.UpdateDocument("owner", "plan", 2, model.DocumentPayload{Title: "Plan", Body: strings.Repeat("Rewritten.\n", 300)})
	if err != nil || event.Type != "document.update" {
		t.Fatalf("a rewrite must stay document.update: %s %v", event.Type, err)
	}
}

// R8 addition 5: an update without a title or tags keeps the current ones,
// for a small body change (document.edit) and a rewrite (document.update),
// with or without a base version.
func TestDocumentUpdateKeepsTitleAndTagsWhenOmitted(t *testing.T) {
	s := setup(t)
	base := strings.Repeat("A line of the long-running plan that rarely changes.\n", 200)
	must(t, s, "owner", "document.create", "plan", model.DocumentPayload{Title: "Plan", Body: base, Tags: []string{"decision"}})
	check := func(wantType, wantBody string, event model.Event, err error) {
		t.Helper()
		if err != nil || event.Type != wantType {
			t.Fatalf("expected %s, got %s: %v", wantType, event.Type, err)
		}
		st, err := s.State()
		if err != nil {
			t.Fatal(err)
		}
		doc := st.Documents["plan"]
		if doc.Title != "Plan" || len(doc.Tags) != 1 || doc.Tags[0] != "decision" || doc.Body != wantBody {
			t.Fatalf("update dropped metadata: title %q, tags %v, body matches=%v", doc.Title, doc.Tags, doc.Body == wantBody)
		}
	}
	edited := base + "One more line.\n"
	event, err := s.UpdateDocument("owner", "plan", 1, model.DocumentPayload{Body: edited})
	check("document.edit", edited, event, err)
	rewritten := "A short rewrite.\n"
	event, err = s.UpdateDocumentLatest("owner", "plan", model.DocumentPayload{Body: rewritten})
	check("document.update", rewritten, event, err)
	// An explicit title and tags still replace the current ones.
	if _, err = s.UpdateDocument("owner", "plan", 3, model.DocumentPayload{Title: "Renamed", Body: rewritten + "x\n", Tags: []string{}}); err != nil {
		t.Fatal(err)
	}
	st, _ := s.State()
	if doc := st.Documents["plan"]; doc.Title != "Renamed" || len(doc.Tags) != 0 {
		t.Fatalf("explicit title and empty tags not applied: %q %v", doc.Title, doc.Tags)
	}
}
