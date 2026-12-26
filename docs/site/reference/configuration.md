---
title: Configuration and errors
description: Find global flags, consistency fields, and stable failure classes.
section: Reference
order: 3
audience: Everyone
lastVerified: 2026-08-26
related: [agents/cli-json, guide/maintenance]
---

## Global CLI flags

| Flag | Meaning |
|---|---|
| `--project` | Target project root instead of the working directory. |
| `--actor` | Confirm the project owner or the launch-bound agent. |
| `--profile` | Deprecated. Only a matching owner profile is accepted in a human session. |
| `--output human\|plain\|json\|jsonl` | Select the presentation contract. JSONL is accepted only by supported streams. |
| `--json` | Emit the versioned JSON envelope. |
| `--non-interactive` | Refuse prompts. |
| `--timeout` | Bound transaction and connection waits. |
| `--no-color` | Disable ANSI output. |
| `--quiet`, `-q` | Suppress non-essential output. |
| `--verbose`, `-v` | Add operational metadata to human/plain output. |
| `--details` | Add secondary and nested fields to human/plain summaries. |

Human output uses semantic styling only on a capable terminal. Redirected
output, `TERM=dumb`, `NO_COLOR`, and `--no-color` automatically fall back to
clean text. Requested result data stays on stdout; warnings, progress, and
classified errors use stderr. JSON and JSONL never contain terminal styling.

## Identity environment

| Variable | Meaning |
|---|---|
| `OUTBUILD_ACTOR` | Launch-binds the process to this actor: it resolves and signs as no one else. Print it with `outbuild agent env --id <agent-id>`. |
| `OUTBUILD_PROJECT_ID` | Required with `OUTBUILD_ACTOR`: the project the binding is for. Writes in any other project are refused, and setting only one of the two is an error. |
| `OUTBUILD_AGENT_ID` | Deprecated spelling of `OUTBUILD_ACTOR`. |

## Result metadata

Interfaces may return `consistency`, `server_sequence`, `receipt`, `cache_sequence`, and `connectivity`. Treat those fields as part of the result's truth boundary, particularly for cached team-mode reads.

## Stable failure classes

| Code | Exit | Meaning |
|---|---:|---|
| `VALIDATION` | 2 | Command, payload, state transition, or cursor is invalid. |
| `AUTHORIZATION` | 3 | Identity, role, scope, or human authority is insufficient. |
| `PASSPHRASE_REJECTED` | 3 | The elevated-key passphrase is wrong. Nothing was signed or sent. |
| `ELEVATED_KEY_NOT_STORED` | 3 | A new elevated key was registered but is not usable on this machine. |
| `INTEGRITY` | 5 | Signature, receipt, hash, or chain verification failed. |
| `EXTERNAL` | 7 | A process or remote dependency failed. |
| `OFFLINE` / `UNAVAILABLE` | 8 | The required authority or daemon cannot currently serve the action. |
| `CONFLICT` / `STALE_PRECONDITION` | 9 | Current governed state conflicts with the attempted mutation. |
| `RATE_LIMITED` | 10 | Admission control rejected the request. |
| Lifecycle errors | 11–12 | Project upgrade is required, incompatible, unsupported, or failed. |

Automation should read the JSON `error.code`; English messages remain actionable but are not a parsing contract.
