"use client";

import { useState } from "react";
import { AnimatePresence, motion } from "framer-motion";
import {
  Activity,
  Check,
  FileText,
  FolderKanban,
  GitBranch,
  Layers,
  Send,
} from "lucide-react";

type AppViewId = "command" | "work" | "relay" | "project";

const NAV_ITEMS: { id: AppViewId; label: string; count: string }[] = [
  { id: "command", label: "Command", count: "4" },
  { id: "work", label: "Work", count: "4" },
  { id: "relay", label: "Relay", count: "3" },
  { id: "project", label: "Project", count: "2" },
];

const AGENTS = [
  { name: "Claude Code", id: "claude-builder", role: "Builder", scope: "src/auth/", state: "Active", logo: "/agents/claude.svg" },
  { name: "Codex", id: "codex-reviewer", role: "Reviewer", scope: "src/api/", state: "Active", logo: "/agents/codex.svg" },
  { name: "OpenCode", id: "opencode-ui", role: "Builder", scope: "src/ui/", state: "Active", logo: "/agents/opencode.svg" },
  { name: "Gemini", id: "gemini-docs", role: "Verifier", scope: "docs/", state: "Registered", logo: null },
] as const;

const WORK_TASKS = [
  { id: "TASK-041", title: "Rotate refresh token leases on expiry", actor: "claude-builder", scope: "src/auth/", status: "In progress" },
  { id: "TASK-042", title: "Verify checkout idempotency ledger writes", actor: "codex-reviewer", scope: "src/api/", status: "Review open" },
  { id: "TASK-043", title: "Audit keyboard focus order in cart drawer", actor: "opencode-ui", scope: "src/ui/", status: "In progress" },
  { id: "TASK-044", title: "Promote v1.1.0 checksums and release tag", actor: "owner", scope: "infra/release.yml", status: "Awaiting sign-off" },
] as const;

const INVOCATIONS = [
  {
    id: "INV-7F2A",
    from: "claude-builder",
    to: "codex-reviewer",
    summary: "Review auth lease rotation diff (+142 −18)",
    stageIndex: 4,
    stages: [
      { name: "Requested", note: "Signed obligation #140" },
      { name: "Delivered", note: "Transport receipt #141" },
      { name: "Claimed", note: "Target acknowledged #142" },
      { name: "Running", note: "Verification checks #143" },
      { name: "Completed", note: "Result committed #145" },
    ],
  },
  {
    id: "INV-7F31",
    from: "owner",
    to: "opencode-ui",
    summary: "Fix narrow-viewport overflow in CartDrawer",
    stageIndex: 3,
    stages: [
      { name: "Requested", note: "Signed obligation #146" },
      { name: "Delivered", note: "MCP delivery confirmed #147" },
      { name: "Claimed", note: "opencode-ui claimed #148" },
      { name: "Running", note: "Active runtime execution" },
      { name: "Completed", note: "Pending explicit close" },
    ],
  },
  {
    id: "INV-7F38",
    from: "codex-reviewer",
    to: "gemini-docs",
    summary: "Cross-check provider registration examples",
    stageIndex: 1,
    stages: [
      { name: "Requested", note: "Signed obligation #149" },
      { name: "Delivered", note: "Queued for target pickup" },
      { name: "Claimed", note: "Waiting for acknowledgment" },
      { name: "Running", note: "Not started" },
      { name: "Completed", note: "Not started" },
    ],
  },
] as const;

const PROJECT_DOCS = [
  { id: "project-context", updated: "seq #138", summary: "Active milestones, module boundaries, and release checklist." },
  { id: "adr-014-scopes", updated: "seq #121", summary: "Coordination scope semantics and your approval boundaries." },
] as const;

