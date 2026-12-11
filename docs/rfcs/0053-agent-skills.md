# RFC 0053: Agent skills and onboarding

## Status and owners

- Status: accepted (owner, 2026-12-11)
- Author: claude (restructure R8, 2026-12-11)
- Builds on: RFC 0051 (launch-bound identity), RFC 0052 (join grants), R7
- Closes: R2 findings L4 and L6 (onboarding half), R3 U5, U10 and U11, and the R8 additions in `outbuild-backend-restructure`

## Problem

Agents learn OutBuild from one free-text guide (`agent-instructions`, MCP
`get_started`, and the `AGENT_INSTRUCTIONS.md` written at `init`). R2
measured what that costs:

- 41–64% of agent calls were `--help`.
- Agents needed 34–86 calls to make 4–7 signed writes.

The guide is also stale after R6 and R7. It teaches register-then-activate
instead of `agent grant` and `agent join`. It never mentions `attention`,
`task take`, `task release` or `whoami`. It shows `task review` without the
reviewer that R7 requires.

MCP has 24 tools, but about 40 CLI commands an agent uses have none,
including every document command. Documents are the most-used feature.

## Decisions (owner, 2026-12-11)

1. **Five skills**, in the Agent Skills format (a folder holding a
   `SKILL.md` with `name` and `description` frontmatter):

   | Skill | When an agent uses it |
   | --- | --- |
   | `outbuild-onboarding` | Joining a project and confirming its identity: grant, join, `whoami`, launch binding, MCP or CLI. |
   | `outbuild-core-workflow` | Everyday work: `attention`, take a task, renew, post and close messages, read and edit documents. |
   | `outbuild-task-handoff` | Passing work on: offer, handoff and accept, block, and how leases protect resources. |
   | `outbuild-review` | Sending work for review with a named reviewer, and reviewing someone else's. |
   | `outbuild-release` | Finishing or letting go of work: complete with evidence, release, cancel, and closing every ACTION. |

   "Release" is read as releasing work, not as cutting a product release.
   Phase 6 owns product releases.

2. **Project folders.** `outbuild skill install` writes each skill to the
   project's `.agents/skills/<name>/` and `.claude/skills/<name>/`:
   - Codex and OpenCode read `.agents/skills`.
   - Claude Code reads `.claude/skills`, and OpenCode reads it too.

   `init` and `agent join` run the install. The files are versioned with
   the binary and meant to be committed with the repository. Install
   rewrites only skills marked as managed by OutBuild, and `--check`
   reports drift without writing.

3. **MCP covers the agent workflow:** tasks, messages, documents, drafts,
   artifacts, attention and `whoami`. Owner governance stays CLI-only,
   behind the passphrase: grant, suspend, delete, key changes and approval
   decisions.

4. **The old guide stays, kept at parity with the skills.**
   `agent-instructions`, `get_started` and `AGENT_INSTRUCTIONS.md` remain.
   They are rewritten for the R6 and R7 workflow and point to the skills.
   A parity test fails the build in two cases:
   - a command the skills teach is missing from the CLI or the guide;
   - a skill's MCP tool doesn't exist.

## Design

- **Embedded skills.** The skills live in `internal/skills/data/<name>/SKILL.md`
  and are embedded in the binary. `metadata.version` records the OutBuild
  skills version, and `metadata.managed-by: outbuild` marks the copies
  install may replace.
- **Commands:**
  - `outbuild skill list` lists the skills.
  - `outbuild skill show <name>` prints one.
  - `outbuild skill install [--check]` writes the project copies.
- **Content rules:**
  - Each `SKILL.md` stays short, about 150 lines at most, and shows the
    CLI command and the MCP tool side by side.
  - Every command it names must parse against the real command tree, which
    a test checks.
  - Placeholders use `<angle-brackets>`, never example agent names.
- **Document updates (R8 addition 5).** `--title` becomes optional:
  `document update` keeps the current title when it is omitted.

## Out of scope

- Product release process (Phase 6).
- Live trials of Claude, Codex and OpenCode onboarding from the skills alone
  (R8 exit criterion). These run after the skills land, and re-measure R2's
  call counts (R8 addition 1).

## Test plan

- Each skill passes the format rules: name matches its folder,
  lowercase-hyphen and at most 64 characters, description present and at
  most 1,024 characters.
- Every command a skill shows parses against the CLI tree.
- Every MCP tool a skill names exists.
- Install writes both folders, is idempotent, and leaves unmanaged skills
  alone. `--check` exits non-zero on drift. `init` and `join` install the
  skills.
- The guide and the skills name the same core commands.
- MCP contract tests cover the new tools, matching the CLI output.
