"use client";

import { useState, type KeyboardEvent } from "react";
import {
  Check,
  FolderGit2,
  GitCommitHorizontal,
  Inbox,
  KeyRound,
  Layers,
  RotateCcw,
  ShieldAlert,
  Terminal
} from "lucide-react";

type ViewId = "active" | "requests" | "approvals" | "activity";

type NavItem = {
  id: ViewId;
  label: string;
  command: string;
  summary: string;
};

type ActivityEntry = {
  id: string;
  when: string;
  action: string;
  code?: string;
  who: string;
  status: "Verified" | "Blocked";
};

const navItems: readonly [NavItem, ...NavItem[]] = [
  {
    id: "active",
    label: "Active work",
    command: "outbuild task list",
    summary: "Every agent claims its own folders before touching code"
  },
  {
    id: "requests",
    label: "Open requests",
    command: "outbuild attention",
    summary: "Reviews and handoffs stay visible until actually finished"
  },
  {
    id: "approvals",
    label: "Your approval",
    command: "outbuild approval list",
    summary: "Sensitive changes pause automatically for your direct sign-off"
  },
  {
    id: "activity",
    label: "Activity",
    command: "outbuild history --verify",
    summary: "A verified timeline of who changed what and when"
  }
];

const participants = [
  { id: "You", role: "Owner", status: "online" as const },
  { id: "Claude", role: "Agent", status: "online" as const },
  { id: "Codex", role: "Agent", status: "online" as const },
  { id: "OpenCode", role: "Agent", status: "idle" as const }
];

const initialActivity: readonly ActivityEntry[] = [
  { id: "a1", when: "2m ago", action: "Claimed", code: "src/ui/", who: "OpenCode", status: "Verified" },
  { id: "a2", when: "6m ago", action: "Updated project brief", who: "Claude", status: "Verified" },
  { id: "a3", when: "11m ago", action: "Completed API review", who: "Codex", status: "Verified" }
];

function NavIcon({ id }: { id: ViewId }) {
  switch (id) {
    case "active":
      return <Layers size={14} aria-hidden="true" />;
    case "requests":
      return <Inbox size={14} aria-hidden="true" />;
    case "approvals":
      return <KeyRound size={14} aria-hidden="true" />;
    case "activity":
      return <GitCommitHorizontal size={14} aria-hidden="true" />;
  }
}

