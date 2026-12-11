// Package protocoltest holds scenarios shared by the authorities' tests.
package protocoltest

import (
	"time"

	"github.com/DhanushSantosh/OutBuild/internal/model"
)

// Step is one signed command and whether full-state validation accepts it.
type Step struct {
	Actor, Type, ID string
	Payload         any
	Accepted        bool
}

// BoundedScenario exercises every command type protocol.MutationScope
// bounds, with rejections as well as acceptances. It also runs offers,
// claims and takes, which load the whole state, so the authorities' check
// of stored state against a replay covers their writes too. It expects an ACTIVE
// OWNER "owner" and ACTIVE members "claude-candidate" and "codex-reviewer",
// both scoped to "src".
func BoundedScenario() []Step {
	task := func(title string) model.TaskCreated {
		return model.TaskCreated{Title: title, Repository: "local", Branch: "dev", Resources: []string{"src"}}
	}
	return []Step{
		{"owner", "task.create", "t1", task("one"), true},
		{"owner", "task.create", "t1", task("again"), false},
		{"claude-candidate", "task.start", "t1", model.TaskStatus{}, false},
		{"claude-candidate", "task.claim", "t1", model.TaskClaimed{}, true},
		{"claude-candidate", "task.start", "t1", model.TaskStatus{}, true},
		{"claude-candidate", "task.renew", "t1", model.TaskRenewed{Progress: "halfway"}, true},
		{"codex-reviewer", "task.renew", "t1", model.TaskRenewed{Progress: "not mine"}, false},
		{"claude-candidate", "message.post", "m1", model.MessagePosted{Kind: "ACTION", To: []string{"owner"}, TaskID: "t1", Subject: "look", Body: "b"}, true},
		{"claude-candidate", "message.post", "m2", model.MessagePosted{Kind: "FYI", To: []string{"ghost"}, Subject: "s", Body: "b"}, false},
		{"owner", "message.ack", "m1", model.MessageResponse{Response: "ACKNOWLEDGED"}, true},
		{"codex-reviewer", "message.ack", "m1", model.MessageResponse{Response: "ACKNOWLEDGED"}, false},
		{"owner", "message.complete", "m1", model.MessageResponse{Response: "COMPLETED"}, true},
		{"claude-candidate", "task.review", "t1", model.TaskStatus{Reviewer: "claude-candidate"}, false},
		{"claude-candidate", "task.review", "t1", model.TaskStatus{Reviewer: "ghost"}, false},
		{"claude-candidate", "task.review", "t1", model.TaskStatus{Reviewer: "codex-reviewer"}, true},
		{"claude-candidate", "task.complete", "t1", model.TaskStatus{}, false},
		{"codex-reviewer", "task.complete", "t1", model.TaskStatus{Summary: "reviewed"}, true},
		{"owner", "task.create", "t2", task("two"), true},
		{"claude-candidate", "task.claim", "t2", model.TaskClaimed{}, true},
		{"claude-candidate", "task.start", "t2", model.TaskStatus{}, true},
		{"claude-candidate", "task.block", "t2", model.TaskStatus{Summary: "waiting"}, true},
		{"claude-candidate", "task.handoff", "t2", model.TaskHandoff{To: "codex-reviewer", Summary: "yours"}, true},
		{"owner", "task.handoff.accept", "t2", model.TaskStatus{}, false},
		{"codex-reviewer", "task.handoff.accept", "t2", model.TaskStatus{}, true},
		{"claude-candidate", "task.release", "t2", model.TaskStatus{}, false},
		{"codex-reviewer", "task.release", "t2", model.TaskStatus{}, true},
		{"owner", "task.cancel", "t2", model.TaskStatus{}, true},
		{"owner", "task.create", "t3", model.TaskCreated{Title: "three", Repository: "local", Branch: "dev", Resources: []string{"src/three"}}, true},
		{"owner", "task.offer", "t3", model.TaskOffered{To: "codex-reviewer", ExpiresAt: time.Now().UTC().Add(time.Hour)}, true},
		{"codex-reviewer", "task.claim", "t3", model.TaskClaimed{}, true},
		{"owner", "task.create", "t4", model.TaskCreated{Title: "four", Repository: "local", Branch: "dev", Resources: []string{"src/four"}}, true},
		{"claude-candidate", "task.take", "t4", model.TaskClaimed{}, true},
		{"claude-candidate", "task.take", "t3", model.TaskClaimed{}, false},
		{"owner", "document.create", "d1", model.DocumentPayload{Title: "Plan", Body: "# Plan\n\n## A\none\n\n## B\ntwo\n"}, true},
		{"owner", "document.create", "d1", model.DocumentPayload{Title: "Dup", Body: "x"}, false},
		{"owner", "document.patch", "d1", model.DocumentPayload{SectionPatch: &model.DocumentSectionPatch{Heading: "A", Body: "uno\n", BaseVersion: 1}}, true},
		{"owner", "document.patch", "d1", model.DocumentPayload{SectionPatch: &model.DocumentSectionPatch{Heading: "B", Body: "stale\n", BaseVersion: 1}}, false},
		{"owner", "document.create", "d3", model.DocumentPayload{Title: "Notes", Body: "one\ntwo\nthree\n"}, true},
		{"owner", "document.edit", "d3", model.DocumentPayload{Title: "Notes", BodyEdit: editOf("one\ntwo\nthree\n", "one\n2\nthree\n", 1)}, true},
		{"owner", "document.edit", "d3", model.DocumentPayload{Title: "Notes", BodyEdit: editOf("one\ntwo\nthree\n", "stale\n", 1)}, false},
		{"owner", "document.edit", "d3", model.DocumentPayload{Title: "Notes", BodyEdit: editOf("one\n2\nthree\n", "one\n2\n3\n", 2)}, true},
		{"owner", "document.update", "d1", model.DocumentPayload{Title: "Plan v4", Body: "# Plan\n"}, true},
		{"owner", "document.update", "missing", model.DocumentPayload{Title: "x", Body: "y"}, false},
		{"owner", "document.create", "d2", model.DocumentPayload{Title: "Plan 2", Body: "# Plan 2\n"}, true},
		{"owner", "document.supersede", "d1", model.DocumentPayload{ReplacementID: "missing"}, false},
		{"owner", "document.supersede", "d1", model.DocumentPayload{ReplacementID: "d2"}, true},
	}
}

func editOf(current, next string, baseVersion int) *model.DocumentBodyEdit {
	edit, _ := model.DiffDocumentBody(current, next, baseVersion)
	return &edit
}
