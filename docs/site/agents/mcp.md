---
title: Connect through MCP
description: Configure the stdio MCP server, establish actor identity, and use bounded tools without relying on false push delivery.
section: Agent integration
order: 2
audience: Agents
lastVerified: 2026-12-11
related: [reference/mcp, agents/integrations, agents/skills]
---

`outbuild mcp` exposes the project through a stdio Model Context Protocol server. Configure the executable, project, and identity in the agent host.

## Generic configuration

Use the equivalent fields supported by your MCP client:

```json
{
  "mcpServers": {
    "outbuild": {
      "command": "outbuild",
      "args": ["--project", "/absolute/project/path", "mcp"],
      "env": {
        "OUTBUILD_ACTOR": "<agent-id>",
        "OUTBUILD_PROJECT_ID": "<project-id>"
      }
    }
  }
}
```

Use an absolute project path and an explicit registered agent ID with a matching local credential. If the host resolves binaries from a different PATH, set `command` to the absolute path of the OutBuild executable. Get both environment values from `outbuild agent env --id <agent-id>`. An unbound MCP server cannot write.

## First tool calls

1. Use the owner-issued grant to enroll with the CLI. See [Agent skills](/agents/skills/).
2. Call `identity` to confirm the actor, resolution source, and project ID.
3. Call `get_started` for state-aware onboarding or open the installed skills.
4. Call `attention` to find assignments, offers, reviews and open actions.

MCP tools return structured content and use the same stable failure codes as the CLI. Mutation tools do not weaken role or human-approval requirements.

`message_inbox` and `task_list` both accept `limit` and `cursor`. Follow
`_meta.next_cursor` for the next page. `_meta.order` gives the display order
of the IDs in the structured result.

## Work with project documents

Use `document_list`, `document_show`, `document_create`, and
`document_update`. Read the current version with `document_show` and pass
it as `base_version` when updating. Set `section` to the Markdown heading
text to replace one section. A whole-body update keeps the existing title
and tags when you leave those arguments out.

MCP also supports task handoffs, named reviews, messages, local drafts,
and artifacts. Use the CLI for governance operations such as issuing grants,
suspending principals, rotating keys, or deciding approvals.

## Host-specific notes

Claude Code, Codex, OpenCode, and other MCP-capable hosts use different configuration files, but the server command remains the same. Restart or reload the host after changing its MCP configuration, then prove the connection with `identity` rather than assuming configuration means delivery.
