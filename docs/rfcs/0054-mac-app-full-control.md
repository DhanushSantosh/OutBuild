# RFC 0054: Full control in the Mac app, without Terminal

## Status and owners

- Status: accepted (owner, 2026-12-26), revised after two reviews by codex.
  All three rollout steps are implemented.
- Author: claude (2026-12-26)
- Builds on: RFC 0020 (project deletion), RFC 0050 (providers), RFC 0052
  (join grants and the governance list), RFC 0053 (skills)
- Changes: the "real interactive terminal" wording in `docs/governance.md`
  and `docs/threat-model.md`

## Problem

The Mac app runs most commands itself, but it is not a complete client.

1. **Owner actions stop at the passphrase.** `RequiresElevatedKey` asks for
   the elevated key on most governance actions once the owner has one. The
   app runs the CLI with no terminal, so the CLI refuses to prompt.
   - Approving a HUMAN-tier request, activating or revoking an agent, and
     deleting a project offer "Sign in Terminal" as a way out.
   - Renaming or suspending another agent, and adding or retiring a
     provider, offer nothing. They fail with a passphrase error.
2. **Some features have no control.** Inviting an agent, skills, taking or
   releasing a task, installing an update, upgrading every known project, and
   setting up an elevated key while creating a project.
3. **The app shows terminal material.** It has a CLI command browser with a
   free-text argument field, launchers for the TUI and MCP server, shell
   completions, and command text in labels.

## Decisions (owner, 2026-12-26)

1. The app controls everything itself. It never opens Terminal.
2. Raw CLI commands are for terminal use and do not appear in the app.
3. The elevated-key passphrase is typed in the app.

## Proposed design

### The CLI stays the engine

The app keeps running the installed CLI and reading its JSON. It does not
link signing code, read keys, or decide which key an action needs.

### Passphrase entry

The app gives the CLI process a private pseudo-terminal as standard input.
Standard output and standard error stay ordinary pipes. The CLI still requires
standard input to be a terminal.

The app does not interpret prompt text. It passes a hidden global flag,
`--prompt-protocol 1`, and the CLI then writes each prompt as a structured event
to that same terminal. Text prompts are not printed in this mode, so standard
output holds only the JSON envelope. A CLI without the flag rejects it before
doing anything.

Each event is one line: a record separator byte, a JSON object, a newline.

| Event | Meaning | Fields |
| --- | --- | --- |
| `prompt` | Echo is off and the CLI is ready to read one answer | `kind`, `step` |
| `submitting` | The request is signed and is about to be sent | `idempotency_key` |

Every event also carries the protocol version, project ID, actor, action and
target. Prompt kinds are `passphrase`, `new_passphrase`, `confirm_passphrase` and
`confirm_project_delete`.

1. The person confirms an action in the app. The app freezes the project ID,
   actor, action and target.
2. The app starts the command. Every governance command uses this path, so the
   CLI alone decides whether a passphrase is needed.
3. On a `prompt` event, the app checks that every field matches what it froze and
   that the step is the next one for this command. Then it shows a sheet with the
   action, its effect, the signing identity and a secure field.
4. The app writes the answer only after that event, once per event.
5. The app reads the result from the JSON envelope and the exit status. Both must
   agree.

| Command | Prompts, in order |
| --- | --- |
| Any elevated action | `passphrase` |
| `agent elevate-key`, first time | `new_passphrase`, `confirm_passphrase` |
| `agent elevate-key`, replacement | `new_passphrase`, `confirm_passphrase`, `passphrase` |
| `project delete` | `confirm_project_delete`, `passphrase` |

Rules:

- An unknown, malformed, repeated or mismatched event ends the process. No answer
  is written.
- The passphrase is never an argument, an environment variable, a log line, a
  file or a Keychain item. There is no "remember" option.
- The field is cleared on submit, on cancel, and when the project changes. Swift
  cannot guarantee that every copy in memory is erased.
- The app accepts up to 1,000 bytes and no control characters. The terminal's
  line limit is 1,024 bytes, and a longer answer never completes.
- Only a person's click in the app starts this. The app offers no URL scheme,
  scripting command or other entry point for it.

### Cancelling, retrying and unknown results

- **Before the passphrase is submitted**, Cancel, a project switch, or five
  minutes at the prompt ends the process. Nothing was signed.
