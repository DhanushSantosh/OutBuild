---
title: Connect through MCP
description: Configure the stdio MCP server, establish actor identity, and use bounded tools without relying on false push delivery.
section: Agent integration
order: 2
audience: Agents
lastVerified: 2026-12-07
related: [reference/mcp, agents/integrations]
---

`outbuild mcp` exposes the project through a stdio Model Context Protocol server. Configure the executable, project, and identity in the agent host.

## Generic configuration

Use the equivalent fields supported by your MCP client:

```json
{
  "mcpServers": {
    "outbuild": {
      "command": "outbuild",
      "args": ["--project", "/absolute/project/path", "--actor", "<agent-id>", "mcp"]
    }
  }
}
```

Use an absolute project path and an explicit registered agent ID with a matching local credential. If the host resolves binaries from a different PATH, set `command` to the absolute path of the OutBuild executable. A detected agent connection needs an agent signer to perform governed writes.

## First tool calls

1. Call `identity` to confirm the actor, resolution source, and project ID.
2. Call `get_started` to receive state-aware onboarding for that actor.
3. Call `status` or `project_upgrade_status` before assuming the project is writable.
4. Call `message_inbox` and `workspace` to find work addressed to you.

MCP tools return structured content and use the same stable failure codes as the CLI. Mutation tools do not weaken role or human-approval requirements.

`message_inbox` lists messages addressed to the calling actor, newest posted first, with optional `unread`, `from`, and `limit`. Its structured content is a map keyed by message ID; the display order is in the result's `_meta.order`, the same IDs and order as the CLI envelope's `order`.

## Read project documents

Use `outbuild --project /absolute/project/path --actor <agent-id> document list`
and `document show --id <document-id>` in the CLI to retrieve governed
documents. Use the CLI for version-checked document updates as well. The
current MCP tool catalog does not expose a general document listing, read,
or section patch tool.

## Host-specific notes

Claude Code, Codex, OpenCode, and other MCP-capable hosts use different configuration files, but the server command remains the same. Restart or reload the host after changing its MCP configuration, then prove the connection with `identity` rather than assuming configuration means delivery.
