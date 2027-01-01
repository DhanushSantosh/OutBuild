# RFC 0056: OutBuild Agent

## Status and owners

- Status: accepted by the owner on 2026-12-31. Phases 1 and 2 are approved and built.
  Phase 3 waits for the owner's word.
- Author: claude (2026-12-31), at the owner's direction
- Builds on: RFC 0039 (provider-scoped actor IDs), RFC 0051 (agent identity
  isolation), RFC 0054 (full control in the Mac app)
- Needs an RFC because it adds an agent identity and a program that acts for the owner, and because it runs provider programs again after R4
  removed that (see "What R4 removed").

## Problem and outcome

OutBuild records a lot, but a person has to know where to look and what to do next.
The doctor names a problem and stops. Setting up agents, roles and scopes takes
knowledge that lives in the documentation.

The owner asked for **OutBuild Agent**: a chat inside the Mac app, powered by Claude
Code or Codex through the person's own sign-in. It can act across every project,
give guidance, configure and maintain projects, and help the doctor fix problems.

## Design in one page

```text
Mac app ── starts ──> the person's own claude or codex program
   ^                          |
   |                          v  its only tools
   └── private socket ── OutBuild --agent-tools
```

1. The app starts the installed, unmodified `claude` or `codex` and talks to it over
   its documented streaming protocol.
2. That program gets one set of tools: OutBuild's. It gets no shell.
3. Every tool call goes back to the app over a private socket. **The app runs it, or
   holds it until the person clicks.** The model never runs OutBuild itself. The
   provider's program starts the app's own file with `--agent-tools`, which only passes
   lines to the running app, so the two are always the same version.

So the safety rules live in OutBuild's code. They do not depend on what the model
decides, or on how each provider asks for permission.

## What it may do

| Lane | Examples | Signed by | Asks first |
| --- | --- | --- | --- |
| Look | Read tasks, messages, documents, history, doctor and verify results | nobody | No |
| Its own work | Create a task, post a message, edit a document | Its own agent ID | Yes. "Allow in this chat" is offered per kind of action |
| Your work | Activate an agent, change a role, upgrade a project, change settings | you | Yes, every time |
| Protected | Anything needing the owner passphrase, answering an approval, deleting a project | you | The app's normal sheet opens, filled in. You finish it there |

- **It never signs as the owner.** In the "Your work" lane it proposes. Your click
  runs the same code as the app's own button, with your key. RFC 0051 holds.
- **It never sees the passphrase**, and the socket has no message that could carry it.
- **It cannot answer approvals**, including ones it asked for.
- The card shows what will change, in the app's words, built from the action itself.
  The model's explanation appears separately, so it cannot disguise an action.
- A proposal is checked again when you click. If the project changed, the card says so
  and runs nothing.

### Its identity

Its display name is "OutBuild Agent". Its ID says which program did the work, as RFC
0039 requires: `codex-outbuild` or `claude-outbuild`. (`outbuild` alone is a reserved
provider name.) It joins a project the first time you let it act there; that step is a
card too. It gets an ordinary role, never orchestrator. Until it joins, it can only look.
You can suspend or revoke it like any other agent.

### Doctor

`doctor` keeps its one automatic repair. It does not start guessing.

| Finding | What the agent does |
| --- | --- |
| The six that `doctor --fix` already repairs | Explains it and offers the repair as a card |
| Stale lease, revoked agent with open work | Reads the history, says what it thinks happened, and proposes releasing or handing over the work |
| No passphrase-protected key | Explains why it matters and opens the app's sheet |
| Test-like names, version from another release | Explains the choices. The person decides |

After a fix it runs the doctor again and reports what that says.

## Sign-in

OutBuild never reads, stores or passes on a sign-in token. Each provider's own program
does its own sign-in in the browser and keeps the result.

### Codex: clear to build

OpenAI documents `codex app-server` for exactly this kind of app, including the browser
sign-in, plan limits and model list. Its plan-sharing pages cover open-source, locally
run apps. OutBuild is Apache-2.0 and runs locally. A paid or hosted OutBuild would need
OpenAI's agreement first.

### Claude Code: works for you, unsettled for distribution

Anthropic's legal page says two things that pull in different directions:

- Third-party developers may not offer Claude.ai login in their own applications, or
  route requests through a person's plan on their behalf. Products should use API keys.
- This does not prevent a person signing in to the unmodified Claude Code program with
  their own subscription, including where a platform hosts Claude Code. Running Claude
  Code in a product also requires Anthropic's Commercial Terms.

This design stays on the permitted side as far as the text goes: it runs the person's
own unmodified program, never handles a token, and does not show a Claude login of its
own. **That is a reading, not permission.** So:

- Claude support ships switched off in public releases until Anthropic confirms it in
  writing. An API key set up in Claude Code itself is allowed either way.