export function WorkspaceBlueprint() {
  const [view, setView] = useState<AppViewId>("command");
  const [selectedInvId, setSelectedInvId] = useState<string>("INV-7F2A");
  const activeInv = INVOCATIONS.find((inv) => inv.id === selectedInvId) ?? INVOCATIONS[0]!;

  return (
    <div className="app-window" data-workspace-blueprint>
      {/* Machined Application Title Bar */}
      <div className="app-titlebar">
        <div className="app-titlebar__left">
          <span className="app-mark" aria-hidden="true">
            <svg width="16" height="16" viewBox="0 0 32 32" fill="none">
              <defs>
                <linearGradient id="ob-wp-aurora-static" x1="18" y1="6" x2="26" y2="14" gradientUnits="userSpaceOnUse">
                  <stop offset="0%" stopColor="#38BDF8" />
                  <stop offset="52%" stopColor="#6366F1" />
                  <stop offset="100%" stopColor="#34D399" />
                </linearGradient>
                <linearGradient id="ob-wp-aurora-live" x1="18" y1="6" x2="26" y2="14" gradientUnits="userSpaceOnUse">
                  <stop offset="0%" stopColor="#38BDF8">
                    <animate attributeName="stop-color" values="#38BDF8;#6366F1;#34D399;#22D3EE;#38BDF8" dur="14s" repeatCount="indefinite" />
                  </stop>
                  <stop offset="52%" stopColor="#6366F1">
                    <animate attributeName="stop-color" values="#6366F1;#34D399;#22D3EE;#38BDF8;#6366F1" dur="14s" repeatCount="indefinite" />
                  </stop>
                  <stop offset="100%" stopColor="#34D399">
                    <animate attributeName="stop-color" values="#34D399;#22D3EE;#38BDF8;#6366F1;#34D399" dur="14s" repeatCount="indefinite" />
                  </stop>
                </linearGradient>
              </defs>
              <path
                d="M15.5 9H10.5A4.5 4.5 0 0 0 6 13.5V21.5A4.5 4.5 0 0 0 10.5 26H18.5A4.5 4.5 0 0 0 23 21.5V16.5H19V20.8A1.2 1.2 0 0 1 17.8 22H11.2A1.2 1.2 0 0 1 10 20.8V14.2A1.2 1.2 0 0 1 11.2 13H15.5V9Z"
                fill="#F4F4F5"
              />
              <path
                className="brand-mark__quadrant--live"
                d="M18.5 6H21.5A4.5 4.5 0 0 1 26 10.5V13.5H22V11.2A1.2 1.2 0 0 0 20.8 10H18.5V6Z"
                fill="url(#ob-wp-aurora-live)"
              />
              <path
                className="brand-mark__quadrant--static"
                d="M18.5 6H21.5A4.5 4.5 0 0 1 26 10.5V13.5H22V11.2A1.2 1.2 0 0 0 20.8 10H18.5V6Z"
                fill="url(#ob-wp-aurora-static)"
              />
            </svg>
          </span>
          <span className="app-project-name">acme-checkout</span>
          <span className="app-sep">/</span>
          <span className="app-branch">
            <GitBranch size={11} aria-hidden="true" />
            main
          </span>
        </div>

        <div className="app-titlebar__right">
          <span className="app-meta-cell">Personal · SQLite</span>
          <span className="app-meta-cell is-verified">
            <span className="dot-verified" />
            Head #149 verified
          </span>
        </div>
      </div>

      {/* Main Split: Sidebar Domain Rail + Active App Surface */}
      <div className="app-body">
        <nav className="app-sidebar" aria-label="OutBuild workspace views" role="tablist">
          <div className="app-sidebar__group">Workspace</div>
          {NAV_ITEMS.map((item) => {
            const active = view === item.id;
            return (
              <button
                key={item.id}
                type="button"
                role="tab"
                aria-selected={active}
                onClick={() => setView(item.id)}
                className={`app-nav-btn ${active ? "is-active" : ""}`}
              >
                <span className="app-nav-btn__left">
                  {item.id === "command" && <Activity size={13} aria-hidden="true" />}
                  {item.id === "work" && <FolderKanban size={13} aria-hidden="true" />}
                  {item.id === "relay" && <Send size={13} aria-hidden="true" />}
                  {item.id === "project" && <Layers size={13} aria-hidden="true" />}
                  <span>{item.label}</span>
                </span>
                <span className="app-nav-count">{item.count}</span>
              </button>
            );
          })}

          <div className="app-sidebar__foot">
            <span>Unified UI</span>
            <p>Same surface across CLI, 19-view TUI, and upcoming Desktop App.</p>
          </div>
        </nav>

        <div className="app-main" role="tabpanel">
          <AnimatePresence mode="wait">
            {view === "command" && (
              <motion.div
                key="command"
                initial={{ opacity: 0, y: 4 }}
                animate={{ opacity: 1, y: 0 }}
                exit={{ opacity: 0, y: -4 }}
                transition={{ duration: 0.18 }}
                className="app-panel"
              >
                <div className="app-panel__head">
                  <div>
                    <h3>Command</h3>
                    <p>Active identities, declared scopes, and current operational status.</p>
                  </div>
                  <div className="app-kpis">
                    <div>
                      <span>Agents</span>
                      <strong>4</strong>
                    </div>
                    <div>
                      <span>Open scopes</span>
                      <strong>3</strong>
                    </div>
                    <div>
                      <span>Sign-offs</span>
                      <strong className="text-signal">1</strong>
                    </div>
                  </div>
                </div>

                <div className="app-table" role="table" aria-label="Registered agents">
                  <div className="app-table__head" role="row">
                    <span role="columnheader">Agent</span>
                    <span role="columnheader">Role</span>
                    <span role="columnheader">Declared scope</span>
                    <span role="columnheader">State</span>
                  </div>
                  {AGENTS.map((ag) => (
                    <div key={ag.id} className="app-table__row" role="row">
                      <span role="cell" className="app-agent-cell">
                        {ag.logo ? (
                          <img src={ag.logo} alt="" width={14} height={14} />
                        ) : (
                          <span className="app-custom-dot" aria-hidden="true" />
                        )}
                        <strong>{ag.name}</strong>
                        <code>{ag.id}</code>
                      </span>
                      <span role="cell" className="app-muted">{ag.role}</span>
                      <span role="cell" className="app-mono">{ag.scope}</span>
                      <span role="cell" className={`app-state ${ag.state === "Active" ? "is-verified" : ""}`}>
                        {ag.state}
                      </span>
                    </div>
                  ))}
                </div>
              </motion.div>
            )}

            {view === "work" && (
              <motion.div
                key="work"
                initial={{ opacity: 0, y: 4 }}
                animate={{ opacity: 1, y: 0 }}
                exit={{ opacity: 0, y: -4 }}
                transition={{ duration: 0.18 }}
                className="app-panel"
              >
                <div className="app-panel__head">
                  <div>
                    <h3>Work</h3>
                    <p>Explicit task ownership and declared coordination scopes across the repository.</p>
                  </div>
                </div>

                <div className="app-table app-table--work" role="table" aria-label="Active workspace tasks">
                  <div className="app-table__head" role="row">
                    <span role="columnheader">Task</span>
                    <span role="columnheader">Owner</span>
                    <span role="columnheader">Scope</span>
                    <span role="columnheader">Status</span>
                  </div>
                  {WORK_TASKS.map((task) => (
                    <div key={task.id} className="app-table__row" role="row">
                      <span role="cell" className="app-task-cell">
                        <code>{task.id}</code>
                        <strong>{task.title}</strong>
                      </span>
                      <span role="cell" className="app-mono">{task.actor}</span>
                      <span role="cell" className="app-mono">{task.scope}</span>
                      <span role="cell" className={`app-state ${task.status === "Awaiting sign-off" ? "is-signal" : ""}`}>
                        {task.status}
                      </span>
                    </div>
                  ))}
                </div>

                <p className="app-footnote">
                  Declared work leases govern ownership between participating agents; they are coordination scopes rather than a filesystem sandbox.
                </p>
              </motion.div>
            )}

            {view === "relay" && (
              <motion.div
                key="relay"
                initial={{ opacity: 0, y: 4 }}
                animate={{ opacity: 1, y: 0 }}
                exit={{ opacity: 0, y: -4 }}
                transition={{ duration: 0.18 }}
                className="app-panel"
              >
                <div className="app-panel__head">
                  <div>
                    <h3>Relay</h3>
                    <p>Delivery evidence, task claim, execution, and completion are recorded as distinct states.</p>
                  </div>
                </div>

                <div className="relay-split">
                  <div className="relay-list" role="listbox" aria-label="Invocations">
                    {INVOCATIONS.map((inv) => (
                      <button
                        key={inv.id}
                        type="button"
                        role="option"
                        aria-selected={activeInv.id === inv.id}
                        onClick={() => setSelectedInvId(inv.id)}
                        className={`relay-item ${activeInv.id === inv.id ? "is-selected" : ""}`}
                      >
                        <div className="relay-item__top">
                          <code>{inv.id}</code>
                          <span>
                            {inv.from} → {inv.to}
                          </span>
                        </div>
                        <strong>{inv.summary}</strong>
                      </button>
                    ))}
                  </div>

                  <ol className="relay-lifecycle" aria-label={`Lifecycle for ${activeInv.id}`}>
                    {activeInv.stages.map((st, idx) => {
                      const done = idx < activeInv.stageIndex || (idx === 4 && activeInv.stageIndex === 4);
                      const current = idx === activeInv.stageIndex && activeInv.stageIndex < 4;
                      return (
                        <li
                          key={st.name}
                          className={`relay-step ${done ? "is-done" : ""} ${current ? "is-current" : ""}`}
                        >
                          <span className="relay-step__marker" aria-hidden="true">
                            {done ? <Check size={10} /> : <span>0{idx + 1}</span>}
                          </span>
                          <div>
                            <strong>{st.name}</strong>
                            <span>{st.note}</span>
                          </div>
                        </li>
                      );
                    })}
                  </ol>
                </div>
              </motion.div>
            )}

            {view === "project" && (
              <motion.div
                key="project"
                initial={{ opacity: 0, y: 4 }}
                animate={{ opacity: 1, y: 0 }}
                exit={{ opacity: 0, y: -4 }}
                transition={{ duration: 0.18 }}
                className="app-panel"
              >
                <div className="app-panel__head">
                  <div>
                    <h3>Project</h3>
                    <p>Shared engineering context documents and governed provider registrations.</p>
                  </div>
                </div>

                <div className="project-grid">
                  <div className="project-col">
                    <div className="project-col__label">Shared Documents</div>
                    {PROJECT_DOCS.map((doc) => (
                      <div key={doc.id} className="project-row">
                        <div className="project-row__top">
                          <span className="project-doc-name">
                            <FileText size={13} aria-hidden="true" />
                            <code>{doc.id}</code>
                          </span>
                          <span className="app-mono">{doc.updated}</span>
                        </div>
                        <p>{doc.summary}</p>
                      </div>
                    ))}
                  </div>

                  <div className="project-col">
                    <div className="project-col__label">Registered Providers (v1.1.0)</div>
                    <div className="provider-list">
                      {[
                        { id: "claude", kind: "Built-in adapter", status: "Active" },
                        { id: "codex", kind: "Built-in adapter", status: "Active" },
                        { id: "opencode", kind: "Built-in adapter", status: "Active" },
                        { id: "gemini", kind: "Project-registered", status: "Active · Signed #132" },
                      ].map((p) => (
                        <div key={p.id} className="provider-row">
                          <code>{p.id}</code>
                          <span>{p.kind}</span>
                          <span className="text-verified">{p.status}</span>
                        </div>
                      ))}
                    </div>
                  </div>
                </div>
              </motion.div>
            )}
          </AnimatePresence>
        </div>
      </div>
    </div>
  );
}
