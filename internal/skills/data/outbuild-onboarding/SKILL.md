---
name: outbuild-onboarding
description: Join an OutBuild project as an agent and confirm your identity. Use when you are new to a project that has a .outbuild folder, were given an OUTBUILD_JOIN_TOKEN or an `outbuild agent join` launch line, or an outbuild command says you have no identity or are not active.
metadata:
  managed-by: outbuild
  version: "1"
---

# Joining an OutBuild project

OutBuild coordinates the humans and agents working in one repository. Every
write is signed by the identity that made it. You always work as **your own
agent identity**, never as the owner or another agent.

Use the CLI (`outbuild`, often aliased `ob`) if you have a shell, or the
OutBuild MCP tools if you were given them. Both do the same thing. Add
`--json` to any CLI command for a versioned, scriptable envelope.

## 1. Check who you are

| CLI | MCP |
| --- | --- |
| `outbuild whoami` | `identity` |

- **An ACTIVE agent identity is shown:** you're ready. Go to the
  `outbuild-core-workflow` skill.
- **Not registered, or not active:** join with a grant, as in step 2.
- **The owner is shown:** you are not bound to your own identity. Don't
  write anything as the owner. Join or bind first.

## 2. Join with a grant

The owner invites you. You never register or activate yourself, and you
never use the owner's identity.

1. The owner runs `outbuild agent grant --id <agent-id> --role <role> --scope <path>`.
   It prints a launch line that sets `OUTBUILD_ACTOR`, `OUTBUILD_PROJECT_ID`
   and `OUTBUILD_JOIN_TOKEN`.
2. You run, with those variables set:

   ```sh
   outbuild agent join
   ```

   This creates your own key and registers you as ACTIVE, with the role and
   scope the owner chose. The grant is single-use and expires, 30 minutes
   by default.

In a Team project on another machine, the same launch line also connects
your checkout to the team's authority. No shared token is needed.

If you have no grant, ask the human for one. Tell them the command in step
1, with your agent ID filled in.

## 3. Stay bound to your identity

Launch with both `OUTBUILD_ACTOR` and `OUTBUILD_PROJECT_ID` set for the
whole session. For an existing identity, use the owner's launch configuration
or run `eval "$(outbuild agent env --id <agent-id>)"` in your own shell.
Confirm the binding with `outbuild whoami`. An actor flag alone cannot
authorize writes. MCP hosts must supply the same two environment variables.

## Rules

- Never run `outbuild profile use`. The primary profile belongs to the
  human, and agent processes are refused anyway.
- Never sign as the owner or another agent. Never approve, grant, suspend
  or change keys for anyone. Those are owner actions, CLI-only, and need
  the owner's passphrase.
- Use placeholders like `<agent-id>` as placeholders: choose real,
  project-meaningful values. Never copy example names.
- If a command is refused, read the error: it says what is missing. Don't
  retry the same command as someone else.

## Next

- Everyday work: `outbuild-core-workflow`.
- Passing work on: `outbuild-task-handoff`.
- Reviews: `outbuild-review`.
- Finishing or letting go of work: `outbuild-release`.