export function WorkspaceShowcase() {
  const [activeId, setActiveId] = useState<ViewId>("active");
  const [approvalState, setApprovalState] = useState<"pending" | "approved" | "declined">("pending");
  const [resolvedMigration, setResolvedMigration] = useState(false);
  const [activity, setActivity] = useState<ActivityEntry[]>([...initialActivity]);

  const active = navItems.find((item) => item.id === activeId) ?? navItems[0];
  const openRequestsCount = resolvedMigration ? 1 : 2;
  const pendingApprovalCount = approvalState === "pending" ? 1 : 0;

  function badgeFor(id: ViewId): string | undefined {
    if (id === "active") return "3";
    if (id === "requests") return String(openRequestsCount);
    if (id === "approvals" && pendingApprovalCount > 0) return String(pendingApprovalCount);
    return undefined;
  }

  function handleDecision(decision: "approved" | "declined") {
    setApprovalState(decision);
    setActivity((prev) => [
      {
        id: `dec-${Date.now()}`,
        when: "Just now",
        action: decision === "approved" ? "Approved Claude coordinator role" : "Declined coordinator request",
        who: "You",
        status: "Verified"
      },
      ...prev.slice(0, 3)
    ]);
  }

  function handleToggleMigration() {
    const next = !resolvedMigration;
    setResolvedMigration(next);
    if (next) {
      setActivity((prev) => [
        {
          id: `req-${Date.now()}`,
          when: "Just now",
          action: "Resolved migration review",
          who: "Codex",
          status: "Verified"
        },
        ...prev.slice(0, 3)
      ]);
    }
  }

  function handleKeyDown(event: KeyboardEvent<HTMLButtonElement>, index: number) {
    if (!["ArrowDown", "ArrowUp", "ArrowRight", "ArrowLeft", "Home", "End"].includes(event.key)) {
      return;
    }
    event.preventDefault();
    let nextIndex = index;
    if (event.key === "ArrowDown" || event.key === "ArrowRight") nextIndex = (index + 1) % navItems.length;
    if (event.key === "ArrowUp" || event.key === "ArrowLeft") nextIndex = (index - 1 + navItems.length) % navItems.length;
    if (event.key === "Home") nextIndex = 0;
    if (event.key === "End") nextIndex = navItems.length - 1;
    const nextItem = navItems[nextIndex];
    if (!nextItem) return;
    setActiveId(nextItem.id);
    document.getElementById(`app-tab-${nextItem.id}`)?.focus();
  }

  return (
    <div className="app-frame" data-workspace-showcase>
      <div className="app-titlebar">
        <div className="app-titlebar__left">
          <span className="app-lights" aria-hidden="true"><i /><i /><i /></span>
          <span className="app-repo">
            <FolderGit2 size={13} aria-hidden="true" />
            <span>acme-app</span>
            <span className="app-branch">main</span>
          </span>
        </div>
        <div className="app-titlebar__right">
          <span className="app-status-chip">
            <i className="dot dot--active" aria-hidden="true" />
            <span>3 agents active</span>
          </span>
        </div>
      </div>

      <div className="app-shell">
        <aside className="app-sidebar" aria-label="Workspace navigation">
          <p className="app-sidebar__label">Workspace</p>
          <div className="app-nav" role="tablist" aria-label="OutBuild workspace views">
            {navItems.map((item, index) => {
              const selected = item.id === activeId;
              const count = badgeFor(item.id);
              return (
                <button
                  key={item.id}
                  id={`app-tab-${item.id}`}
                  type="button"
                  role="tab"
                  aria-selected={selected}
                  aria-controls={`app-panel-${item.id}`}
                  tabIndex={selected ? 0 : -1}
                  className={selected ? "app-nav__item app-nav__item--active" : "app-nav__item"}
                  onClick={() => setActiveId(item.id)}
                  onKeyDown={(event) => handleKeyDown(event, index)}
                >
                  <span className="app-nav__left">
                    <NavIcon id={item.id} />
                    <span>{item.label}</span>
                  </span>
                  {count && <span className="app-nav__count">{count}</span>}
                </button>
              );
            })}
          </div>

          <p className="app-sidebar__label app-sidebar__label--agents">Connected</p>
          <ul className="app-agents">
            {participants.map((actor) => (
              <li key={actor.id}>
                <span className="app-agent__name">
                  <i className={actor.status === "online" ? "dot dot--active" : "dot dot--muted"} aria-hidden="true" />
                  <span>{actor.id}</span>
                </span>
                <span className="app-agent__role">{actor.role}</span>
              </li>
            ))}
          </ul>
        </aside>

        <div
          id={`app-panel-${active.id}`}
          role="tabpanel"
          aria-labelledby={`app-tab-${active.id}`}
          className="app-main"
          aria-live="polite"
        >
          <div className="app-main__head">
            <div>
              <h2>{active.label}</h2>
              <p>{active.summary}</p>
            </div>
            <span className="app-seq">LIVE WORKSPACE</span>
          </div>

          {activeId === "active" && (
            <div className="app-view">
              <div className="app-list" role="region" aria-label="Active folder ownership">
                <div className="app-list__row app-list__row--head">
                  <span>Folder</span>
                  <span>Agent</span>
                  <span>Current task</span>
                  <span>Status</span>
                </div>
                <div className="app-list__row">
                  <code>src/auth/</code>
                  <span className="app-actor"><i className="dot dot--active" aria-hidden="true" />Claude</span>
                  <span className="app-mono-muted">OAuth token refresh</span>
                  <span className="app-badge app-badge--active">Editing</span>
                </div>
                <div className="app-list__row">
                  <code>src/api/</code>
                  <span className="app-actor"><i className="dot dot--active" aria-hidden="true" />Codex</span>
                  <span className="app-mono-muted">Rate-limit middleware</span>
                  <span className="app-badge app-badge--active">Editing</span>
                </div>
                <div className="app-list__row">
                  <code>src/ui/</code>
                  <span className="app-actor"><i className="dot dot--active" aria-hidden="true" />OpenCode</span>
                  <span className="app-mono-muted">Checkout drawer</span>
                  <span className="app-badge app-badge--active">Editing</span>
                </div>
              </div>

              <div className="app-notice app-notice--conflict">
                <ShieldAlert size={15} aria-hidden="true" />
                <div>
                  <strong>Collision stopped automatically</strong>
                  <p>
                    <code>OpenCode</code> tried to edit <code>src/auth/</code> while <code>Claude</code> is still working there. OutBuild paused the write so nothing gets overwritten.
                  </p>
                </div>
              </div>
            </div>
          )}

          {activeId === "requests" && (
            <div className="app-view">
              <div className="app-list" role="region" aria-label="Open handoff requests">
                <div className="app-list__row app-list__row--head">
                  <span>Request</span>
                  <span>Assigned to</span>
                  <span>Status</span>
                  <span>Action</span>
                </div>
                <div className="app-list__row">
                  <span className="app-item-title">Verify migration script before merge</span>
                  <span className="app-mono-muted">Codex</span>
                  <span className={resolvedMigration ? "app-badge app-badge--active" : "app-badge app-badge--attention"}>
                    {resolvedMigration ? "Done" : "Needs review"}
                  </span>
                  <button
                    type="button"
                    className="app-inline-btn"
                    onClick={handleToggleMigration}
                  >
                    {resolvedMigration ? "Reopen" : "Mark done"}
                  </button>
                </div>
                <div className="app-list__row">
                  <span className="app-item-title">Check mobile navigation spacing</span>
                  <span className="app-mono-muted">Claude</span>
                  <span className="app-badge app-badge--attention">Open</span>
                  <span className="app-mono-muted">Waiting</span>
                </div>
              </div>

              <div className="app-notice app-notice--attention">
                <Inbox size={15} aria-hidden="true" />
                <div>
                  <strong>Nothing gets buried in chat scrollback</strong>
                  <p>
                    Review requests stay pinned in the shared inbox until the assigned agent or teammate explicitly finishes them.
                  </p>
                </div>
              </div>
            </div>
          )}

          {activeId === "approvals" && (
            <div className="app-view">
              <div className="app-approval">
                <div className="app-approval__top">
                  <div>
                    <span className="app-approval__id">WAITING FOR YOUR SIGN-OFF</span>
                    <h3>Allow <code>Claude</code> to coordinate other agents?</h3>
                  </div>
                  <span
                    className={
                      approvalState === "approved"
                        ? "app-badge app-badge--active"
                        : approvalState === "declined"
                          ? "app-badge app-badge--conflict"
                          : "app-badge app-badge--attention"
                    }
                  >
                    {approvalState === "approved" ? "Approved" : approvalState === "declined" ? "Declined" : "Pending you"}
                  </span>
                </div>
                <dl className="app-meta-grid">
                  <div>
                    <dt>Requested by</dt>
                    <dd>Codex</dd>
                  </div>
                  <div>
                    <dt>Approver</dt>
                    <dd>You (Project owner)</dd>
                  </div>
                  <div>
                    <dt>Protection</dt>
                    <dd>Passphrase confirmation</dd>
                  </div>
                </dl>
                <div className="app-approval__bar">
                  <span className="app-approval__hint">
                    {approvalState === "pending"
                      ? "Try clicking Approve or Decline — decisions log straight to Activity."
                      : approvalState === "approved"
                        ? "Signed and recorded in verified workspace history."
                        : "Request declined — Claude remains a standard implementer."}
                  </span>
                  <div className="app-approval__actions">
                    {approvalState === "pending" ? (
                      <>
                        <button
                          type="button"
                          className="app-btn app-btn--ghost"
                          onClick={() => handleDecision("declined")}
                        >
                          Decline
                        </button>
                        <button
                          type="button"
                          className="app-btn app-btn--primary"
                          onClick={() => handleDecision("approved")}
                        >
                          Approve
                        </button>
                      </>
                    ) : (
                      <button
                        type="button"
                        className="app-btn app-btn--ghost"
                        onClick={() => setApprovalState("pending")}
                      >
                        <RotateCcw size={12} aria-hidden="true" /> Reset preview
                      </button>
                    )}
                  </div>
                </div>
              </div>
            </div>
          )}

          {activeId === "activity" && (
            <div className="app-view">
              <div className="app-list" role="region" aria-label="Verified workspace activity">
                <div className="app-list__row app-list__row--head">
                  <span>When</span>
                  <span>Action</span>
                  <span>Who</span>
                  <span>Record</span>
                </div>
                {activity.map((entry) => (
                  <div className="app-list__row" key={entry.id}>
                    <span className="app-mono-muted">{entry.when}</span>
                    <span>
                      {entry.action}
                      {entry.code ? <> <code>{entry.code}</code></> : null}
                    </span>
                    <span className="app-mono-muted">{entry.who}</span>
                    <span className="app-receipt">{entry.status}</span>
                  </div>
                ))}
              </div>

              <div className="app-notice app-notice--receipt">
                <Check size={15} aria-hidden="true" />
                <div>
                  <strong>Every decision attributed and tamper-proof</strong>
                  <p>
                    Each change is tied to the exact agent or human who made it, with safe conflict checks so shared notes never overwrite each other.
                  </p>
                </div>
              </div>
            </div>
          )}
        </div>
      </div>

      <div className="app-statusbar">
        <span className="app-statusbar__cmd">
          <Terminal size={12} aria-hidden="true" />
          <code>$ {active.command}</code>
        </span>
        <span className="app-statusbar__meta">Click any tab or button · Runs locally in your terminal</span>
      </div>
    </div>
  );
}
