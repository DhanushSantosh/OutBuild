package authority

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"os"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/google/uuid"
)

// TestGrantAndJoinAuthority runs RFC 0052 against a real PostgreSQL
// authority: the grant persists in its own table, the join is verified
// against the key it carries, and the grant is used up exactly once.
func TestGrantAndJoinAuthority(t *testing.T) {
	databaseURL := os.Getenv("OUTBUILD_TEST_POSTGRES_URL")
	if databaseURL == "" {
		t.Skip("OUTBUILD_TEST_POSTGRES_URL is not configured")
	}
	serviceSigner, err := controlplane.GenerateSigner()
	if err != nil {
		t.Fatal(err)
	}
	engine, err := Open(context.Background(), Config{DatabaseURL: databaseURL}, serviceSigner)
	if err != nil {
		t.Fatal(err)
	}
	defer engine.Close()
	now := time.Now().UTC().Truncate(time.Microsecond)
	engine.now = func() time.Time { return now }
	projectID := "grants-" + uuid.NewString()
	if err = engine.CreateProject(context.Background(), projectID, "owner"); err != nil {
		t.Fatal(err)
	}
	signers := map[string]*controlplane.Signer{}
	signer := func(id string) *controlplane.Signer {
		if signers[id] == nil {
			generated, generateErr := controlplane.GenerateSigner()
			if generateErr != nil {
				t.Fatal(generateErr)
			}
			signers[id] = generated
		}
		return signers[id]
	}
	mutate := func(actor, typ, id string, payload any) error {
		raw, encodeErr := model.EncodePayload(typ, payload)
		if encodeErr != nil {
			return encodeErr
		}
		cmd := controlplane.Command{ProjectID: projectID, Actor: actor, Type: typ, EntityID: id, Payload: raw, IdempotencyKey: uuid.NewString(), IssuedAt: now}
		if model.SelfRegistration(typ) {
			cmd.PublicKey = signer(actor).PublicKey()
		}
		if signErr := cmd.Sign(signer(actor).PrivateKey()); signErr != nil {
			return signErr
		}
		_, _, mutateErr := engine.Mutate(context.Background(), cmd)
		return mutateErr
	}
	must := func(actor, typ, id string, payload any) {
		t.Helper()
		if mutateErr := mutate(actor, typ, id, payload); mutateErr != nil {
			t.Fatalf("%s %s: %v", typ, id, mutateErr)
		}
	}
	state := func() model.State {
		t.Helper()
		loaded, _, stateErr := engine.State(context.Background(), projectID)
		if stateErr != nil {
			t.Fatal(stateErr)
		}
		return loaded
	}
	join := func(id, secret string) error {
		return mutate(id, "agent.join", id, model.AgentJoined{PublicKey: signer(id).PublicKey(), Secret: secret})
	}

	must("owner", "agent.register", "owner", model.AgentRegistered{PublicKey: signer("owner").PublicKey(), PrincipalType: model.PrincipalHuman})
	must("owner", "agent.activate", "owner", model.AgentActivated{Role: model.RoleOwner, Capabilities: []string{"*"}, Scopes: []string{"*"}})

	sum := sha256.Sum256([]byte("join-secret"))
	must("owner", "agent.grant", "codex-2", model.AgentGranted{
		Role: "IMPLEMENTER", Scopes: []string{"internal/x"}, SecretHash: hex.EncodeToString(sum[:]), ExpiresAt: now.Add(time.Hour),
	})
	if got := state().Grants["codex-2"]; got.Status != model.GrantStatusIssued || got.IssuedBy != "owner" || got.CreatedAt.IsZero() {
		t.Fatalf("persisted grant = %+v", got)
	}
	if err = join("codex-2", "wrong"); err == nil || !strings.Contains(err.Error(), "does not match") {
		t.Fatalf("a wrong secret must be refused, got %v", err)
	}
	if err = join("codex-2", "join-secret"); err != nil {
		t.Fatal(err)
	}
	after := state()
	if agent := after.Agents["codex-2"]; agent.Status != "ACTIVE" || agent.Role != "IMPLEMENTER" || agent.PublicKey != signer("codex-2").PublicKey() {
		t.Fatalf("joined agent = %+v", agent)
	}
	if got := after.Grants["codex-2"]; got.Status != model.GrantStatusUsed {
		t.Fatalf("grant after join = %+v", got)
	}
	if err = join("codex-2", "join-secret"); err == nil {
		t.Fatal("a used grant must not join twice")
	}
	// The joined agent signs its own work with the key it joined with.
	must("codex-2", "message.post", "hello", model.MessagePosted{Kind: "FYI", To: []string{"owner"}, Subject: "joined"})
}

// TestPostgresEventPagesStayUnderTheByteBudget is R1 D2 on the Team
// authority: pages of large events stop at MaxPageBytes.
func TestPostgresEventPagesStayUnderTheByteBudget(t *testing.T) {
	databaseURL := os.Getenv("OUTBUILD_TEST_POSTGRES_URL")
	if databaseURL == "" {
		t.Skip("OUTBUILD_TEST_POSTGRES_URL is not configured")
	}
	serviceSigner, err := controlplane.GenerateSigner()
	if err != nil {
		t.Fatal(err)
	}
	engine, err := Open(context.Background(), Config{DatabaseURL: databaseURL}, serviceSigner)
	if err != nil {
		t.Fatal(err)
	}
	defer engine.Close()
	projectID := "paging-" + uuid.NewString()
	if err = engine.CreateProject(context.Background(), projectID, "owner"); err != nil {
		t.Fatal(err)
	}
	owner, _ := controlplane.GenerateSigner()
	mutate := func(typ, id string, payload any) {
		t.Helper()
		raw, _ := model.EncodePayload(typ, payload)
		cmd := controlplane.Command{ProjectID: projectID, Actor: "owner", Type: typ, EntityID: id, Payload: raw, IdempotencyKey: uuid.NewString(), IssuedAt: time.Now().UTC()}
		if typ == "agent.register" {
			cmd.PublicKey = owner.PublicKey()
		}
		if err := cmd.Sign(owner.PrivateKey()); err != nil {
			t.Fatal(err)
		}
		if _, _, err := engine.Mutate(context.Background(), cmd); err != nil {
			t.Fatalf("%s: %v", typ, err)
		}
	}
	mutate("agent.register", "owner", model.AgentRegistered{PublicKey: owner.PublicKey(), PrincipalType: model.PrincipalHuman})
	mutate("agent.activate", "owner", model.AgentActivated{Role: model.RoleOwner, Scopes: []string{"*"}})
	body := strings.Repeat("x", 200*1024)
	for i := 0; i < 30; i++ {
		mutate("document.create", "doc-"+strconv.Itoa(i), model.DocumentPayload{Title: "big", Body: body})
	}
	head, cursor, pages := uint64(0), "", 0
	for {
		page, err := engine.Events(context.Background(), projectID, controlplane.PageRequest{Cursor: cursor, Limit: controlplane.MaxPageSize})
		if err != nil {
			t.Fatal(err)
		}
		pages++
		for _, item := range page.Items {
			if item.Event.Sequence != head+1 {
				t.Fatalf("page %d skipped from %d to %d", pages, head, item.Event.Sequence)
			}
			head = item.Event.Sequence
		}
		if page.NextCursor == "" {
			break
		}
		cursor = page.NextCursor
	}
	if pages < 3 || head != 32 {
		t.Fatalf("read %d events over %d pages; want all 32 over at least 3 pages", head, pages)
	}
}