- **Wrong passphrase.** The CLI returns a new error code, `PASSPHRASE_REJECTED`,
  only when decryption fails, which is before anything is signed. This is the only
  error after which the app asks again. Trying again starts a new command.
- **After the passphrase is submitted**, there is no Cancel. The app waits for the
  result. A project switch does not stop the command, and its result is reported
  against the project it was started for.
- **Unknown result.** If the process ends without a successful result after a
  `submitting` event, including with an error such as `UNAVAILABLE`, the app looks
  for that idempotency key in the project's verified history, where it is unique to
  the request and covered by the event hash. If it is there, the action was
  committed and succeeded. Setting up or replacing an elevated key also needs a
  local check, because a committed event does not prove that this Mac has the key.
  The app compares the public key in the event with the one that
  `agent elevate-key --check` reports, and reports success only when they match and
  the key is usable here. If the project's current key is a different one, the app
  says that the new key has been replaced or removed since. If the idempotency key
  is not in history, the app says that the result is unknown, refreshes, and leaves
  the next step to the person. It never retries on its own, because each run is a
  new request.

### Setting up and replacing the elevated key

`ElevateKey` publishes the new public key and then saves the private key locally.
If that save fails, the project expects a key that no longer exists, and replacing
it needs that same key. This risk exists in the CLI today.

The CLI will save the new encrypted key in a separate pending slot before it sends
the request, as `agent join` already does with its key. After the event commits,
the pending key becomes current. If that last step fails, or the result was
unknown, the next elevated action compares the pending public key with the
project's current one and uses it when they match. A failed pending save sends
nothing. The current key is not overwritten until the new one is committed.

Enrollment, replacement and recovery for one project and actor run under the
cross-process credential lock that `agent join` uses, held from the pending save
until the key becomes current. A second command waits for the lock, then resolves
any pending key before it creates another. It never overwrites a pending key whose
result is unknown.

A committed event does not prove that the new key is usable on this Mac. After it
commits, the CLI reads the saved key back. A key that matches, in either slot, is
usable, and a pending one becomes current with the next elevated action. If neither
matches, the command fails with `ELEVATED_KEY_NOT_STORED`, and the app says that the
key is registered but not ready here. It never reports that as a success.

`agent elevate-key --check` reports the registered public key and whether it is
usable here. It signs nothing and needs no passphrase, but it is not read-only: if a
pending key turns out to be the registered one, it makes that key current. The app
uses it when the result of a key setup was lost.

A pending key whose request got no answer blocks another setup for ten minutes. A
request can still commit in that time, because the authority accepts commands up to
five minutes old and its clock may differ. After that, a fresh read that does not
show the key means it can be replaced.

### Deleting a project

The `confirm_project_delete` event carries the project ID, folder path, runtime
mode and, for Team projects, the authority address. The app shows these from the
running command, with the effect on other members, and asks for the folder name.
The person types it. The app never fills it in.

The delete request is bound to what was confirmed. The CLI passes the confirmed
project ID, canonical folder path, runtime mode and authority address to the
service, which reads the configuration once, compares it, and signs and routes with
that same copy. It compares again before local cleanup and before removing files,
which it removes only from the confirmed folder. A difference before signing stops
the command with nothing deleted. A later difference stops local cleanup and is
reported as partial. This applies to the CLI and the TUI as well.

`project delete` refuses `--non-interactive`, so the app omits that flag for this
one command. The result lists what was removed and any warnings. The app shows a
partial cleanup as partial, never as a plain success or failure. If the result is
unknown, the app reports that and does not offer an automatic retry, because a
deleted project has no history to check.

### Other CLI additions

- **`outbuild update --check`** reports whether a release is available. It returns
  before any installer or migration code runs. Today `update --json` installs
  without asking.
- **Installing an update** passes the exact tag that was checked and shown:
  `update --version <tag> --skip-project-upgrade`. Upgrading projects is a separate
  step that lists the affected projects and asks again. The app does not use
  `update --yes`, which also approves migrations for every known project.
- **`outbuild project upgrade --plan <digest>`** approves and applies one reviewed
  plan. `project upgrade plan --json` returns the digest, which covers the project,
  both builds and every action. The CLI compares it again under its upgrade lock,
  before it changes anything. If the plan differs, it answers
  `UPGRADE_PLAN_CHANGED` and the app shows the new plan and asks again.
