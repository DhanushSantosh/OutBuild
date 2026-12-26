package app

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"

	"github.com/DhanushSantosh/OutBuild/internal/controlplane"
	"github.com/DhanushSantosh/OutBuild/internal/service"
	"github.com/spf13/cobra"
	"golang.org/x/term"
)

// promptProtocolVersion is the structured prompt protocol of RFC 0054. The Mac
// app gives a command a private pseudo-terminal as standard input and passes
// --prompt-protocol. Prompts are then written to that terminal as events
// instead of text, and standard output holds only the JSON envelope.
//
// The terminal requirement is the same one promptPassphrase has: a caller with
// only a pipe is refused.
const promptProtocolVersion = 1

// promptRecordSeparator starts every event, so a reader can tell an event from
// anything else that reaches the terminal.
const promptRecordSeparator = 0x1e

const (
	promptPassphraseKind    = "passphrase"
	promptNewPassphraseKind = "new_passphrase"
	promptConfirmKind       = "confirm_passphrase"
	promptDeleteKind        = "confirm_project_delete"
)

func supportedPromptProtocols() []int {
	if !promptProtocolSupported {
		return []int{}
	}
	return []int{promptProtocolVersion}
}

type promptEvent struct {
	Version        int    `json:"v"`
	Event          string `json:"event"`
	Kind           string `json:"kind,omitempty"`
	Step           int    `json:"step,omitempty"`
	ProjectID      string `json:"project_id"`
	Actor          string `json:"actor"`
	Action         string `json:"action"`
	Target         string `json:"target"`
	IdempotencyKey string `json:"idempotency_key,omitempty"`
	Path           string `json:"path,omitempty"`
	RuntimeMode    string `json:"runtime_mode,omitempty"`
	AuthorityURL   string `json:"authority_url,omitempty"`
}

type promptSession struct {
	terminal *os.File
	step     int
}

func openPromptSession(cmd *cobra.Command, version int, jsonOutput bool) (*promptSession, error) {
	refuse := func(message string) (*promptSession, error) {
		return nil, &controlplane.Error{Code: controlplane.CodeValidation, Message: message}
	}
	switch {
	case version != promptProtocolVersion || !promptProtocolSupported:
		return refuse(fmt.Sprintf("prompt protocol %d is not supported by this version of OutBuild", version))
	case !jsonOutput:
		return refuse("--prompt-protocol requires --json")
	case cmd.Name() == "mcp" || cmd.Name() == "tui":
		return refuse("--prompt-protocol is not available for " + cmd.Name())
	case !term.IsTerminal(int(os.Stdin.Fd())):
		return refuse("--prompt-protocol requires a terminal on standard input")
	}
	return &promptSession{terminal: os.Stdin}, nil
}

func (p *promptSession) write(event promptEvent) error {
	event.Version = promptProtocolVersion
	line, err := json.Marshal(event)
	if err != nil {
		return err
	}
	line = append(append([]byte{promptRecordSeparator}, line...), '\n')
	_, err = p.terminal.Write(line)
	return err
}

// ask turns echo off, announces the prompt and reads one line. The event is
// the caller's only signal to answer, so an answer can never be echoed.
func (p *promptSession) ask(event promptEvent) (string, error) {
	descriptor := int(p.terminal.Fd())
	restore, err := disableEcho(descriptor)
	if err != nil {
		return "", err
	}
	defer restore()
	p.step++
	event.Event, event.Step = "prompt", p.step
	if err = p.write(event); err != nil {
		return "", err
	}
	answer, err := term.ReadPassword(descriptor)
	if err != nil {
		return "", err
	}
	if len(answer) == 0 {
		return "", errors.New("the prompt was answered with an empty value")
	}
	return string(answer), nil
}

func signingEvent(request service.SigningContext) promptEvent {
	return promptEvent{ProjectID: request.ProjectID, Actor: request.Actor, Action: request.Action, Target: request.Target}
}

// Passphrase implements service.SigningSession.
func (p *promptSession) Passphrase(request service.SigningContext) (string, error) {
	event := signingEvent(request)
	event.Kind = promptPassphraseKind
	return p.ask(event)
}

// Submitting implements service.SigningSession.
func (p *promptSession) Submitting(request service.SigningContext, idempotencyKey string) error {
	event := signingEvent(request)
	event.Event, event.IdempotencyKey = "submitting", idempotencyKey
	return p.write(event)
}

func (p *promptSession) newPassphrase(request service.SigningContext) (string, error) {
	event := signingEvent(request)
	event.Kind = promptNewPassphraseKind
	first, err := p.ask(event)
	if err != nil {
		return "", err
	}
	event.Kind = promptConfirmKind
	second, err := p.ask(event)
	if err != nil {
		return "", err
	}
	if first != second {
		return "", errPassphraseMismatch
	}
	return first, nil
}

func (p *promptSession) confirmDeletion(actor string, target service.DeletionTarget) (string, error) {
	return p.ask(promptEvent{
		Kind: promptDeleteKind, ProjectID: target.ProjectID, Actor: actor, Action: "project.delete", Target: target.ProjectID,
		Path: target.Root, RuntimeMode: target.RuntimeMode, AuthorityURL: target.AuthorityURL,
	})
}

// newPassphrase collects a new elevated-key passphrase for the signing actor.
func (c *cli) newPassphrase() (string, error) {
	if c.prompts == nil {
		return promptNewPassphrase(c.actor)
	}
	cfg, err := c.svc.Store.Config()
	if err != nil {
		return "", err
	}
	return c.prompts.newPassphrase(service.SigningContext{
		ProjectID: cfg.ProjectID, Actor: c.actor, Action: "agent.elevate-key", Target: c.actor,
	})
}
