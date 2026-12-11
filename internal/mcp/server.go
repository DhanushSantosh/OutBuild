package mcp

import (
	"bufio"
	"encoding/json"
	"fmt"
	"io"
	"strings"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/buildinfo"
	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/failure"
	"github.com/DhanushSantosh/OutBuild/internal/identity"
	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/DhanushSantosh/OutBuild/internal/onboarding"
	"github.com/DhanushSantosh/OutBuild/internal/projectlifecycle"
	"github.com/DhanushSantosh/OutBuild/internal/service"
)

type request struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      any             `json:"id"`
	Method  string          `json:"method"`
	Params  json.RawMessage `json:"params,omitempty"`
}
type response struct {
	JSONRPC string    `json:"jsonrpc"`
	ID      any       `json:"id"`
	Result  any       `json:"result,omitempty"`
	Error   *rpcError `json:"error,omitempty"`
}
type rpcError struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
	Data    any    `json:"data,omitempty"`
}
type callParams struct {
	Name      string         `json:"name"`
	Arguments map[string]any `json:"arguments"`
}

// ProtocolVersion is the MCP protocol version advertised by this server.
const ProtocolVersion = "2025-06-18"

// tool builds one MCP tool descriptor. required defaults to a nil slice
// (Go's zero value for a variadic called with no arguments), which
// json.Marshal renders as "required":null — invalid per JSON Schema, which
// requires "required" to be an array when present. Confirmed live: Claude
// Code's MCP client fetches tools/list successfully but silently rejects
// the whole response ("tools fetch failed" with no further detail) when
// any tool schema has "required":null, since every no-required-args tool
// (status, history, invocation_next, verify) produced exactly that.
func tool(name, description string, properties map[string]any, required ...string) map[string]any {
	if required == nil {
		required = []string{}
	}
	return map[string]any{"name": name, "description": description, "inputSchema": map[string]any{"type": "object", "properties": properties, "required": required, "additionalProperties": false}}
}
func tools() []map[string]any {
	return append([]map[string]any{
		tool("identity", "Show the actor identity bound to this MCP connection: actor, how it was resolved, and the project ID", map[string]any{}),
		tool("get_started", "Learn how to participate in this project right now: your current identity/registration state and the exact next steps", map[string]any{}),
		tool("project_upgrade_status", "Read project compatibility and pending maintenance; this tool never applies an upgrade", map[string]any{}),
		tool("status", "Read the governed project state", map[string]any{}),
		tool("workspace", "Read the workspace summary and open ACTIONs for the connection actor", map[string]any{}),
		tool("message_inbox", "List one page of messages addressed to you, newest posted first; _meta.order gives the order and _meta.next_cursor the next page", map[string]any{
			"unread": map[string]any{"type": "boolean"}, "from": map[string]any{"type": "string"},
			"limit":  map[string]any{"type": "integer", "minimum": 0, "maximum": controlplane.MaxPageSize},
			"cursor": map[string]any{"type": "string"},
		}),
		tool("task_list", "List one page of tasks, most recently updated first; _meta.order gives the order and _meta.next_cursor the next page", map[string]any{
			"status": map[string]any{"type": "array", "items": map[string]any{"type": "string"}},
			"owner":  map[string]any{"type": "string"},
			"limit":  map[string]any{"type": "integer", "minimum": 0, "maximum": controlplane.MaxPageSize},
			"cursor": map[string]any{"type": "string"},
		}),
		tool("history", "Read a bounded page of immutable signed events", map[string]any{
			"cursor": map[string]any{"type": "string"},
			"limit":  map[string]any{"type": "integer", "minimum": 1, "maximum": controlplane.MaxPageSize},
		}),
		tool("task_create", "Create a coordination task", map[string]any{"id": map[string]any{"type": "string"}, "title": map[string]any{"type": "string"}, "summary": map[string]any{"type": "string"}, "risk": map[string]any{"type": "string"}, "repository": map[string]any{"type": "string"}, "branch": map[string]any{"type": "string"}, "resources": map[string]any{"type": "array", "items": map[string]any{"type": "string"}}}, "id", "title", "repository", "branch", "resources"),
		tool("task_claim", "Claim an open task with a protected lease", map[string]any{"id": map[string]any{"type": "string"}}, "id"),
		tool("task_take", "Claim and start a task in one operation", map[string]any{"id": map[string]any{"type": "string"}}, "id"),
		tool("task_release", "Release the lease and reopen a task", map[string]any{"id": map[string]any{"type": "string"}}, "id"),
		tool("task_review", "Send a task to a named reviewer", map[string]any{"id": map[string]any{"type": "string"}, "reviewer": map[string]any{"type": "string"}}, "id", "reviewer"),
		tool("task_complete", "Complete a task as its authorized reviewer or holder", map[string]any{"id": map[string]any{"type": "string"}}, "id"),
		tool("attention", "Show this principal's assignments, offers, reviews and open ACTIONs; each section holds at most limit items and truncated counts the rest", map[string]any{
			"limit": map[string]any{"type": "integer", "minimum": 0, "maximum": controlplane.MaxPageSize},
		}),
		tool("message_post", "Post a typed durable message, or request payload-bound approval for a CONTRACT", map[string]any{"id": map[string]any{"type": "string"}, "kind": map[string]any{"type": "string", "enum": []string{"FYI", "ACTION", "CONTRACT", "BLOCKER", "DECISION"}}, "to": map[string]any{"type": "array", "items": map[string]any{"type": "string"}}, "subject": map[string]any{"type": "string"}, "body": map[string]any{"type": "string"}, "task": map[string]any{"type": "string"}, "request_approval": map[string]any{"type": "boolean"}, "approval_id": map[string]any{"type": "string"}, "approval_reason": map[string]any{"type": "string"}, "approval_expires_seconds": map[string]any{"type": "integer", "minimum": 1}}, "id", "kind", "to", "subject"),
		tool("agent_register", "Register a new agent principal, generating its own fresh signing keypair. Any connection may always self-register (id equal to this connection's own actor). Registering a different id requires this connection's actor to be an active orchestrator or human principal — otherwise rejected. An AGENT id must be <provider> or <provider>-<suffix>, using a provider from provider_list; register a new provider with provider_register first.", map[string]any{
			"id":             map[string]any{"type": "string"},
			"display_name":   map[string]any{"type": "string"},
			"principal_type": map[string]any{"type": "string", "enum": []string{"HUMAN", "AGENT"}},
		}, "id"),
		tool("agent_activate", "Activate a registered agent with a role and scopes. Requires elevated (owner or approved) authorization, exactly like `outbuild agent activate` — this does not loosen that rule, only exposes it over MCP.", map[string]any{
			"id":           map[string]any{"type": "string"},
			"role":         map[string]any{"type": "string"},
			"capabilities": map[string]any{"type": "array", "items": map[string]any{"type": "string"}},
			"scopes":       map[string]any{"type": "array", "items": map[string]any{"type": "string"}},
		}, "id", "role"),
		tool("agent_switch_role", "Switch your own role (self-service, never someone else's) to ORCHESTRATOR or any freeform custom label — never OWNER. Never touches your capabilities or scopes. A switch to ORCHESTRATOR requires a human principal, a pre-approved HUMAN-tier approval, and the elevated key — which MCP cannot supply, so that specific switch is refused here exactly like `agent_activate` already refuses it; use the CLI instead.", map[string]any{
			"role": map[string]any{"type": "string"},
		}, "role"),
		tool("agent_revoke", "Permanently revoke an agent principal — terminal, cannot be reversed or reactivated. The owner principal cannot be revoked. Revoking an orchestrator or any human principal requires an active human principal to call this, unless revoking yourself.", map[string]any{
			"id":     map[string]any{"type": "string"},
			"reason": map[string]any{"type": "string"},
		}, "id"),
		tool("provider_list", "List the agent providers this project accepts: the built-ins and any registered with provider_register, with status and active agents. An AGENT id must be <provider> or <provider>-<suffix>.", map[string]any{}),
		tool("provider_register", "Register (or reactivate) a provider so agents can use <name> or <name>-<suffix> ids. Requires this connection's actor to be the owner or an active orchestrator. Names are 2-24 lower-case letters and digits, no hyphens.", map[string]any{
			"name": map[string]any{"type": "string"}, "display_name": map[string]any{"type": "string"}, "description": map[string]any{"type": "string"},
		}, "name"),
		tool("provider_retire", "Retire a registered provider: new agent registrations under it are refused, existing agents keep working. Built-in providers cannot be retired. Requires the owner or an active orchestrator.", map[string]any{
			"name": map[string]any{"type": "string"}, "reason": map[string]any{"type": "string"},
		}, "name", "reason"),
		tool("verify", "Verify signatures and hash-chain integrity", map[string]any{}),
	}, workflowTools()...)
}

