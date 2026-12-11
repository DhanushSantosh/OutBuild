package mcp

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/DhanushSantosh/OutBuild/internal/service"
	"github.com/DhanushSantosh/OutBuild/internal/skills"
	"github.com/DhanushSantosh/OutBuild/internal/testsupport"
)

type mcpClient struct {
	t        *testing.T
	instance *service.Service
}

// call runs one tool as actor and returns its structured result, failing the
// test on an error unless wantErr is set, when it returns the error text.
func (c mcpClient) call(actor, name string, args map[string]any, wantErr ...string) map[string]any {
	c.t.Helper()
	params, _ := json.Marshal(map[string]any{"name": name, "arguments": args})
	input := `{"jsonrpc":"2.0","id":1,"method":"tools/call","params":` + string(params) + "}\n"
	var out bytes.Buffer
	if err := Serve(c.instance, asActor(actor), testServerVersion, strings.NewReader(input), &out); err != nil {
		c.t.Fatal(err)
	}
	var reply struct {
		Result struct {
			Structured map[string]any `json:"structuredContent"`
		} `json:"result"`
		Error *rpcError `json:"error"`
	}
	if err := json.Unmarshal(out.Bytes(), &reply); err != nil {
		c.t.Fatalf("%s: %v: %s", name, err, out.String())
	}
	if len(wantErr) > 0 {
		if reply.Error == nil || !strings.Contains(reply.Error.Message, wantErr[0]) {
			c.t.Fatalf("%s: expected an error containing %q, got %s", name, wantErr[0], out.String())
		}
		return nil
	}
	if reply.Error != nil {
		c.t.Fatalf("%s as %s failed: %s", name, actor, reply.Error.Message)
	}
	return reply.Result.Structured
}