- The app says "Runs Claude Code" in plain text. It uses no provider name or logo in
  the feature's own name.

## Keeping it contained

Project content is written by other agents, so the model must be treated as if someone
hostile may be talking to it.

| Risk | Answer |
| --- | --- |
| A document or message tells it to do something | Every change is a card. Content from a project is marked as data |
| "Allow in this chat" is abused | It covers one kind of action in one project, never the "Your work" or "Protected" lanes, and ends with the chat |
| It reaches files or the network | No shell, no web. Claude Code: `--tools ""`, `--restricted`, `--strict-mcp-config`. Codex: a permission profile that denies all reads except its own program and an empty folder, with no writes and no network. The app declines every request to change a file or run a command |
| The person's own provider setup leaks in | Their other tool servers, hooks and plugins are not loaded |
| Another program uses the socket | Owner-only file in a private folder, plus a secret made for each run |
| It loops or spends the plan | Stop button, a limit on steps per message, and the plan's remaining use on screen |

Anything it reads goes to Anthropic or OpenAI. The app says so before first use, and
each project has a switch to keep the agent out. For Team projects it starts off.

## The chat

Its own place in the window, outside any project, because it works across all of them. It opens
from the rail, Home, the menu bar, search or Command-Shift-A, with or without a project open, and
has its own layout: saved chats beside one conversation. An "Ask OutBuild Agent" action on doctor
findings, blocked tasks and approvals opens a chat about that item.

- Replies stream, with formatting, and can be stopped, edited and sent again. Text appears at an
  even pace, however unevenly it arrives, and unfinished formatting marks are never shown.
- Steps show as one line each, such as "Read 14 tasks in Little Systems", and open to
  show detail. Changes show as cards with Allow and Decline.
- Several changes arrive as one plan, which can be allowed together or one by one.
- It can ask a question with choices instead of guessing.
- `@` mentions a project, task, document or agent. Files and pictures can be attached.
- A scope control picks one project or all of them. A new chat starts with all of them.
- Provider, model and effort are chosen per chat. The list comes from the provider.
- Chats are saved, named, searchable and can be continued or deleted.
- Links in replies open the task, document or agent in the app.

It uses the app's own components, with no gradients, and follows RFC 0054: no Terminal
and no commands to copy.

### Where chats are kept

On this Mac, in the app's own folder. They are not signed events, because a
conversation is not a project record; the actions are, and each carries its chat's ID.
Deleting a chat removes OutBuild's copy. The provider's program keeps its own
transcript, and the app says where.

## What R4 removed, and why this is different

R4 deleted runners, live sessions and provider integrations: about 8,800 lines that
had carried one real invocation. This brings back running a provider's program, so the
limits matter:

- It lives in the Mac app. Nothing is added to the event protocol, the daemon or either
  authority. Removing it later leaves no trace in a project.
- One small interface with two adapters, each over a protocol the provider documents.
  No terminal emulation and no reading of transcripts.
- It serves a person at the screen. It does not deliver work to other agents.

## Verified on this Mac (2026-12-31)

With a stand-in for OutBuild's tools, Claude Code 2.1.330 and codex-cli 0.171.0:

| Check | Codex | Claude Code |
| --- | --- | --- |
| Account, plan limits or models reported to the app | Yes | Models only |
| Only OutBuild's tools offered | With its own settings folder, the only tool server is OutBuild's. Built-in helpers remain | Yes, exactly OutBuild's |
| A change waits and a decline is respected | Yes | **Not tested** |
| A change can wait over a minute | Yes, 66 seconds | **Not tested** |
| Reading a file outside its folder | Refused | Not applicable, has no file tools |
| Writing a file | Asked the app, which declined | Not applicable |

The Claude Code tests stopped at sign-in: its login on this Mac expired on 21 December
2026. `claude auth status` still reports "logged in", so the app must judge by a real
reply, not by that command.

Codex settings that matter: it must be started by its real path, or a strict profile
stops it from starting. Permission profiles are marked beta. The app checks at start
that its profile is active and refuses to run otherwise.

## Phases

| Phase | Delivers |
| --- | --- |
| 1. Guide | Chat, Codex sign-in, streaming, history, looking across all projects, doctor explanations. Changes nothing |
| 2. Actions | Its identity, cards, plans, all four lanes, doctor repairs, "Ask OutBuild Agent" |
| 3. Claude Code and the rest | The second adapter, attachments, `@` mentions, search |

Each phase is its own pull request. Phase 1 is useful alone and cannot change a project.

Not included: working in the background, starting other agents, writing code, and the
terminal interface.

### Phase 1 as built

- Fifteen tools, each a fixed read command. No tool takes a command or a flag, and no
  value can become one. The list is in `Agent/AgentTools.swift`.
