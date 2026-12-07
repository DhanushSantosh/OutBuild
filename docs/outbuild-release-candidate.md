# OutBuild release candidate handoff

## Draft release copy

OutBuild helps people and coding agents share a project without losing track
of who owns the work, what still needs a response, or what a human approved.
Start locally with the CLI and terminal control room. Use Team mode when
the project needs a shared authority across hosts.

- **Command migration.** The candidate installs as `outbuild` and `ob`. Update scripts, shell references, and MCP client commands to the installed name. CLI JSON consumers should recognize `outbuild/v1`.
- **Signed handoffs.** A recipient can accept a scoped task, read its context, and explicitly close a separate ACTION. The project history records who signed each step.
- **Clear review queue.** `outbuild attention` shows pending and acknowledged ACTIONs for the current actor.
- **Checked document edits.** Pass `--base-version` to protect an edit against a newer version in Personal or Team mode.
- **Human signing.** Enrolled owners authorize sensitive actions with their elevated passphrase. Replacing their elevated key requires the current passphrase.

## Scope for site and onboarding

Use the [first handoff walkthrough](site/start/quickstart.md) as the canonical
demo scenario and [the MCP guide](site/agents/mcp.md) for the optional
connection step. The workflow is useful with two registered identities
before a runtime is configured. Native provider execution and the signed
authority workflow are separate claims. Document browsing and checked
editing use the CLI for this candidate. Automated session digests,
out-of-band notifications, and MCP document section tools are future work.

## Review before rollout

| Owner | Review evidence |
| --- | --- |
| Phase 3 | Exact version and commit, native Windows install/upgrade/rollback, hosted CI, signed platform assets and verifier pins. |
| Phase 4 | Site preview uses canonical command examples and release copy. Product screenshots and assets stay with Antigravity. |
| Phase 5 | Walkthrough, Personal versus Team routing, install and rollback copy, MCP tool catalog, support and migration guidance. |
| Phase 6 | Live provider acceptance, published artifact verification, support owner, and explicit cutover approval. |

Pick the release tag with the maintainers. The command names and CLI JSON
identifier break public contracts under [the release policy](releasing.md).
Use a major release for this cutover. The local engineering preview label is
for testing. Keep the final release number, date and nickname for the
maintainer-approved promotion. The [unreleased docs changelog](site/releases/changelog.md)
keeps the candidate changes visible alongside the published archive. Use the timing and provider evidence already
recorded in the governed project before making comparative claims.

## Package for promotion

- Candidate code is `9c62ddf`. Include this Phase 5 docs branch and the
  Phase 4 site commit `dbfb99a` in the promotion candidate.
- Use the draft highlights above and the unreleased docs entry when composing
  the numbered repository and site changelog sections. Fill in the tag and
  release title only after they are approved.
- Verify that the installer, verifier, checksum and provenance links resolve
  to the chosen signed assets. Rebuild the site against that tag so the
  download page displays the same version as the release notes.

## Support the first rollout

Start with the OS, architecture, `outbuild version` output, command and exact
error code. Ask whether the user is in Personal or Team mode and whether the
same attempt can be reproduced in a safe practice project. Share redacted
`outbuild doctor --json` output for routine reports. If a command is missing,
check PATH and try `ob version` in a new terminal. If an ACTION appears to be
missing, check the current actor and `attention --details`.

For integrity failures, stop writes to the affected authority and retain
the relevant backup and verification head. Use [the recovery guide](site/operations/recovery.md)
and send security reports through [the private reporting route](../SECURITY.md).
Exclude passphrases, private keys, authority tokens, connector credentials
and sensitive event bodies from reports and screenshots.