// Serve runs the stdio MCP loop for one connection, bound to resolution's
// actor for every tool call. resolution is threaded through (rather than a
// bare actor string) so the "identity" and "get_started" tools can report
// how the actor was resolved, not just what it is — the same
// identity.ActorResolution the CLI's `profile current` already exposes.
func Serve(s *service.Service, resolution identity.ActorResolution, serverVersion string, in io.Reader, out io.Writer) error {
	scan := bufio.NewScanner(in)
	scan.Buffer(make([]byte, 64*1024), controlplane.MaxCommandBytes)
	enc := json.NewEncoder(out)
	for scan.Scan() {
		var q request
		if e := json.Unmarshal(scan.Bytes(), &q); e != nil {
			_ = enc.Encode(response{JSONRPC: "2.0", ID: nil, Error: &rpcError{Code: -32700, Message: "parse error"}})
			continue
		}
		r, ok := handle(s, resolution, serverVersion, q)
		if !ok {
			continue
		}
		if e := enc.Encode(r); e != nil {
			return e
		}
	}
	return scan.Err()
}

// handle dispatches one request and reports whether a response should be
// sent at all. Per JSON-RPC 2.0, a notification (by MCP convention, any
// method under "notifications/") never receives a response — sending one
// anyway is spec non-compliance that could confuse a strict client's
// response correlation, even though lenient clients tolerate it.
func handle(s *service.Service, resolution identity.ActorResolution, serverVersion string, q request) (response, bool) {
	if strings.HasPrefix(q.Method, "notifications/") {
		return response{}, false
	}
	r := response{JSONRPC: "2.0", ID: q.ID}
	switch q.Method {
	case "initialize":
		r.Result = map[string]any{"protocolVersion": ProtocolVersion, "capabilities": map[string]any{"tools": map[string]any{}}, "serverInfo": map[string]any{"name": "outbuild", "version": serverVersion}}
	case "tools/list":
		r.Result = map[string]any{"tools": tools()}
	case "tools/call":
		var p callParams
		if e := json.Unmarshal(q.Params, &p); e != nil {
			return rpcFail(r, -32602, e), true
		}
		v, e := call(s, resolution, p)
		if e != nil {
			return rpcFail(r, -32000, e), true
		}
		// An ordered list keeps its entity map as structuredContent and
		// carries its order in the result's reserved _meta (RFC 0041), so no
		// entity ID can collide with an "order" key inside the map.
		var meta map[string]any
		if ordered, ok := v.(orderedResult); ok {
			v, meta = ordered.Value, map[string]any{"order": ordered.Order}
			if ordered.NextCursor != "" {
				meta["next_cursor"] = ordered.NextCursor
			}
		}
		b, _ := json.Marshal(v)
		r.Result = map[string]any{"content": []map[string]any{{"type": "text", "text": string(b)}}, "structuredContent": v}
		if meta != nil {
			r.Result.(map[string]any)["_meta"] = meta
		}
	default:
		return rpcFail(r, -32601, fmt.Errorf("method %s not found", q.Method)), true
	}
	return r, true
}

