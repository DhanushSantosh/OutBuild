"use client";

import { useState } from "react";
import { ArrowUpRight, Check, RotateCcw, ShieldAlert, ShieldCheck, X } from "lucide-react";
import { releases } from "@/lib/releases";
import { documentationPage } from "@/lib/site";

const GOVERNED_ACTIONS = [
  {
    id: "release",
    label: "Promote release",
    actor: "codex-reviewer",
    entity: "release/v1.1.0",
    command: "outbuild release promote --tag v1.1.0 --verify",
    detail: "Requires owner passphrase before writing signed release metadata.",
    hash: "8f31d904a2c7",
  },
  {
    id: "provider",
    label: "Register provider",
    actor: "owner",
    entity: "provider/gemini",
    command: "outbuild provider register --id gemini --kind cli",
    detail: "Adds a governed project provider identity to signed project history.",
    hash: "3a9c41f7e018",
  },
  {
    id: "scope",
    label: "Grant elevated scope",
    actor: "claude-builder",
    entity: "scope/infra",
    command: "outbuild agent grant --id claude-builder --scope infra/",
    detail: "Expands declared coordination scope into protected deployment config.",
    hash: "c17e84b290f4",
  },
] as const;

const CHAIN_EVENTS = [
  { seq: 140, type: "project.init", actor: "owner", prev: "0000·0000", hash: "4a1e·90c2", tamperedHash: "4a1e·90c2" },
  { seq: 141, type: "provider.register", actor: "owner", prev: "4a1e·90c2", hash: "7b9d·31f0", tamperedHash: "7b9d·31f0" },
  { seq: 142, type: "task.claim", actor: "claude-builder", prev: "7b9d·31f0", hash: "e204·88a1", tamperedHash: "ff91·00e3" },
  { seq: 143, type: "relay.deliver", actor: "codex-reviewer", prev: "e204·88a1", hash: "9c3f·12d8", tamperedHash: "MISMATCH" },
  { seq: 144, type: "approval.sign", actor: "owner", prev: "9c3f·12d8", hash: "1d6a·4ce8", tamperedHash: "MISMATCH" },
  { seq: 145, type: "task.complete", actor: "codex-reviewer", prev: "1d6a·4ce8", hash: "5f0b·77e4", tamperedHash: "MISMATCH" },
] as const;

