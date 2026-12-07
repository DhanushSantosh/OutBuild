package protocol_test

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/DhanushSantosh/AgentComms/internal/authority"
	"github.com/DhanushSantosh/AgentComms/internal/controlplane"
	"github.com/DhanushSantosh/AgentComms/internal/model"
	"github.com/DhanushSantosh/AgentComms/internal/personalauthority"
	"github.com/google/uuid"
)

type documentAuthority interface {
	CreateProject(context.Context, string, string) error
	Mutate(context.Context, controlplane.Command) (controlplane.Event, controlplane.Receipt, error)
	State(context.Context, string) (model.State, controlplane.ResultMetadata, error)
}

func TestCheckedDocumentUpdateSerializesWriters(t *testing.T) {
	t.Run("Personal", func(t *testing.T) {
		signer, err := controlplane.GenerateSigner()
		if err != nil {
			t.Fatal(err)
		}
		engine, err := personalauthority.Open(filepath.Join(t.TempDir(), "authority.db"), signer)
		if err != nil {
			t.Fatal(err)
		}
		defer engine.Close()
		checkConcurrentDocumentUpdates(t, engine)
	})
	t.Run("Team", func(t *testing.T) {
		databaseURL := os.Getenv("AGENT_COMMS_TEST_POSTGRES_URL")
		if databaseURL == "" {
			t.Skip("AGENT_COMMS_TEST_POSTGRES_URL is not configured")
		}
		signer, err := controlplane.GenerateSigner()
		if err != nil {
			t.Fatal(err)
		}
		engine, err := authority.Open(context.Background(), authority.Config{DatabaseURL: databaseURL, MaxConnections: 4}, signer)
		if err != nil {
			t.Fatal(err)
		}
		defer engine.Close()
		checkConcurrentDocumentUpdates(t, engine)
	})
}

func checkConcurrentDocumentUpdates(t *testing.T, engine documentAuthority) {
	t.Helper()
	ctx := context.Background()
	project := "document-cas-" + uuid.NewString()
	const documentID = "guide"
	owner, err := controlplane.GenerateSigner()
	if err != nil {
		t.Fatal(err)
	}
	if err := engine.CreateProject(ctx, project, "owner"); err != nil {
		t.Fatal(err)
	}
	command := func(eventType, id string, payload any, expectedSequence uint64) controlplane.Command {
		t.Helper()
		raw, err := model.EncodePayload(eventType, payload)
		if err != nil {
			t.Fatal(err)
		}
		signed := controlplane.Command{
			ProjectID: project, Actor: "owner", Type: eventType, EntityID: id,
			Payload: raw, IdempotencyKey: uuid.NewString(), IssuedAt: time.Now().UTC(),
			ExpectedSequence: expectedSequence,
		}
		if eventType == "agent.register" {
			signed.PublicKey = owner.PublicKey()
		}
		if err := signed.Sign(owner.PrivateKey()); err != nil {
			t.Fatal(err)
		}
		return signed
	}
	for _, initial := range []controlplane.Command{
		command("agent.register", "owner", model.AgentRegistered{PublicKey: owner.PublicKey(), PrincipalType: model.PrincipalHuman, DisplayName: "Owner"}, 0),
		command("agent.activate", "owner", model.AgentActivated{Role: model.RoleOwner, Capabilities: []string{"*"}, Scopes: []string{"*"}}, 0),
		command("document.create", documentID, model.DocumentPayload{Title: "Guide", Body: "First version"}, 0),
	} {
		if _, _, err := engine.Mutate(ctx, initial); err != nil {
			t.Fatal(err)
		}
	}

	_, metadata, err := engine.State(ctx, project)
	if err != nil {
		t.Fatal(err)
	}
	if metadata.ServerSequence == 0 {
		t.Fatal("expected a nonzero project sequence for the fixture")
	}

	type result struct {
		event controlplane.Event
		err   error
	}
	results := make(chan result, 2)
	start := make(chan struct{})
	for _, body := range []string{"Writer one", "Writer two"} {
		signed := command("document.update", documentID, model.DocumentPayload{Title: "Guide", Body: body}, metadata.ServerSequence)
		go func() {
			<-start
			event, _, err := engine.Mutate(ctx, signed)
			results <- result{event: event, err: err}
		}()
	}
	close(start)
	var committed controlplane.Event
	stale := 0
	for range 2 {
		outcome := <-results
		var conflict *controlplane.Error
		switch {
		case outcome.err == nil:
			committed = outcome.event
		case errors.As(outcome.err, &conflict) && conflict.Code == controlplane.CodeStalePrecondition:
			stale++
		default:
			t.Errorf("unexpected mutation failure: %v", outcome.err)
		}
	}
	if stale != 1 || committed.Sequence != 4 {
		t.Fatalf("expected one commit and one stale edit, got sequence %d and %d stale edits", committed.Sequence, stale)
	}
	state, _, err := engine.State(ctx, project)
	if err != nil {
		t.Fatal(err)
	}
	payload, err := model.DecodePayload(committed.Type, committed.Payload)
	if err != nil {
		t.Fatal(err)
	}
	doc := state.Documents[documentID]
	if doc.Version != 2 || doc.Body != payload.(*model.DocumentPayload).Body {
		t.Fatalf("state does not match the winning edit: %+v", doc)
	}
}