// orderedResult is a list result whose order travels in _meta.order.
type orderedResult struct {
	Value      any
	Order      []string
	NextCursor string
}

func rpcFail(r response, code int, e error) response {
	data := map[string]any{"code": failure.Code(e)}
	// UX-14: keep MCP's error Data as machine-readable as the CLI's own
	// ErrorBody.Details -- see internal/failure's own comment on why this
	// classifier is shared rather than reimplemented per transport.
	if details := failure.Details(e); details != nil {
		data["details"] = details
	}
	r.Error = &rpcError{
		Code: code, Message: e.Error(),
		Data: data,
	}
	return r
}

// No MCP resources/* support is implemented. Considered for surfacing the
// onboarding guide, but rejected: tool-calling is the one capability
// already confirmed live across every MCP host this project targets,
// whereas resource support is inconsistent across hosts and is often
// surfaced to a human picker rather than auto-read by the model — the
// wrong shape for an agent to self-orient with zero human involvement. The
// "get_started" tool below is that entry point instead.
func call(s *service.Service, resolution identity.ActorResolution, p callParams) (any, error) {
	actor := resolution.Actor
	switch p.Name {
	case "identity":
		return resolution, nil
	case "get_started":
		state, e := s.State()
		if e != nil {
			return nil, e
		}
		registered, active, role := onboarding.LookupAgentState(state, actor)
		guide, e := onboarding.Render(onboarding.FromActorResolution(resolution, "outbuild", registered, active, role))
		if e != nil {
			return nil, e
		}
		compatibility, _, compatibilityErr := projectlifecycle.Inspect(s.Store.Root, buildinfo.Version, buildinfo.ResolvedBuildID())
		if compatibilityErr != nil {
			return nil, compatibilityErr
		}
		return map[string]any{
			"identity": resolution, "registered": registered, "active": active, "role": role, "guide": guide,
			"project_compatibility": compatibility,
		}, nil
	case "project_upgrade_status":
		plan, _, e := projectlifecycle.Inspect(s.Store.Root, buildinfo.Version, buildinfo.ResolvedBuildID())
		return plan, e
	case "status":
		return s.State()
	case "workspace":
		return s.Workspace(actor)
	case "message_inbox":
		unread, _ := p.Arguments["unread"].(bool)
		page, e := s.View(actor, model.ViewRequest{View: model.ViewInbox, Unread: unread, From: stringArg(p.Arguments, "from"),
			Limit: intArg(p.Arguments, "limit"), Cursor: stringArg(p.Arguments, "cursor")})
		if e != nil {
			return nil, e
		}
		messages := page.Messages
		if messages == nil {
			messages = map[string]model.Message{}
		}
		return orderedResult{Value: messages, Order: page.Order, NextCursor: page.NextCursor}, nil
	case "task_list":
		page, e := s.View(actor, model.ViewRequest{View: model.ViewTasks, Status: stringsArg(p.Arguments["status"]), Owner: stringArg(p.Arguments, "owner"),
			Limit: intArg(p.Arguments, "limit"), Cursor: stringArg(p.Arguments, "cursor")})
		if e != nil {
			return nil, e
		}
		tasks := page.Tasks
		if tasks == nil {
			tasks = map[string]model.Task{}
		}
		return orderedResult{Value: tasks, Order: page.Order, NextCursor: page.NextCursor}, nil
	case "history":
		limit := 0
		if raw, ok := p.Arguments["limit"].(float64); ok {
			limit = int(raw)
		}
		return s.History(controlplane.PageRequest{Cursor: stringArg(p.Arguments, "cursor"), Limit: limit})
	case "verify":
		if e := s.Verify(0, 0); e != nil {
			return nil, e
		}
		state, e := s.State()
		if e != nil {
			return nil, e
		}
		return map[string]any{"verified": true, "head": state.Integrity.Head, "consistency": state.Integrity.Consistency}, nil
	case "agent_register":
		id := stringArg(p.Arguments, "id")
		if id != actor {
			can, canErr := s.CanSponsorRegistration(actor)
			if canErr != nil {
				return nil, canErr
			}
			if !can {
				return nil, fmt.Errorf("agent_register: registering a different id requires an active orchestrator or human principal (actor: %s)", actor)
			}
			// actor is an active orchestrator or human principal (which
			// includes the project owner by construction, covering the
			// original owner-fallback bootstrap case: a brand-new connection
			// with no dedicated identity yet resolves to the owner, who
			// already qualifies here) -- this is sponsoring a brand-new
			// identity's own self-signed registration, never impersonating
			// an existing one (Register always mints id's own fresh keypair).
		}
		principalType := stringArg(p.Arguments, "principal_type")
		if principalType == "" {
			principalType = "AGENT"
		}
		if principalType != string(model.PrincipalHuman) && principalType != string(model.PrincipalAgent) {
			return nil, fmt.Errorf("agent_register: principal_type must be HUMAN or AGENT")
		}
		return s.Register(id, stringArg(p.Arguments, "display_name"), model.PrincipalType(principalType))
	case "provider_list":
		state, e := s.State()
		if e != nil {
			return nil, e
		}
		listings, order := model.ProviderListings(state)
		return orderedResult{Value: listings, Order: order}, nil
	case "provider_register":
		return s.Execute(actor, "provider.register", strings.ToLower(strings.TrimSpace(stringArg(p.Arguments, "name"))), model.ProviderRegistered{
			DisplayName: stringArg(p.Arguments, "display_name"), Description: stringArg(p.Arguments, "description"),
		})
	case "provider_retire":
		return s.Execute(actor, "provider.retire", strings.ToLower(strings.TrimSpace(stringArg(p.Arguments, "name"))), model.ProviderRetired{
			Reason: stringArg(p.Arguments, "reason"),
		})
	case "agent_activate":
		return s.Execute(actor, "agent.activate", stringArg(p.Arguments, "id"), model.AgentActivated{
			Role: model.Role(stringArg(p.Arguments, "role")), Capabilities: stringsArg(p.Arguments["capabilities"]),
			Scopes: stringsArg(p.Arguments["scopes"]),
		})
	case "agent_switch_role":
		return s.Execute(actor, "agent.switch-role", actor, model.AgentRoleSwitched{
			Role: model.Role(stringArg(p.Arguments, "role")),
		})
	case "agent_revoke":
		return s.Execute(actor, "agent.revoke", stringArg(p.Arguments, "id"),
			model.AgentRevoked{Reason: stringArg(p.Arguments, "reason")})
	case "task_create":
		id, _ := p.Arguments["id"].(string)
		res := stringsArg(p.Arguments["resources"])
		return s.Execute(actor, "task.create", id, model.TaskCreated{Title: stringArg(p.Arguments, "title"), Summary: stringArg(p.Arguments, "summary"), Risk: stringArg(p.Arguments, "risk"), Repository: stringArg(p.Arguments, "repository"), Branch: stringArg(p.Arguments, "branch"), Resources: res})
	case "task_claim":
		return s.Execute(actor, "task.claim", stringArg(p.Arguments, "id"), model.TaskClaimed{})
	case "task_take":
		return s.Execute(actor, "task.take", stringArg(p.Arguments, "id"), model.TaskClaimed{})
	case "task_release":
		return s.Execute(actor, "task.release", stringArg(p.Arguments, "id"), model.TaskStatus{})
	case "task_review":
		return s.Execute(actor, "task.review", stringArg(p.Arguments, "id"), model.TaskStatus{Reviewer: stringArg(p.Arguments, "reviewer")})
	case "task_complete":
		return s.Execute(actor, "task.complete", stringArg(p.Arguments, "id"), model.TaskStatus{})
	case "attention":
		page, err := s.View(actor, model.ViewRequest{View: model.ViewAttention, Limit: intArg(p.Arguments, "limit")})
		if err != nil {
			return nil, err
		}
		return *page.Attention, nil
	case "message_post":
		id := stringArg(p.Arguments, "id")
		payload := model.MessagePosted{Kind: stringArg(p.Arguments, "kind"), To: stringsArg(p.Arguments["to"]), Subject: stringArg(p.Arguments, "subject"), Body: stringArg(p.Arguments, "body"), TaskID: stringArg(p.Arguments, "task")}
		if boolArg(p.Arguments, "request_approval", false) {
			approvalID := stringArg(p.Arguments, "approval_id")
			if approvalID == "" {
				approvalID = "approval-contract-" + id
			}
			seconds := intArg(p.Arguments, "approval_expires_seconds")
			if seconds <= 0 {
				seconds = 86400
			}
			return s.RequestApprovalForOperation(actor, approvalID, "ORCHESTRATOR", "message.post", id, payload, stringArg(p.Arguments, "approval_reason"), time.Duration(seconds)*time.Second)
		}
		return s.Execute(actor, "message.post", id, payload)
	}
	if result, handled, err := callWorkflow(s, actor, p); handled {
		return result, err
	}
	return nil, fmt.Errorf("unknown tool %s", p.Name)
}
func stringArg(m map[string]any, k string) string { v, _ := m[k].(string); return v }
func intArg(m map[string]any, key string) int {
	value, _ := m[key].(float64)
	return int(value)
}
func boolArg(values map[string]any, key string, fallback bool) bool {
	value, found := values[key]
	if !found {
		return fallback
	}
	result, ok := value.(bool)
	return ok && result
}
func stringsArg(v any) []string {
	a, _ := v.([]any)
	o := make([]string, 0, len(a))
	for _, x := range a {
		if s, ok := x.(string); ok {
			o = append(o, s)
		}
	}
	return o
}
