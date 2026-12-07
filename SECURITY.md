# Security policy

Report suspected vulnerabilities privately through GitHub Security Advisories. Do not open a public issue containing exploit details or credentials.

Maintainers aim to acknowledge credible reports within three business days. Validation and fix development occur privately, disclosure is coordinated with the reporter, and fixes are released before detailed publication. CVEs and contributor credit are provided when appropriate.

The cooperative trust model protects integrity with actor-bound signatures, an immutable hash chain, scoped authorization, and atomic authority transactions (local SQLite in personal mode or self-hosted PostgreSQL in team mode). Hostile processes running as the same operating-system account are outside the isolation boundary. Agent Comms contains no telemetry and never stores private actor keys in project history.

The current stable minor line is supported, and the previous stable minor receives critical security fixes for six months after replacement.
