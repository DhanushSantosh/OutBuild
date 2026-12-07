"use client";

import { useState } from "react";
import { Check, FolderLock, KeyRound, RotateCcw, ShieldAlert } from "lucide-react";

export function InteractiveLaneCard() {
  const [scenario, setScenario] = useState<"overlap" | "parallel">("overlap");

  return (
    <div className="stage-card-float" aria-label="Folder ownership preventing collisions">
      <div className="stage-card-float__bar">
        <span className="card-tag"><FolderLock size={13} aria-hidden="true" /> Active lanes</span>
        <span className="stage-card-float__meta">acme-app · main</span>
      </div>

      <div className="lane-list" aria-live="polite">
        <div className="lane-row">
          <div>
            <code>src/auth/</code>
            <span>OAuth token refresh</span>
          </div>
          <span className="ui-pill ui-pill--active"><i />Claude</span>
        </div>
        <div className="lane-row">
          <div>
            <code>src/api/</code>
            <span>Rate-limit middleware</span>
          </div>
          <span className="ui-pill ui-pill--active"><i />Codex</span>
        </div>
        <div className={scenario === "overlap" ? "lane-row lane-row--conflict" : "lane-row lane-row--new"}>
          <div>
            <code>{scenario === "overlap" ? "src/auth/" : "src/billing/"}</code>
            <span>
              {scenario === "overlap"
                ? "OpenCode tried to edit while Claude owns this folder"
                : "OpenCode claimed an open folder in parallel"}
            </span>
          </div>
          {scenario === "overlap" ? (
            <span className="ui-pill ui-pill--conflict"><ShieldAlert size={11} aria-hidden="true" />Blocked</span>
          ) : (
            <span className="ui-pill ui-pill--active"><i />OpenCode</span>
          )}
        </div>
      </div>

      <div className="interactive-bar">
        <span className="interactive-bar__label">Try it:</span>
        <div className="interactive-bar__controls" role="group" aria-label="Simulate folder claim">
          <button
            type="button"
            className={scenario === "overlap" ? "seg-btn seg-btn--active" : "seg-btn"}
            aria-pressed={scenario === "overlap"}
            onClick={() => setScenario("overlap")}
          >
            Edit src/auth/
          </button>
          <button
            type="button"
            className={scenario === "parallel" ? "seg-btn seg-btn--active" : "seg-btn"}
            aria-pressed={scenario === "parallel"}
            onClick={() => setScenario("parallel")}
          >
            Claim src/billing/
          </button>
        </div>
      </div>
    </div>
  );
}

export function InteractiveApprovalCard() {
  const [decision, setDecision] = useState<"pending" | "approved" | "declined">("pending");
  const verifiedCount = decision === "pending" ? 421 : 422;

  return (
    <div className="stage-card-float stage-card-float--approval" aria-label="Human approval gate example">
      <div className="stage-card-float__bar">
        <span className="card-tag"><KeyRound size={13} aria-hidden="true" /> Approval required</span>
        <span
          className={
            decision === "approved"
              ? "ui-pill ui-pill--active"
              : decision === "declined"
                ? "ui-pill ui-pill--conflict"
                : "ui-pill ui-pill--attention"
          }
        >
          {decision === "approved" ? "Approved by you" : decision === "declined" ? "Declined by you" : "Waiting for you"}
        </span>
      </div>

      <div className="approval-preview" aria-live="polite">
        <h3>Grant Claude permission to manage workspace tasks?</h3>
        <p>
          {decision === "pending" ? (
            <>Requested by <strong>Codex</strong>. Sensitive workspace changes always wait for your direct confirmation — never an agent approving itself.</>
          ) : decision === "approved" ? (
            <>Signed with your owner confirmation. <strong>Claude</strong> can now coordinate tasks while every action stays recorded in history.</>
          ) : (
            <>Declined and logged. <strong>Claude</strong> stays scoped to regular implementation without permission changes.</>
          )}
        </p>

        <div className="approval-preview__foot">
          <span className="ui-pill ui-pill--active">
            {decision === "pending" ? <i /> : <Check size={11} aria-hidden="true" />}
            {verifiedCount} verified actions
          </span>
          <div className="app-approval__actions">
            {decision === "pending" ? (
              <>
                <button
                  type="button"
                  className="app-btn app-btn--ghost"
                  onClick={() => setDecision("declined")}
                >
                  Decline
                </button>
                <button
                  type="button"
                  className="app-btn app-btn--primary"
                  onClick={() => setDecision("approved")}
                >
                  Approve
                </button>
              </>
            ) : (
              <button
                type="button"
                className="app-btn app-btn--ghost"
                onClick={() => setDecision("pending")}
              >
                <RotateCcw size={12} aria-hidden="true" /> Try again
              </button>
            )}
          </div>
        </div>
      </div>
    </div>
  );
}
