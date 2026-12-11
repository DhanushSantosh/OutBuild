package app

import (
	"bytes"
	"encoding/json"
	"fmt"
	"reflect"
	"sort"
	"testing"

	"github.com/DhanushSantosh/OutBuild/internal/identity"
	"github.com/DhanushSantosh/OutBuild/internal/mcp"
	"github.com/DhanushSantosh/OutBuild/internal/testsupport"
)

// TestCLIAndMCPPageListViewsIdentically is the contract for R1 D14 and
// section 6.9: the CLI and MCP read the same daemon-computed pages, so
// walking a list with the same limit yields the same pages and cursors.
func TestCLIAndMCPPageListViewsIdentically(t *testing.T) {
	svc, root := testsupport.StartPersonalProject(t)
	cleanupProjectDaemon(t, root)
	type page struct {
		Keys   []string
		Order  []string
		Cursor string
	}
	cli := func(args ...string) page {
		t.Helper()
		var out, stderr bytes.Buffer
		args = append(args, "--project", root, "--actor", "owner", "--json")
		if err := Run(args, &out, &stderr); err != nil {
			t.Fatalf("CLI %v: %v %s", args, err, stderr.String())
		}
		var envelope struct {
			Result     map[string]json.RawMessage `json:"result"`
			Order      []string                   `json:"order"`
			NextCursor string                     `json:"next_cursor"`
		}
		if err := json.Unmarshal(out.Bytes(), &envelope); err != nil {
			t.Fatal(err)
		}
		return page{Keys: sortedKeys(envelope.Result), Order: envelope.Order, Cursor: envelope.NextCursor}
	}
	rpc := func(name string, args map[string]any) (page, json.RawMessage) {
		t.Helper()
		input, _ := json.Marshal(map[string]any{"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": map[string]any{"name": name, "arguments": args}})
		var out bytes.Buffer
		if err := mcp.Serve(svc, identity.ActorResolution{Actor: "owner"}, "test", bytes.NewReader(append(input, '\n')), &out); err != nil {
			t.Fatal(err)
		}
		var reply struct {
			Result struct {
				Structured json.RawMessage `json:"structuredContent"`
				Meta       struct {
					Order      []string `json:"order"`
					NextCursor string   `json:"next_cursor"`
				} `json:"_meta"`
			} `json:"result"`
			Error json.RawMessage `json:"error"`
		}
		if err := json.Unmarshal(out.Bytes(), &reply); err != nil || len(reply.Error) != 0 {
			t.Fatalf("MCP %s: %v %s", name, err, out.String())
		}
		var result map[string]json.RawMessage
		_ = json.Unmarshal(reply.Result.Structured, &result)
		return page{Keys: sortedKeys(result), Order: reply.Result.Meta.Order, Cursor: reply.Result.Meta.NextCursor}, reply.Result.Structured
	}
	for i := 0; i < 7; i++ {
		cli("task", "create", "--id", fmt.Sprintf("task-%d", i), "--title", "T", "--repository", "local", "--branch", "dev", "--resource", "src")
		cli("message", "post", "--id", fmt.Sprintf("msg-%d", i), "--kind", "ACTION", "--to", "owner", "--subject", "S", "--body", "B")
	}
	for _, view := range []struct{ command, tool string }{{"task list", "task_list"}, {"message inbox", "message_inbox"}} {
		var cliPages, mcpPages []page
		for cursor := ""; ; {
			args := []string{"--limit", "3"}
			if cursor != "" {
				args = append(args, "--cursor", cursor)
			}
			if view.command == "task list" {
				args = append([]string{"task", "list"}, args...)
			} else {
				args = append([]string{"message", "inbox"}, args...)
			}
			p := cli(args...)
			cliPages = append(cliPages, p)
			if cursor = p.Cursor; cursor == "" {
				break
			}
		}
		for cursor := ""; ; {
			p, _ := rpc(view.tool, map[string]any{"limit": 3, "cursor": cursor})
			mcpPages = append(mcpPages, p)
			if cursor = p.Cursor; cursor == "" {
				break
			}
		}
		if len(cliPages) != 3 || !reflect.DeepEqual(cliPages, mcpPages) {
			t.Fatalf("%s: CLI and MCP pages differ\nCLI: %+v\nMCP: %+v", view.command, cliPages, mcpPages)
		}
		seen := map[string]bool{}
		for _, p := range cliPages {
			if len(p.Order) > 3 || !reflect.DeepEqual(sortedCopy(p.Order), p.Keys) {
				t.Fatalf("%s: page order and result disagree: %+v", view.command, p)
			}
			for _, id := range p.Order {
				if seen[id] {
					t.Fatalf("%s: %s appeared on two pages", view.command, id)
				}
				seen[id] = true
			}
		}
		if len(seen) != 7 {
			t.Fatalf("%s: pages covered %d of 7 items", view.command, len(seen))
		}
	}
	var cliAttention struct {
		Result struct {
			OpenActions map[string]json.RawMessage `json:"open_actions"`
			Truncated   map[string]int             `json:"truncated"`
		} `json:"result"`
	}
	var out, stderr bytes.Buffer
	if err := Run([]string{"attention", "--limit", "2", "--project", root, "--actor", "owner", "--json"}, &out, &stderr); err != nil {
		t.Fatalf("attention: %v %s", err, stderr.String())
	}
	if err := json.Unmarshal(out.Bytes(), &cliAttention); err != nil {
		t.Fatal(err)
	}
	_, raw := rpc("attention", map[string]any{"limit": 2})
	var mcpAttention struct {
		OpenActions map[string]json.RawMessage `json:"open_actions"`
		Truncated   map[string]int             `json:"truncated"`
	}
	if err := json.Unmarshal(raw, &mcpAttention); err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(sortedKeys(cliAttention.Result.OpenActions), sortedKeys(mcpAttention.OpenActions)) ||
		cliAttention.Result.Truncated["open_actions"] != 5 || !reflect.DeepEqual(cliAttention.Result.Truncated, mcpAttention.Truncated) {
		t.Fatalf("attention differs: CLI %v %v, MCP %v %v", sortedKeys(cliAttention.Result.OpenActions), cliAttention.Result.Truncated,
			sortedKeys(mcpAttention.OpenActions), mcpAttention.Truncated)
	}
}

func sortedKeys[T any](values map[string]T) []string {
	keys := make([]string, 0, len(values))
	for key := range values {
		keys = append(keys, key)
	}
	return sortedCopy(keys)
}

func sortedCopy(values []string) []string {
	out := append([]string{}, values...)
	sort.Strings(out)
	return out
}
