package authority

import (
	"context"
	"encoding/json"
	"os"
	"reflect"
	"testing"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/DhanushSantosh/OutBuild/internal/projection"
	"github.com/DhanushSantosh/OutBuild/internal/protocol"
	"github.com/DhanushSantosh/OutBuild/internal/protocol/protocoltest"
	"github.com/google/uuid"
)

// TestTeamBoundedMutationsMatchFullStateValidationAndReplay is R1 D3 on the
// Team authority: writes load only protocol.MutationScope's rows. Each step
// must be accepted or rejected exactly as full-state validation decides,
// and the stored rows must equal a replay of the signed history.
func TestTeamBoundedMutationsMatchFullStateValidationAndReplay(t *testing.T) {
	databaseURL := os.Getenv("OUTBUILD_TEST_POSTGRES_URL")
	if databaseURL == "" {
		t.Skip("OUTBUILD_TEST_POSTGRES_URL is not configured")
	}
	ctx := context.Background()
	serviceSigner, _ := controlplane.GenerateSigner()
	engine, err := Open(ctx, Config{DatabaseURL: databaseURL}, serviceSigner)
	if err != nil {
		t.Fatal(err)
	}
	defer engine.Close()
	projectID := "bounded-" + uuid.NewString()
	if err = engine.CreateProject(ctx, projectID, "owner"); err != nil {
		t.Fatal(err)
	}
	signers := map[string]*controlplane.Signer{}
	for _, id := range []string{"owner", "claude-candidate", "codex-reviewer"} {
		signers[id], _ = controlplane.GenerateSigner()
	}
	mutate := func(actor, typ, id string, payload any) error {
		t.Helper()
		raw, err := model.EncodePayload(typ, payload)
		if err != nil {
			t.Fatal(err)
		}
		cmd := controlplane.Command{ProjectID: projectID, Actor: actor, Type: typ, EntityID: id, Payload: raw,
			IdempotencyKey: uuid.NewString(), IssuedAt: time.Now().UTC()}
		if typ == "agent.register" {
			cmd.PublicKey = signers[actor].PublicKey()
		}
		if err = cmd.Sign(signers[actor].PrivateKey()); err != nil {
			t.Fatal(err)
		}
		_, _, err = engine.Mutate(ctx, cmd)
		return err
	}
	must := func(actor, typ, id string, payload any) {
		t.Helper()
		if err := mutate(actor, typ, id, payload); err != nil {
			t.Fatalf("%s %s: %v", typ, id, err)
		}
	}
	must("owner", "agent.register", "owner", model.AgentRegistered{PublicKey: signers["owner"].PublicKey(), PrincipalType: model.PrincipalHuman})
	must("owner", "agent.activate", "owner", model.AgentActivated{Role: model.RoleOwner, Capabilities: []string{"*"}, Scopes: []string{"*"}})
	for _, id := range []string{"claude-candidate", "codex-reviewer"} {
		must(id, "agent.register", id, model.AgentRegistered{PublicKey: signers[id].PublicKey(), PrincipalType: model.PrincipalAgent})
		must("owner", "agent.activate", id, model.AgentActivated{Role: model.Role("MEMBER"), Scopes: []string{"src"}})
	}
	for i, step := range protocoltest.BoundedScenario() {
		full, _, err := engine.State(ctx, projectID)
		if err != nil {
			t.Fatal(err)
		}
		raw, _ := model.EncodePayload(step.Type, step.Payload)
		decoded, err := model.DecodePayloadValue(step.Type, raw)
		if err != nil {
			t.Fatal(err)
		}
		_, fullErr := protocol.ValidateTransition(full, step.Actor, step.Type, step.ID, decoded, time.Now().UTC())
		err = mutate(step.Actor, step.Type, step.ID, step.Payload)
		if (fullErr == nil) != (err == nil) || (err == nil) != step.Accepted {
			t.Fatalf("step %d %s %s by %s: bounded %v, full-state %v, want accepted=%v", i, step.Type, step.ID, step.Actor, err, fullErr, step.Accepted)
		}
	}
	stored, _, err := engine.State(ctx, projectID)
	if err != nil {
		t.Fatal(err)
	}
	replayed := model.EmptyState()
	for cursor := ""; ; {
		page, err := engine.Events(ctx, projectID, controlplane.PageRequest{Cursor: cursor, Limit: controlplane.MaxPageSize})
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
}
