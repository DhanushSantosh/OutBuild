---
title: Deploy the team service
description: Run the PostgreSQL authority for multi-host coordination and initialize a service-mode project securely.
section: Team operations
order: 1
audience: Operators
lastVerified: 2026-09-24
related: [start/modes, operations/recovery, security/integrity]
---

Deploy team mode only when coordination crosses users or machines. A single workstation with many agents should stay in personal mode.

The service is for one operator-controlled trust domain, not mutually untrusted tenants. Every client holding the shared authority token can reach the service's project-creation endpoint; signed commands still enforce each project's actor permissions, but the token is not a tenant identity and there are no durable per-tenant project quotas. Give the token only to trusted clients. Use separate deployments and tokens for separate trust domains.

## Development with Compose

The repository includes `compose.yaml` and `Dockerfile.server`:

```sh
export POSTGRES_PASSWORD="$(openssl rand -hex 24)"
export OUTBUILD_SERVICE_PRIVATE_KEY="<base64 Ed25519 private key>"
export OUTBUILD_AUTHORITY_TOKEN="$(openssl rand -hex 32)"
docker compose up --build
```

The development service binds to loopback. Do not expose it remotely without TLS and an authority token.

## Production contract

Run `outbuild-server` with:

- `OUTBUILD_ENV=production`;
- `OUTBUILD_DATABASE_URL` pointing to PostgreSQL;
- `OUTBUILD_AUTHORITY_TOKEN` set to a high-entropy bearer token shared only with trusted service-mode clients;
- `OUTBUILD_SERVICE_KEY_FILE` pointing to a mode-0600 secret-mounted Ed25519 key;
- `OUTBUILD_TLS_CERT` and `OUTBUILD_TLS_KEY`.

Production startup rejects an insecure default key, a missing authority token, or missing TLS. Keep service signing keys and authority tokens outside PostgreSQL.

Bound database and admission pressure with `OUTBUILD_DB_MAX_CONNECTIONS`, `OUTBUILD_DB_MIN_CONNECTIONS`, and `OUTBUILD_MAX_IN_FLIGHT`. Keep request logging policy and network access control in front of the service; do not log the bearer token.

## Initialize a team project

```sh
export OUTBUILD_AUTHORITY_TOKEN="<shared authority bearer token>"
outbuild init --mode service \
  --authority-url https://authority.example \
  --service-public-key "<base64 Ed25519 public key>"
```

Initialization creates the project and owner in PostgreSQL, then writes the local service bootstrap. Existing personal projects are not converted in place.

## Add an agent on another machine

Agents don't need the shared authority token. The owner issues a grant:

```sh
outbuild agent grant --id codex-builder --role MEMBER --scope src
```

In a Team project the printed launch line carries the authority's address and public key along with a single-use token. In the agent's checkout, which may not have a `.outbuild` folder yet, run that line and then:

```sh
outbuild agent join
```

The join sets up the checkout, creates the agent's own key, and stores the grant's access in the agent machine's credential store. That access works only for this project's reads and signed commands. It can't create or delete projects or read metrics. It lasts while the grant is unused and unexpired, and after the join for as long as the agent stays ACTIVE. Suspending or revoking the agent ends it, including any event stream it has open.

Several agents can join the same checkout. Each keeps its own access, so suspending one agent doesn't cut off the others. A join that fails leaves the checkout's earlier access as it was. Deleting the project or running `outbuild profile remove-project` removes the stored access.

## Health surfaces

- `/health/live` reports process liveness.
- `/health/ready` verifies PostgreSQL readiness.
- `/metrics` exposes Prometheus metrics and requires the authority bearer token.

Graceful shutdown drains accepted HTTP requests and stops the transactional outbox worker.
