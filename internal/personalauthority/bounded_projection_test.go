package personalauthority

import (
	"context"
	"encoding/json"
	"reflect"
	"testing"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/DhanushSantosh/OutBuild/internal/projection"
	"github.com/DhanushSantosh/OutBuild/internal/protocol"
	"github.com/DhanushSantosh/OutBuild/internal/protocol/protocoltest"
)

// TestBoundedMutationsMatchFullStateValidationAndReplay guards R7's
// per-entity Personal writes. Bounded command types validate and project
// against only the rows protocol.MutationScope lists. If a transition or
// projector starts reading or writing anything else, either the
// accept/reject decision drifts from full-state validation, or the stored
// rows drift from a replay of the signed history. Both are checked here,
// for every bounded type and for rejections as well as acceptances.
func TestBoundedMutationsMatchFullStateValidationAndReplay(t *testing.T) {
	f := newElevatedKeyFixture(t)
	ctx := context.Background()
	reviewer, _ := controlplane.GenerateSigner()
	f.register("codex-reviewer", reviewer, model.PrincipalAgent)
	f.mustMutate("owner", f.owner, "agent.activate", "codex-reviewer",
		model.AgentActivated{Role: model.Role("MEMBER"), Scopes: []string{"src"}})
	signers := map[string]*controlplane.Signer{"owner": f.owner, "claude-candidate": f.candidate, "codex-reviewer": reviewer}
	steps := protocoltest.BoundedScenario()
	for i, step := range steps {
		full, _, err := f.engine.State(ctx, f.projectID)
		if err != nil {
			t.Fatal(err)
		}
		raw, err := model.EncodePayload(step.Type, step.Payload)
		if err != nil {
			t.Fatal(err)
		}
		decoded, err := model.DecodePayloadValue(step.Type, raw)
		if err != nil {
			t.Fatal(err)
		}
		_, fullErr := protocol.ValidateTransition(full, step.Actor, step.Type, step.ID, decoded, time.Now().UTC())
		_, _, err = f.mutate(step.Actor, signers[step.Actor], step.Type, step.ID, step.Payload)
		if (fullErr == nil) != (err == nil) {
			t.Fatalf("step %d %s %s by %s: bounded result %v, full-state validation %v", i, step.Type, step.ID, step.Actor, err, fullErr)
		}
		if (err == nil) != step.Accepted {
			t.Fatalf("step %d %s %s by %s: accepted=%v, want %v (%v)", i, step.Type, step.ID, step.Actor, err == nil, step.Accepted, err)
		}
	}

	stored, _, err := f.engine.State(ctx, f.projectID)
	if err != nil {
		t.Fatal(err)
	}
	replayed := model.EmptyState()
	cursor := ""
	for {
		page, err := f.engine.Events(ctx, f.projectID, controlplane.PageRequest{Cursor: cursor, Limit: controlplane.MaxPageSize})
		if err != nil {
			t.Fatal(err)
		}
		for _, record := range page.Items {
			event := record.Event
			if err = projection.ApplyEvent(&replayed, model.Event{
				SchemaVersion: model.SchemaVersion, PayloadVersion: 1, ID: event.ID,
				Sequence: event.Sequence, Time: event.Time, Actor: event.Actor, Type: event.Type,
				EntityID: event.EntityID, Data: event.Payload, PreviousHash: event.PreviousHash, Hash: event.Hash,
			}); err != nil {
				t.Fatal(err)
			}
		}
		if page.NextCursor == "" {
			break
		}
		cursor = page.NextCursor
	}
	stored.Integrity, replayed.Integrity = model.Integrity{}, model.Integrity{}
	storedJSON, _ := json.Marshal(stored)
	replayedJSON, _ := json.Marshal(replayed)
	var storedValue, replayedValue any
	_ = json.Unmarshal(storedJSON, &storedValue)
	_ = json.Unmarshal(replayedJSON, &replayedValue)
	if !reflect.DeepEqual(storedValue, replayedValue) {
		t.Fatalf("stored rows differ from a replay of the signed history\nstored:   %s\nreplayed: %s", storedJSON, replayedJSON)
	}
	if stored.Tasks["t1"].Status != "COMPLETED" || stored.Tasks["t2"].Status != "CANCELLED" || stored.Documents["d1"].Status != "SUPERSEDED" {
		t.Fatalf("workflow did not reach its end states: t1=%s t2=%s d1=%s", stored.Tasks["t1"].Status, stored.Tasks["t2"].Status, stored.Documents["d1"].Status)
	}
}
