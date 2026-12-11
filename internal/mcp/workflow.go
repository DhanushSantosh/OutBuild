package mcp

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/model"
	"github.com/DhanushSantosh/OutBuild/internal/service"
	"github.com/DhanushSantosh/OutBuild/internal/store"
)

// The agent-workflow tools (RFC 0053): everything the OutBuild skills teach
// an agent to do, so an MCP-only agent never has to shell out. Governance
// (grants, suspensions, keys, approval decisions) stays CLI-only.

var (
	str     = map[string]any{"type": "string"}
	strList = map[string]any{"type": "array", "items": map[string]any{"type": "string"}}
	idOnly  = map[string]any{"id": str}
)

func withSummary(extra map[string]any) map[string]any {
	properties := map[string]any{"id": str, "summary": str}
	for key, value := range extra {
		properties[key] = value
	}
	return properties
}

func workflowTools() []map[string]any {
	return []map[string]any{
		tool("task_show", "Show one task by ID", idOnly, "id"),
		tool("task_start", "Start a claimed task, or resume a blocked one", idOnly, "id"),
		tool("task_renew", "Renew your task's lease, recording progress", map[string]any{"id": str, "progress": str}, "id"),
		tool("task_block", "Mark your task blocked, saying what blocks it", withSummary(nil), "id"),
		tool("task_cancel", "Cancel a task that should not be done", withSummary(nil), "id"),
		tool("task_offer", "Offer a task to another principal; it shows in their attention until it expires", map[string]any{
			"id": str, "to": str, "expires_in_seconds": map[string]any{"type": "integer", "minimum": 1},
		}, "id", "to"),
		tool("task_handoff", "Hand a task you hold to another principal, or accept a handoff made to you (accept: true)", withSummary(map[string]any{
			"to": str, "accept": map[string]any{"type": "boolean"},
		}), "id"),
		tool("message_show", "Show one message by ID", idOnly, "id"),
		tool("message_ack", "Acknowledge a message addressed to you; for an ACTION this accepts it", idOnly, "id"),
		tool("message_complete", "Complete an ACTION you accepted", idOnly, "id"),
		tool("message_reject", "Reject a message addressed to you", idOnly, "id"),
		tool("document_list", "List documents, most recently updated first", map[string]any{}),
		tool("document_show", "Show one document, with its body and current version", idOnly, "id"),
		tool("document_create", "Create a document; decision: true tags it `decision`", map[string]any{
			"id": str, "title": str, "body": str, "tags": strList, "decision": map[string]any{"type": "boolean"},
		}, "id", "title", "body"),
		tool("document_update", "Update a document. Pass base_version from document_show. With section, replace only the section under the heading with that exact text (without the leading #). A title or tags left out keep the current ones.", map[string]any{
			"id": str, "base_version": map[string]any{"type": "integer", "minimum": 1}, "body": str, "section": str, "title": str, "tags": strList,
		}, "id", "base_version", "body"),
		tool("draft_save", "Save a local, non-authoritative draft", map[string]any{
			"id": str, "kind": map[string]any{"type": "string", "enum": []string{"document", "message", "artifact"}}, "body": str,
		}, "id", "kind", "body"),
		tool("draft_list", "List local drafts", map[string]any{"limit": map[string]any{"type": "integer", "minimum": 0}}),
		tool("draft_show", "Show one local draft", idOnly, "id"),
		tool("draft_delete", "Delete one local draft", idOnly, "id"),
		tool("artifact_add", "Store a file in this project as a content-addressed artifact", map[string]any{"path": str}, "path"),
		tool("artifact_show", "Show an artifact's metadata by its SHA-256", map[string]any{"sha256": str}, "sha256"),
		tool("artifact_verify", "Check that a stored artifact still matches its SHA-256", map[string]any{"sha256": str}, "sha256"),
	}
}