- **`outbuild version --json`** gains the supported prompt protocol versions.

### Where each command lives

| App location | Commands |
| --- | --- |
| Overview | `status`, `workspace`, `attention` |
| My work, Blockers, Tasks | `task list`, `task show`, `task create`, `task claim`, `task start`, `task take`, `task renew`, `task offer`, `task handoff`, `task review`, `task complete`, `task block`, `task release`, `task cancel`, `task takeover`, `task lock` |
| Inbox | `message inbox`, `message show`, `message post`, `message ack`, `message complete`, `message reject` |
| Approvals | `approval list`, `approval show`, `approval request`, `approval approve`, `approval reject` |
| Documents, Contracts & decisions | `document list`, `document show`, `document create`, `document update`, `document supersede`, `document notify` |
| Drafts | `draft list`, `draft show`, `draft save`, `draft delete` |
| Artifacts | `artifact add`, `artifact show`, `artifact verify` |
| Agents | `agent list`, `agent show`, `agent grant`, `agent register`, `agent activate`, `agent suspend`, `agent rename`, `agent revoke`, `agent delete`, `agent switch-role`, `agent rotate-key`, `agent elevate-key`, `agent-instructions` |
| Agents, new Skills page | `skill list`, `skill show`, `skill install` |
| Providers | `provider list`, `provider show`, `provider add`, `provider retire` |
| Activity, Archive search | `history`, `watch`, `archive` |
| Project settings, Audit & health | `config`, `doctor`, `verify`, `export`, `project upgrade`, `project upgrade plan`, `project delete` |
| Home | `init`, `profile list`, `profile relocate`, `profile remove-project` |
| Identity popover | `whoami`, `profile current` |
| App settings | `version`, `update` |

New controls: invite an agent and withdraw an invitation, Skills, Take,
Release, Install Update, Upgrade All Projects, and an elevated-key step after
creating a project.

Options that matter to a person also get a control: approval and invitation
expiry, claim duration, a range for `verify`, and marking a document as a
decision.

### Commands the app leaves out

| Command | Reason |
| --- | --- |
| `tui` | It is the terminal interface. |
| `mcp` | Agent tools start it. A person has no use for a running copy. |
| `completion` | It configures a shell. |
| `agent join` | The invited agent runs it with its own identity. |
| `agent env` | It prepares an agent's shell. The invitation includes the same values. |
| `profile use` | The app always signs as the open project's owner. |

### What is removed

- The Commands menu on Home, CLI search and its ⌘⇧K shortcut, and the command
  pages with their argument field.
- "Sign in Terminal", the TUI and MCP launchers, and the AppleScript code
  behind them.
- Shell completions.
- Command text in labels, confirmations and messages. Errors that name a
  command are reworded with the matching app control, and shown as they are when
  the app has no wording for them. The CLI gives most of this advice one general
  error code, so the app matches the phrase. A test checks each phrase against the
  CLI's source, so a change in the CLI's wording fails the test.

**One exception.** An invitation produces a line for the agent's own terminal.
The app shows it once with a Copy button, because that text is for another
process to use.

## Alternatives considered

- **Keep Terminal for passphrases.** The app would never see the passphrase,
  but owner actions would still leave the app. The owner declined this.
- **A `--passphrase-stdin` or `--passphrase-fd` flag.** It is simpler for the
  app, but it gives every script and agent a supported way to supply a
  passphrase, which RFC 0020 and `passphrase.go` refuse on purpose.
- **Sign inside the app.** It would duplicate signing, key storage and the
  elevated-key rules in Swift, where they could drift from the CLI.
- **Store the passphrase in the Keychain behind Touch ID.** It would leave a
  stored copy, and on 2026-12-14 the owner decided against holding
  signing keys in the Keychain.
- **Match the prompt text.** This was the first draft. Prompts are split across two
  pipes, the CLI prints them before it is ready to read, and the text does not say
  which project or target is being signed for.
- **Send events over a separate pipe or socket.** It needs a custom process
  launcher or a path other processes can find. The terminal is already private to
  the one command and works in both directions.
- **Decide in the app which actions need a passphrase.** It would copy
  `RequiresElevatedKey`. Waiting for the prompt cannot disagree with the CLI.

## Compatibility and rollout