export function NarrativeChapters() {
  const [selectedActionId, setSelectedActionId] = useState<(typeof GOVERNED_ACTIONS)[number]["id"]>("release");
  const [decisions, setDecisions] = useState<Record<string, "pending" | "approved" | "declined">>({
    release: "pending",
    provider: "pending",
    scope: "pending",
  });
  const [receiptSeq, setReceiptSeq] = useState(150);

  const activeAction = GOVERNED_ACTIONS.find((a) => a.id === selectedActionId) ?? GOVERNED_ACTIONS[0]!;
  const currentDecision = decisions[activeAction.id] ?? "pending";

  const handleDecision = (next: "approved" | "declined") => {
    setDecisions((prev) => ({ ...prev, [activeAction.id]: next }));
    setReceiptSeq((s) => s + 1);
  };

  const [tampered, setTampered] = useState(false);

  return (
    <>
      {/* CHAPTER 2 — GOVERNED AUTHORITY */}
      <section className="section-band" id="governance" data-product-section>
        <div className="section-inner">
          <div className="governance-grid">
            <div className="governance-copy">
              <p className="section-index">Governance</p>
              <h2>Routine work runs fast. Elevated decisions stop at you.</h2>
              <p className="section-prose">
                OutBuild separates autonomous execution inside declared scopes from sensitive
                operations — provider registration, elevated grants, and release actions pause
                automatically until you sign off.
              </p>

              <dl className="governance-facts">
                <div>
                  <dt>Identity</dt>
                  <dd>You and every agent sign actions with dedicated Ed25519 keys.</dd>
                </div>
                <div>
                  <dt>Authority</dt>
                  <dd>Elevated approvals require an enrolled owner passphrase.</dd>
                </div>
                <div>
                  <dt>Receipts</dt>
                  <dd>Every approval or denial commits an immutable authority receipt.</dd>
                </div>
              </dl>
            </div>

            <div className="governance-console" data-governance-console>
              <div className="console-tabs" role="tablist" aria-label="Governed operations">
                {GOVERNED_ACTIONS.map((op) => (
                  <button
                    key={op.id}
                    type="button"
                    role="tab"
                    aria-selected={selectedActionId === op.id}
                    onClick={() => setSelectedActionId(op.id)}
                    className={`console-tab ${selectedActionId === op.id ? "is-active" : ""}`}
                  >
                    {op.label}
                  </button>
                ))}
              </div>

              <div className="console-body">
                <div className="console-meta">
                  <span>Actor · <code>{activeAction.actor}</code></span>
                  <span>Entity · <code>{activeAction.entity}</code></span>
                </div>

                <pre className="console-cmd">
                  <code>$ {activeAction.command}</code>
                </pre>

                <p className="console-detail">{activeAction.detail}</p>

                <div className="console-actions">
                  {currentDecision === "pending" ? (
                    <>
                      <button
                        type="button"
                        className="btn-instrument btn-instrument--ghost"
                        onClick={() => handleDecision("declined")}
                      >
                        <X size={13} aria-hidden="true" />
                        <span>Decline</span>
                      </button>
                      <button
                        type="button"
                        className="btn-instrument btn-instrument--primary"
                        onClick={() => handleDecision("approved")}
                      >
                        <Check size={13} aria-hidden="true" />
                        <span>Sign &amp; approve</span>
                      </button>
                    </>
                  ) : (
                    <button
                      type="button"
                      className="btn-instrument btn-instrument--ghost"
                      onClick={() =>
                        setDecisions((prev) => ({ ...prev, [activeAction.id]: "pending" }))
                      }
                    >
                      <RotateCcw size={12} aria-hidden="true" />
                      <span>Reset gate</span>
                    </button>
                  )}
                </div>

                <div className={`receipt-box is-${currentDecision}`} aria-live="polite">
                  <div className="receipt-box__head">
                    <span>Authority receipt</span>
                    <span className="receipt-status">
                      {currentDecision === "approved"
                        ? "APPROVED · SIGNED"
                        : currentDecision === "declined"
                          ? "DECLINED · HALTED"
                          : "AWAITING OWNER KEY"}
                    </span>
                  </div>
                  <div className="receipt-grid">
                    <div><span>Consistency</span><code>PERSONAL_AUTHORITATIVE</code></div>
                    <div><span>Signing key</span><code>4ce8c7ea9faef4d7</code></div>
                    <div><span>Sequence</span><code>#{receiptSeq}</code></div>
                    <div><span>Event hash</span><code>{activeAction.hash}</code></div>
                  </div>
                </div>
              </div>
            </div>
          </div>
        </div>
      </section>

      {/* CHAPTER 3 — VERIFIABLE HISTORY (INTERACTIVE HASH-CHAIN & TAMPER PROOF) */}
      <section className="section-band" id="integrity" data-product-section>
        <div className="section-inner">
          <div className="integrity-head">
            <div>
              <p className="section-index">Verifiable History</p>
              <h2>Every claim, relay, and approval is hash-chained.</h2>
              <p className="section-prose">
                OutBuild records project state as an append-only cryptographic ledger. Altering any past record breaks every downstream hash immediately.
              </p>
            </div>

            <div className="integrity-controls">
              <span className={`verify-badge ${tampered ? "is-broken" : "is-valid"}`}>
                {tampered ? (
                  <>
                    <ShieldAlert size={14} aria-hidden="true" />
                    <span>Chain broken at #142</span>
                  </>
                ) : (
                  <>
                    <ShieldCheck size={14} aria-hidden="true" />
                    <span>6 / 6 records verified</span>
                  </>
                )}
              </span>

              <button
                type="button"
                className="btn-instrument btn-instrument--ghost"
                onClick={() => setTampered((t) => !t)}
                data-tamper-toggle
              >
                {tampered ? (
                  <>
                    <RotateCcw size={13} aria-hidden="true" />
                    <span>Restore verified chain</span>
                  </>
                ) : (
                  <span>Alter event #142</span>
                )}
              </button>
            </div>
          </div>

          <ol className="chain-strip" aria-label="Cryptographic event chain">
            {CHAIN_EVENTS.map((ev) => {
              const isAltered = tampered && ev.seq === 142;
              const isCascaded = tampered && ev.seq > 142;
              const broken = isAltered || isCascaded;
              return (
                <li
                  key={ev.seq}
                  className={`chain-cell ${isAltered ? "is-altered" : ""} ${isCascaded ? "is-cascaded" : ""}`}
                >
                  <div className="chain-cell__top">
                    <span className="chain-seq">#{ev.seq}</span>
                    <span className={`chain-dot ${broken ? "is-halted" : "is-verified"}`} />
                  </div>
                  <strong className="chain-type">{ev.type}</strong>
                  <span className="chain-actor">{ev.actor}</span>
                  <div className="chain-hashes">
                    <div>
                      <span>prev</span>
                      <code>{ev.prev}</code>
                    </div>
                    <div>
                      <span>hash</span>
                      <code className={broken ? "text-halted" : "text-verified"}>
                        {tampered ? ev.tamperedHash : ev.hash}
                      </code>
                    </div>
                  </div>
                </li>
              );
            })}
          </ol>
        </div>
      </section>

      {/* CHAPTER 4 — LOCAL-FIRST TO TEAM SCALE + RELEASES */}
      <section className="section-band" id="architecture" data-product-section>
        <div className="section-inner">
          <div className="section-head-narrow">
            <p className="section-index">Architecture</p>
            <h2>Start locally with SQLite. Move to PostgreSQL without rewriting workflows.</h2>
            <p className="section-prose">
              Personal and Team modes run on the same CLI commands, MCP tools, and signed event contract.
            </p>
          </div>

          <div className="mode-table">
            <div className="mode-col">
              <div className="mode-col__head">
                <h3>Personal Mode</h3>
                <span>Local-first · Default</span>
              </div>
              <p className="mode-col__lead">
                Initialize any repository in seconds with a single Go binary and zero background daemon.
              </p>
              <dl className="mode-specs">
                <div><dt>Storage</dt><dd>Per-project SQLite database</dd></div>
                <div><dt>Setup</dt><dd><code>outbuild init --owner you</code></dd></div>
                <div><dt>Account</dt><dd>None required · Zero telemetry</dd></div>
                <div><dt>Best for</dt><dd>Solo developers orchestrating local agents</dd></div>
              </dl>
            </div>

            <div className="mode-col">
              <div className="mode-col__head">
                <h3>Team Mode</h3>
                <span>Self-hosted · Shared authority</span>
              </div>
              <p className="mode-col__lead">
                Coordinate multiple engineers, CI workers, and autonomous agents on your own infrastructure.
              </p>
              <dl className="mode-specs">
                <div><dt>Storage</dt><dd>Self-hosted PostgreSQL authority</dd></div>
                <div><dt>Contracts</dt><dd>Identical CLI, TUI, and 33-tool MCP interface</dd></div>
                <div><dt>Governance</dt><dd>Shared approvals, provider registry, and audit log</dd></div>
                <div><dt>Best for</dt><dd>Engineering teams running agents across machines</dd></div>
              </dl>
            </div>
          </div>

          <div className="surface-ledger">
            <div className="surface-ledger__item">
              <span>Available today</span>
              <strong>CLI binary · 19-view Terminal Control Room (TUI) · 33-tool MCP Server</strong>
            </div>
            <div className="surface-ledger__item">
              <span>Upcoming</span>
              <strong>OutBuild Desktop App — built directly on this Machined Graphite design system</strong>
            </div>
          </div>

          <div className="releases-ledger">
            <div className="releases-ledger__head">
              <h3>Shipped releases</h3>
              <a href="/releases" className="text-link">
                Release history <ArrowUpRight size={13} aria-hidden="true" />
              </a>
            </div>
            <div className="releases-ledger__rows">
              {releases.map((rel) => (
                <article key={rel.version} className="release-row">
                  <div className="release-row__meta">
                    <code>{rel.version}</code>
                    <strong>{rel.name}</strong>
                    <time dateTime={rel.date}>{rel.dateLabel}</time>
                  </div>
                  <p>{rel.highlights[0]}</p>
                </article>
              ))}
            </div>
            <div className="releases-ledger__foot">
              <span>Apache-2.0 open source</span>
              <span>Zero telemetry</span>
              <a href={documentationPage("/security/integrity/")} className="text-link">
                Release verification <ArrowUpRight size={13} aria-hidden="true" />
              </a>
            </div>
          </div>
        </div>
      </section>
    </>
  );
}
