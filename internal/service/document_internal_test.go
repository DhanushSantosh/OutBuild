package service

import (
	"errors"
	"testing"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/model"
)

// An authority older than document.edit refuses it the way every OutBuild
// authority refuses an unknown event type: a validation error built from
// model.DecodePayloadValue's message. UpdateDocument falls back to a full
// update only on exactly that refusal.
func TestDocumentEditFallsBackOnlyWhenTheAuthorityLacksTheType(t *testing.T) {
	_, decodeErr := model.DecodePayloadValue("document.edit-from-the-future", []byte(`{}`))
	if decodeErr == nil {
		t.Fatal("an unknown event type decoded")
	}
	// What an older authority returns for document.edit.
	older := &controlplane.Error{Code: controlplane.CodeValidation,
		Message: `unsupported event type "document.edit"`}
	if !unsupportedEventType(older, "document.edit") {
		t.Fatal("the older authority's refusal was not recognized")
	}
	if !unsupportedEventType(&controlplane.Error{Code: controlplane.CodeValidation,
		Message: decodeErr.Error()}, "document.edit-from-the-future") {
		t.Fatalf("the current decode error no longer matches: %v", decodeErr)
	}
	for _, other := range []error{
		&controlplane.Error{Code: controlplane.CodeValidation, Message: "document edit does not produce the recorded body"},
		&controlplane.Error{Code: controlplane.CodeStalePrecondition, Message: `unsupported event type "document.edit"`},
		errors.New(`unsupported event type "document.edit"`),
		nil,
	} {
		if unsupportedEventType(other, "document.edit") {
			t.Fatalf("fell back on an unrelated error: %v", other)
		}
	}
}
