package service

import (
	"errors"
	"fmt"
	"strings"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/model"
)

// UpdateDocument checks the base version on a snapshot and binds the signed
// update to that snapshot's project sequence. Both authorities already check
// that sequence within the write transaction. A small change to a large body
// is signed as a document.edit; any other update is an ordinary
// document.update.
func (s *Service) UpdateDocument(actor, id string, baseVersion int, payload model.DocumentPayload) (model.Event, error) {
	if baseVersion < 1 {
		return model.Event{}, errors.New("document base version must be positive")
	}
	return s.updateDocument(actor, id, baseVersion, payload)
}

// UpdateDocumentLatest replaces the body of whatever version is current, as
// an update without --base-version always has. It still signs a small
// change as a document.edit bound to that version; if another write lands
// first, it re-reads and recomputes the edit.
func (s *Service) UpdateDocumentLatest(actor, id string, payload model.DocumentPayload) (model.Event, error) {
	return s.updateDocument(actor, id, 0, payload)
}

// updateDocument checks baseVersion when it is positive; zero means the
// current version, whichever it is.
func (s *Service) updateDocument(actor, id string, baseVersion int, payload model.DocumentPayload) (model.Event, error) {
	var conflict *controlplane.Error
	for range 3 {
		update := payload
		state, err := s.StateSelection(id, "documents")
		if err != nil {
			return model.Event{}, err
		}
		doc, exists := state.Documents[id]
		if !exists {
			return model.Event{}, errors.New("document not found")
		}
		// An update that leaves out the title or the tags keeps the current
		// ones (R8): a body change shouldn't have to restate them, and an
		// omitted --tag must not silently drop a document's tags.
		if strings.TrimSpace(update.Title) == "" && update.SectionPatch == nil {
			update.Title = doc.Title
		}
		if update.Tags == nil && update.SectionPatch == nil {
			update.Tags = doc.Tags
		}
		if doc.Status == "SUPERSEDED" && baseVersion == 0 {
			// Unchanged behavior for a latest-version update: a plain update.
			return s.Execute(actor, "document.update", id, update)
		}
		if doc.Status == "SUPERSEDED" {
			return model.Event{}, &controlplane.Error{Code: controlplane.CodeStalePrecondition, Message: fmt.Sprintf("document %q was superseded; reload before updating", id)}
		}
		version := baseVersion
		if version == 0 {
			version = doc.Version
		}
		if doc.Version != version {
			return model.Event{}, &controlplane.Error{Code: controlplane.CodeStalePrecondition, Message: fmt.Sprintf("document %q changed from version %d to %d; reload before updating", id, baseVersion, doc.Version)}
		}
		// A checked update binds to the snapshot's project sequence. A
		// latest-version update that inherits metadata also binds to the
		// snapshot so it cannot overwrite a concurrent metadata change.
		sequence := state.Integrity.CacheSequence
		if sequence == 0 {
			return model.Event{}, errors.New("the document snapshot has no verified sequence")
		}
		if baseVersion == 0 && strings.TrimSpace(payload.Title) != "" && payload.Tags != nil {
			sequence = 0
		}
		// A large body with a small change is sent as that change (R1 D7),
		// so the signed log holds the edit rather than another full copy.
		typ, signed := "document.update", update
		if update.SectionPatch == nil && update.ReplacementID == "" {
			if edit, smaller := model.DiffDocumentBody(doc.Body, update.Body, version); smaller {
				typ = "document.edit"
				signed = model.DocumentPayload{Title: update.Title, Tags: update.Tags, BodyEdit: &edit}
			}
		}
		event, err := s.execute(actor, typ, id, signed, "", sequence)
		if typ == "document.edit" && unsupportedEventType(err, typ) {
			// A Team authority older than this client has no document.edit;
			// send the same update as a full body instead.
			event, err = s.execute(actor, "document.update", id, update, "", sequence)
		}
		if !errors.As(err, &conflict) || conflict.Code != controlplane.CodeStalePrecondition {
			return event, err
		}
		// Refresh after a definite rejection. An unrelated committed write
		// can move the project sequence even if the document is unchanged.
	}
	return model.Event{}, conflict
}

// unsupportedEventType reports whether the authority refused typ as an event
// type it doesn't know.
func unsupportedEventType(err error, typ string) bool {
	var failure *controlplane.Error
	return errors.As(err, &failure) && failure.Code == controlplane.CodeValidation &&
		strings.Contains(failure.Message, fmt.Sprintf("unsupported event type %q", typ))
}