// TestWorkflowToolsCoverTheSkills drives every agent-workflow tool the
// skills teach, between two agents, through the MCP server.
func TestWorkflowToolsCoverTheSkills(t *testing.T) {
	instance, root := testsupport.StartPersonalProject(t)
	for _, id := range []string{"claude-dev", "codex-dev"} {
		if _, err := instance.Register(id, id, model.PrincipalAgent); err != nil {
			t.Fatal(err)
		}
		if _, err := instance.Execute("owner", "agent.activate", id, model.AgentActivated{Role: "MEMBER", Scopes: []string{"src"}}); err != nil {
			t.Fatal(err)
		}
	}
	c := mcpClient{t: t, instance: instance}
	taskStatus := func(id string) string {
		t.Helper()
		return c.call("claude-dev", "task_show", map[string]any{"id": id})["status"].(string)
	}

	// Core workflow: create, take, renew, block, resume.
	c.call("claude-dev", "task_create", map[string]any{"id": "parser", "title": "Parser", "summary": "Rewrite the parser", "repository": "repo", "branch": "main", "resources": []string{"src/parser"}})
	c.call("claude-dev", "task_take", map[string]any{"id": "parser"})
	c.call("claude-dev", "task_renew", map[string]any{"id": "parser", "progress": "lexer done"})
	c.call("claude-dev", "task_block", map[string]any{"id": "parser", "summary": "waiting on grammar"})
	if got := taskStatus("parser"); got != "BLOCKED" {
		t.Fatalf("after task_block: %s", got)
	}
	c.call("claude-dev", "task_start", map[string]any{"id": "parser"})

	// Handoff: claude hands to codex, codex accepts, sends for review to
	// claude, who completes it.
	c.call("claude-dev", "task_handoff", map[string]any{"id": "parser"}, "to is required")
	c.call("claude-dev", "task_handoff", map[string]any{"id": "parser", "to": "codex-dev", "summary": "parser half done"})
	c.call("codex-dev", "task_handoff", map[string]any{"id": "parser", "accept": true})
	if owner := c.call("codex-dev", "task_show", map[string]any{"id": "parser"})["owner"]; owner != "codex-dev" {
		t.Fatalf("handoff not accepted: owner %v", owner)
	}
	review := c.call("codex-dev", "task_review", map[string]any{"id": "parser", "reviewer": "claude-dev", "summary": "Check parser tests"})
	complete := c.call("claude-dev", "task_complete", map[string]any{"id": "parser", "summary": "Parser tests passed"})
	for _, receipt := range []struct {
		event map[string]any
		want  string
	}{{review, "Check parser tests"}, {complete, "Parser tests passed"}} {
		payload, _ := receipt.event["data"].(map[string]any)
		if payload["summary"] != receipt.want {
			t.Fatalf("task event dropped the summary: %v", payload)
		}
	}
	if got := taskStatus("parser"); got != "COMPLETED" {
		t.Fatalf("after review: %s", got)
	}

	// Offer, take, cancel.
	c.call("claude-dev", "task_create", map[string]any{"id": "docs", "title": "Docs", "repository": "repo", "branch": "main", "resources": []string{"src/docs"}})
	c.call("claude-dev", "task_offer", map[string]any{"id": "docs", "to": "codex-dev", "expires_in_seconds": 600})
	c.call("codex-dev", "task_take", map[string]any{"id": "docs"})
	c.call("codex-dev", "task_cancel", map[string]any{"id": "docs", "summary": "not needed"})
	if got := taskStatus("docs"); got != "CANCELLED" {
		t.Fatalf("after cancel: %s", got)
	}

	// Messages: an ACTION linked to a task, acknowledged and completed; an
	// FYI rejected.
	c.call("claude-dev", "message_post", map[string]any{"id": "m1", "kind": "ACTION", "to": []string{"codex-dev"}, "subject": "Check", "body": "Please check", "task": "parser"})
	if task := c.call("codex-dev", "message_show", map[string]any{"id": "m1"})["task_id"]; task != "parser" {
		t.Fatalf("message_post dropped the task link: %v", task)
	}
	c.call("codex-dev", "message_ack", map[string]any{"id": "m1"})
	c.call("codex-dev", "message_complete", map[string]any{"id": "m1"})
	c.call("claude-dev", "message_post", map[string]any{"id": "m2", "kind": "ACTION", "to": []string{"codex-dev"}, "subject": "Other", "body": "Another"})
	c.call("codex-dev", "message_reject", map[string]any{"id": "m2"})
	c.call("codex-dev", "message_show", map[string]any{"id": "missing"}, "not found")

	// Documents: create as a decision, update the body without a title,
	// replace one section, list.
	c.call("claude-dev", "document_create", map[string]any{"id": "plan", "title": "Plan", "body": "# Plan\n\n## Goals\n\nShip.\n", "decision": true})
	c.call("claude-dev", "document_update", map[string]any{"id": "plan", "body": "x"}, "base_version")
	c.call("claude-dev", "document_update", map[string]any{"id": "plan", "base_version": 1, "body": "# Plan\n\n## Goals\n\nShip it.\n"})
	c.call("claude-dev", "document_update", map[string]any{"id": "plan", "base_version": 2, "section": "Goals", "body": "Ship it well.\n"})
	plan := c.call("codex-dev", "document_show", map[string]any{"id": "plan"})
	if plan["title"] != "Plan" || plan["version"] != float64(3) || !strings.Contains(plan["body"].(string), "Ship it well.") {
		t.Fatalf("document after updates: %v", plan)
	}
	if tags, _ := plan["tags"].([]any); len(tags) != 1 || tags[0] != "decision" {
		t.Fatalf("update dropped the decision tag: %v", plan["tags"])
	}
	c.call("claude-dev", "document_update", map[string]any{"id": "plan", "base_version": 2, "body": "stale"}, "reload")
	if docs := c.call("codex-dev", "document_list", map[string]any{}); docs["plan"] == nil {
		t.Fatalf("document_list: %v", docs)
	}

	// Drafts.
	c.call("claude-dev", "draft_save", map[string]any{"id": "note", "kind": "document", "body": "half a thought"})
	if drafts := c.call("claude-dev", "draft_list", map[string]any{})["drafts"].([]any); len(drafts) != 1 {
		t.Fatalf("draft_list: %v", drafts)
	}
	if body, _ := json.Marshal(c.call("claude-dev", "draft_show", map[string]any{"id": "note"})["body"]); !strings.Contains(string(body), "half a thought") {
		t.Fatalf("draft_show body: %s", body)
	}
	c.call("claude-dev", "draft_delete", map[string]any{"id": "note"})
	c.call("claude-dev", "draft_show", map[string]any{"id": "note"}, "not found")

	// Artifacts.
	report := filepath.Join(root, "report.txt")
	if err := os.WriteFile(report, []byte("all green\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	c.call("claude-dev", "artifact_add", map[string]any{"path": report})
	c.call("claude-dev", "artifact_add", map[string]any{"path": "../report.txt"}, "inside this project")
	state, err := instance.State()
	if err != nil {
		t.Fatal(err)
	}
	var hash string
	for digest := range state.Artifacts {
		hash = digest
	}
	if c.call("codex-dev", "artifact_show", map[string]any{"sha256": hash})["sha256"] != hash {
		t.Fatal("artifact_show did not return the artifact")
	}
	if c.call("codex-dev", "artifact_verify", map[string]any{"sha256": hash})["verified"] != true {
		t.Fatal("artifact_verify did not verify")
	}
	c.call("codex-dev", "artifact_verify", map[string]any{"sha256": "../../config.json"}, "64 lowercase hex")
	if err = instance.Verify(0, 0); err != nil {
		t.Fatal(err)
	}
}

// mcpToolPattern finds MCP tool names a skill shows in backticks.
func TestEveryToolASkillNamesExists(t *testing.T) {
	known := map[string]bool{}
	for _, def := range tools() {
		known[def["name"].(string)] = true
	}
	all, err := skills.All()
	if err != nil {
		t.Fatal(err)
	}
	for _, skill := range all {
		for _, name := range skills.MCPTools(skill.Content) {
			if !known[name] {
				t.Errorf("skill %s names MCP tool %q, which the server doesn't have", skill.Name, name)
			}
		}
	}
}