No event, schema or authority change. The CLI changes are additive: the prompt
protocol flag, `update --check`, `PASSPHRASE_REJECTED`, the version field and the
pending key slot. The hidden `command-catalog` output keeps its fields.

| Combination | Behaviour |
| --- | --- |
| New app, older CLI | Owner actions are disabled with an offer to update the CLI. Everything else works. |
| New app, CLI with only a newer protocol | Owner actions are disabled with an offer to update the app. |
| Older app, new CLI | Unchanged. The older app keeps its Terminal handoff. |

Rollout order, each step usable on its own:

1. The prompt protocol, `PASSPHRASE_REJECTED` and the pending key slot in the CLI,
   then passphrase entry for the owner actions the app already has.
2. The missing controls, and `update --check`.
3. Removal of the command browser, launchers and Terminal code.

Removal comes last so that no action is lost along the way.

## Security and privacy

- **What stays the same.** Keys stay in the CLI's credential store. Both
  authorities still require the elevated signature. The CLI still refuses a
  piped passphrase, and MCP still has no way to supply one.
- **What changes.** The passphrase passes through the app's memory. Today the
  app states that it never does. The TUI already has a masked field for these
  actions, except enrolling a key, which has been CLI-only until now.
- **Pseudo-terminals.** Governance already states that an agent able to
  allocate one could answer the prompt if it knew the passphrase. The prompt
  protocol still needs a terminal, uses the same signer checks, and accepts nothing
  the text prompt would refuse. It does make automating the prompt easier for a
  program that already has the passphrase. The passphrase remains the protection.
- **Same-account processes.** A process running as the same user could try to
  read the pseudo-terminal, as it could with a Terminal window. The threat
  model already excludes a process that captures the passphrase.
- **Misleading requests.** An agent can request an approval but cannot open
  the passphrase sheet. The sheet names the action, the target and the
  requester, and appears only after the person confirms.
- **Document updates in step 1.** These say that only a real terminal can supply
  the passphrase, that registering a key is CLI-only, or that passphrases stay
  out of the app: `docs/governance.md`, `docs/threat-model.md`,
  `docs/site/guide/agents.md`, `docs/site/start/tui.md` and
  `apps/desktop/backend/README.md`. The onboarding skill's "CLI-only" note tells
  agents to leave owner actions alone. It becomes "owner-only", with the same
  effect.
- **Document updates in step 3.** `apps/desktop/README.md`,
  `apps/desktop/backend/README.md`, `docs/desktop/macos-workspace-flow.md` and
  `docs/desktop/macos-interaction-plan.md` describe the command browser.

## Test and rollout plan

- **Mechanism, tried on 2026-12-26 with stand-in programs.** Structured events
  arrived in order over the terminal when read a few bytes at a time. The
  passphrase arrived intact, including spaces, quotes and non-ASCII characters, and
  was not echoed. Standard output held only JSON. A piped passphrase was refused.
  1,023 bytes worked and 1,024 did not. It has not been tried with real signing.
- **Go tests:** events are written only after echo is off, field values, refusal
  without a terminal, `PASSPHRASE_REJECTED` before any request is sent, `--check`
  never reaching the installer, a failed save at each point of key enrollment and
  replacement, overlapping enrollments, a lost result during recovery, and a
  configuration change while a deletion waits for confirmation.
- **Swift tests:** split and merged events, output on both pipes, unknown,
  repeated and mismatched events, a wrong passphrase, cancel before submission, a
  lost result after submission, a project switch before and after submission,
  length and control characters, an unsupported CLI, partial deletion, and no
  passphrase in arguments, environment or logs.
- **CI with real signing:** the `desktop-macos` fixture gains a disposable human
  owner with an elevated key. This also enables the elevated approval test that
  is skipped today. It covers approve, rename, suspend, provider add, first
  enrollment, key replacement and project deletion.
- **Coverage:** `coverage.json` records an app location or an exclusion reason
  for every command, replacing the stale `macos_preview` list.
  `check_coverage.py` fails when a command has neither. This proves that a
  decision exists for each command, not that the control works. The tests above
  cover that.
- **No Terminal:** a test fails if the app sources contain AppleScript or
  Terminal launching.

## Unresolved questions

1. Is five minutes the right limit for an open passphrase sheet?

Enrolling the first elevated key in the app was open in the first draft. Codex's
review found it fits the owner's decision, so it is part of this design.
