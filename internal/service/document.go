package service

import (
	"errors"
	"fmt"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/model"
)

// UpdateDocument checks the base version on a snapshot and binds the signed
// update to that snapshot's project sequence. Both authorities already check
// that sequence within the write transaction. The resulting event is an
// ordinary document.update, which existing readers and rollback builds support.
func (s *Service) UpdateDocument(actor, id string, baseVersion int, payload model.DocumentPayload) (model.Event, error) {
	if baseVersion < 1 {
		return model.Event{}, errors.New("document base version must be positive")
	}
	var conflict *controlplane.Error
	for range 3 {
		state, err := s.StateSelection(id, "documents")
		if err != nil {
			return model.Event{}, err
		}
		doc, exists := state.Documents[id]
		if !exists {
			return model.Event{}, errors.New("document not found")
		}
		if doc.Status == "SUPERSEDED" {
			return model.Event{}, &controlplane.Error{Code: controlplane.CodeStalePrecondition, Message: fmt.Sprintf("document %q was superseded; reload before updating", id)}
		}
		if doc.Version != baseVersion {
			return model.Event{}, &controlplane.Error{Code: controlplane.CodeStalePrecondition, Message: fmt.Sprintf("document %q changed from version %d to %d; reload before updating", id, baseVersion, doc.Version)}
		}
		sequence := state.Integrity.CacheSequence
		if sequence == 0 {
			return model.Event{}, errors.New("the document snapshot has no verified sequence")
		}
		event, err := s.execute(actor, "document.update", id, payload, "", sequence)
		if !errors.As(err, &conflict) || conflict.Code != controlplane.CodeStalePrecondition {
			return event, err
		}
		// Refresh after a definite rejection. An unrelated committed write
		// can move the project sequence even if the document is unchanged.
	}
	return model.Event{}, conflict
}
