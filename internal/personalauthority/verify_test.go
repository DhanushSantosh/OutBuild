package personalauthority

import (
	"context"
	"errors"
	"fmt"
	"testing"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/model"
)

func TestVerifyRangeAcceptsTheChainAndRejectsTampering(t *testing.T) {
	f := newElevatedKeyFixture(t)
	for i := 0; i < 3; i++ {
		f.mustMutate("owner", f.owner, "document.create", fmt.Sprintf("doc-%d", i), model.DocumentPayload{Title: "doc", Body: "body"})
	}
	ctx := context.Background()
	if err := f.engine.VerifyRange(ctx, f.projectID, 0, 0); err != nil {
		t.Fatalf("full chain: %v", err)
	}
	if err := f.engine.VerifyRange(ctx, f.projectID, 3, 5); err != nil {
		t.Fatalf("partial range: %v", err)
	}
	if err := f.engine.VerifyRange(ctx, f.projectID, 5, 3); !hasCode(err, controlplane.CodeValidation) {
		t.Fatalf("inverted range: %v", err)
	}

	// Rewrite one stored event's payload without re-signing it.
	if _, err := f.engine.db.ExecContext(ctx,
		`UPDATE events SET event_json=json_set(event_json,'$.payload.title','forged') WHERE project_id=? AND sequence=4`,
		f.projectID); err != nil {
		t.Fatal(err)
	}
	if err := f.engine.VerifyRange(ctx, f.projectID, 0, 0); !hasCode(err, controlplane.CodeIntegrity) {
		t.Fatalf("tampered chain: %v", err)
	}
}

func hasCode(err error, code controlplane.ErrorCode) bool {
	var controlErr *controlplane.Error
	return errors.As(err, &controlErr) && controlErr.Code == code
}