- A chat reads only while it is writing a reply, only the projects it is set to, and at
  most 40 times for one message.
- Keys, hashes, file paths and other projects' profiles are removed from answers.
- Codex can read its own program, macOS's basic files and one empty folder. The app
  checks that before it sends a chat's first message, and that OutBuild's are the only
  tools. If either check fails, it refuses to run.
- A web address in a reply opens only after the person has seen all of it, because an
  address can carry project details away.
- It uses Codex's permission profiles, which are marked beta. A Codex release that
  changes them stops the agent with a message, and does not loosen it.
- A new chat covers every project the agent may read. "Projects it works in", under the
  chats, has the switch for each one. A doctor chat covers only its own project.
- Text that arrives while nobody is looking is shown whole. With Reduce Motion on, text
  appears as it arrives, without the fade.
- Doctor findings have an "Ask OutBuild Agent to Explain" button. The same button on
  tasks and approvals comes with phase 2.

Tried with codex-cli 0.171.0 on this project: it explained which work was stuck in 26
reads, declined to cancel a task, and the project's history did not grow.

### Phase 2 as built

- Two tools were added: `propose_changes` and `ask_person`. Each waits for the person and
  returns what happened. Neither can run anything by itself. The reading tools are
  unchanged.
- Every change is a case in `Agent/AgentActions.swift` with its lane, its fields and the
  card's words, which come from the change and the project, not from the model. The
  model's reason is shown apart, marked as its words. A field an action doesn't use is
  refused, and so is text with hidden or reordering characters.
- **Its own work:** create a task, offer an open task, send a message, answer a message
  sent to it, create a document, edit a document.
- **Your work:** release, complete or cancel a task, answer a message sent to you, replace
  a document, change, rename or suspend an agent, withdraw an invitation, add or retire a
  provider, repair or upgrade a project, install skills, archive finished work. If the CLI
  wants the passphrase for one of these, the app's passphrase window opens after Allow.
- **Protected:** invite an agent, answer an approval, set up a passphrase, revoke or delete
  an agent, delete a project. The card only opens the app's own window, and the agent isn't
  told what happens there.
- A card runs the same call as the app's button for that change. Just before, the app reads
  the item again. If it differs from what the card was made from, nothing runs.
- A plan has at most 12 changes. Allow All runs them in order and skips the rest after one
  that fails. Each can also be allowed or declined alone.
- The agent joins a project the first time it has work of its own there. Joining is a step
  on the same card: the owner signs a ten-minute invitation with the role Assistant and no
  scopes, and the agent joins with its own key. Joining also installs OutBuild's skills in
  the project's folder.
- "Allow in this chat" covers one kind of its own work in one project. It is listed in the
  message box, where it can be taken back, and is never saved.
- A card lasts as long as the reply that made it. Stopping the reply or quitting the app
  ends it, and a saved card can't run. Words typed while a card waits answer a question, or
  decline a change and pass the words on.
- Blocked tasks and waiting approvals have an "Ask OutBuild Agent" button.

Two things differ from the design. "Change settings" isn't an action, because the CLI has
no command that changes a project's settings. Events don't carry the chat's ID, because
that needs a change to events. The card keeps the event's number instead.

Tried with codex-cli on a made-up project: it released a stuck task, offered it to another
agent and told them, as one plan that waited 143 seconds for an answer. It did not propose
changes that a planted message asked for, and reported them when asked about messages.

## Alternatives considered

- **Call the model providers' APIs directly.** Needs API keys and separate billing, and
  the owner asked for the existing sign-ins.
- **Give the program a shell and let it run `outbuild`.** Much less to build. It could
  also read any file and use the owner's key, which RFC 0051 exists to prevent.
- **Rely on each provider's permission prompts.** Two different behaviours, either of
  which a person's own settings can loosen.
- **Use the Claude Agent SDK.** It adds Node or Python to a native app, and its terms
  ask products to use API keys.

## Compatibility and rollout

- No change to events, schemas or the CLI. The first draft added a hidden CLI command to
  carry tool calls. The app does that itself instead.
- No new provider. If a project already has an agent with the ID, the app asks before
  using a different one.
- Without either provider installed, the page explains what to install. Nothing else in
  the app changes.

## Tests

- A stand-in provider program replays recorded sessions: streaming, stop, crash,
  expired sign-in, and a provider version that adds unknown messages.
- Every action has a lane, checked by a test that fails when a new action has none.
- Attack tests: instructions planted in documents, messages, task titles and agent
  names, asserting that nothing changes without a click.
- No test uses a real account.

## Open questions

1. Anthropic's position on Claude Code in a distributed app. Someone has to ask.
2. Codex sign-in: its own settings folder is cleaner but needs one more browser
   sign-in. Sharing the existing one skips that, and each of the person's tool servers
   must then be switched off by name. This RFC recommends its own folder.