// callWorkflow runs an agent-workflow tool. handled is false for any other
// tool name.
func callWorkflow(s *service.Service, actor string, p callParams) (result any, handled bool, err error) {
	args := p.Arguments
	id := stringArg(args, "id")
	status := func(typ string, payload any) (any, bool, error) {
		event, err := s.Execute(actor, typ, id, payload)
		return event, true, err
	}
	switch p.Name {
	case "task_show":
		return lookup(s, id, "tasks", func(st model.State) (any, bool) { v, ok := st.Tasks[id]; return v, ok })
	case "task_start":
		return status("task.start", model.TaskStatus{})
	case "task_renew":
		return status("task.renew", model.TaskRenewed{Progress: stringArg(args, "progress")})
	case "task_block":
		return status("task.block", model.TaskStatus{Summary: stringArg(args, "summary")})
	case "task_cancel":
		return status("task.cancel", model.TaskStatus{Summary: stringArg(args, "summary")})
	case "task_offer":
		ttl := time.Duration(intArg(args, "expires_in_seconds")) * time.Second
		if ttl <= 0 {
			ttl = time.Hour
		}
		return status("task.offer", model.TaskOffered{To: stringArg(args, "to"), ExpiresAt: time.Now().UTC().Add(ttl)})
	case "task_handoff":
		if boolArg(args, "accept", false) {
			return status("task.handoff.accept", model.TaskStatus{Summary: stringArg(args, "summary")})
		}
		if stringArg(args, "to") == "" {
			return nil, true, errors.New("task_handoff: to is required unless accept is true")
		}
		return status("task.handoff", model.TaskHandoff{To: stringArg(args, "to"), Summary: stringArg(args, "summary")})
	case "message_show":
		return lookup(s, id, "messages", func(st model.State) (any, bool) { v, ok := st.Messages[id]; return v, ok })
	case "message_ack", "message_complete", "message_reject":
		return status("message."+strings.TrimPrefix(p.Name, "message_"), model.MessageResponse{})
	case "document_list":
		st, err := s.StateSelection("", "documents")
		if err != nil {
			return nil, true, err
		}
		order := model.SortedIDsBySequence(st.Documents, func(d model.Document) uint64 { return d.UpdatedSequence })
		documents := st.Documents
		if documents == nil {
			documents = map[string]model.Document{}
		}
		return orderedResult{Value: documents, Order: order}, true, nil
	case "document_show":
		return lookup(s, id, "documents", func(st model.State) (any, bool) { v, ok := st.Documents[id]; return v, ok })
	case "document_create":
		tags := stringsArg(args["tags"])
		if boolArg(args, "decision", false) && !contains(tags, "decision") {
			tags = append(tags, "decision")
		}
		return status("document.create", model.DocumentPayload{Title: stringArg(args, "title"), Body: stringArg(args, "body"), Tags: tags})
	case "document_update":
		base := intArg(args, "base_version")
		if base < 1 {
			return nil, true, errors.New("document_update: base_version must be the document's current version")
		}
		if section := stringArg(args, "section"); section != "" {
			if stringArg(args, "title") != "" || args["tags"] != nil {
				return nil, true, errors.New("document_update: a section update keeps the title and tags; leave them out")
			}
			return status("document.patch", model.DocumentPayload{SectionPatch: &model.DocumentSectionPatch{
				Heading: section, Body: stringArg(args, "body"), BaseVersion: base,
			}})
		}
		payload := model.DocumentPayload{Title: stringArg(args, "title"), Body: stringArg(args, "body")}
		if args["tags"] != nil {
			payload.Tags = stringsArg(args["tags"])
		}
		event, err := s.UpdateDocument(actor, id, base, payload)
		return event, true, err
	case "draft_save":
		raw := []byte(stringArg(args, "body"))
		if !json.Valid(raw) {
			raw, _ = json.Marshal(map[string]string{"content": string(raw)})
		}
		kind := strings.ToLower(stringArg(args, "kind"))
		if err := s.SaveDraft(id, kind, raw); err != nil {
			return nil, true, err
		}
		return map[string]any{"id": id, "kind": kind, "authoritative": false}, true, nil
	case "draft_list":
		drafts, err := s.Drafts(intArg(args, "limit"))
		return map[string]any{"drafts": drafts, "authoritative": false}, true, err
	case "draft_show":
		drafts, err := s.Drafts(0)
		if err != nil {
			return nil, true, err
		}
		for _, draft := range drafts {
			if draft.ID == id {
				return draft, true, nil
			}
		}
		return nil, true, fmt.Errorf("draft %q not found", id)
	case "draft_delete":
		if err := s.DeleteDraft(id); err != nil {
			return nil, true, err
		}
		return map[string]any{"id": id, "deleted": true, "authoritative": false}, true, nil
	case "artifact_add":
		event, err := s.AddProjectArtifact(actor, stringArg(args, "path"))
		return event, true, err
	case "artifact_show":
		hash := stringArg(args, "sha256")
		return lookup(s, hash, "artifacts", func(st model.State) (any, bool) { v, ok := st.Artifacts[hash]; return v, ok })
	case "artifact_verify":
		hash := stringArg(args, "sha256")
		if len(hash) != sha256.Size*2 || strings.Trim(hash, "0123456789abcdef") != "" {
			return nil, true, errors.New("artifact_verify: sha256 must be 64 lowercase hex characters")
		}
		content, err := os.ReadFile(filepath.Join(s.Store.Root, store.Runtime, "artifacts", "sha256", hash))
		if err != nil {
			return nil, true, err
		}
		sum := sha256.Sum256(content)
		if hex.EncodeToString(sum[:]) != hash {
			return nil, true, errors.New("artifact hash mismatch")
		}
		return map[string]any{"verified": true, "sha256": hash, "size": len(content)}, true, nil
	}
	return nil, false, nil
}

func lookup(s *service.Service, id, kind string, find func(model.State) (any, bool)) (any, bool, error) {
	if id == "" {
		return nil, true, errors.New("id is required")
	}
	st, err := s.StateSelection(id, kind)
	if err != nil {
		return nil, true, err
	}
	value, ok := find(st)
	if !ok {
		return nil, true, fmt.Errorf("%s %q not found", strings.TrimSuffix(kind, "s"), id)
	}
	return value, true, nil
}

func contains(values []string, want string) bool {
	for _, value := range values {
		if value == want {
			return true
		}
	}
	return false
}
