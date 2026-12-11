package personalauthority

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"
	"testing"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/model"
)

// TestEventPagesStayUnderTheByteBudget is R1 D2: large document events
// used to fill a 500-event page past the 8 MiB response limit, so sync
// failed the same way forever. Pages now stop at MaxPageBytes.
func TestEventPagesStayUnderTheByteBudget(t *testing.T) {
	f := newElevatedKeyFixture(t)
	body := strings.Repeat("x", 200*1024)
	for i := 0; i < 30; i++ {
		f.mustMutate("owner", f.owner, "document.create", fmt.Sprintf("doc-%02d", i), model.DocumentPayload{Title: "big", Body: body})
	}
	head := uint64(0)
	cursor, pages := "", 0
	for {
		page, err := f.engine.Events(context.Background(), f.projectID, controlplane.PageRequest{Cursor: cursor, Limit: controlplane.MaxPageSize})
		if err != nil {
			t.Fatal(err)
		}
		pages++
		encoded, _ := json.Marshal(page)
		if len(encoded) > 3*controlplane.MaxPageBytes {
			t.Fatalf("page %d encodes to %d bytes", pages, len(encoded))
		}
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
	if pages < 3 || head != 34 {
		t.Fatalf("read %d events over %d pages; want all 34 over at least 3 pages", head, pages)
	}
}
