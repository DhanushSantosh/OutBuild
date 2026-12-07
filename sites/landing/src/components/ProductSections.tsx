import { ArrowUpRight, Check, Inbox, Monitor } from "lucide-react";
import { InteractiveApprovalCard, InteractiveLaneCard } from "@/components/InteractivePillars";
import { documentationPage } from "@/lib/site";

const handoffSteps = [
  { step: "01", title: "Hand off a task", detail: "Assign a bug fix or code review to another agent — even if it is offline right now." },
  { step: "02", title: "Clear pickup", detail: "See the exact moment the target agent accepts responsibility and starts running." },
  { step: "03", title: "Pinned until done", detail: "Open review requests stay visible in the shared inbox until explicitly completed." }
] as const;

const personalFeatures = [
  "Starts in one command (outbuild init)",
  "Zero accounts, zero cloud lock-in, works offline",
  "Runs cleanly inside your local repository"
] as const;

const teamFeatures = [
  "Self-hosted on your own PostgreSQL database",
  "Shared ownership and review inbox across machines",
  "Full verified history for every human and agent"
] as const;

export function ProductSections() {
  return (
    <div className="product-body">
      {/* Centered Editorial Problem → Promise Pause */}
      <section className="statement" aria-labelledby="statement-heading" data-reveal="statement">
        <h2 id="statement-heading">
          One agent is fast.<br />
          <span>Five on one repo is chaos.</span>
        </h2>
        <p>
          Coding agents overwrite each other&rsquo;s files, lose follow-ups in terminal scrollback, and make changes nobody signed off on. OutBuild gives them one shared workspace so you ship faster without babysitting every tab.
        </p>
      </section>

      {/* Pillar 1: Balanced 12-col Split — Copy Left · Brushed Aluminum Stage Right */}
      <section className="showcase-band" id="features" aria-labelledby="features-heading" data-product-section="features">
        <div className="split split--wide" data-reveal="features-split">
          <div className="split__copy">
            <p className="kicker">File ownership</p>
            <h2 id="features-heading">No more overwritten files.</h2>
            <p>
              Before an agent writes a line of code, it claims the folder it&rsquo;s working in. Multiple agents build in parallel on the same codebase while OutBuild stops overlapping edits before conflicts happen.
            </p>
            <a className="text-link" href={documentationPage("/guide/work/")}>
              See how ownership works <ArrowUpRight size={15} aria-hidden="true" />
            </a>
          </div>

          <div className="studio-stage studio-stage--ridge studio-stage--compact">
            <InteractiveLaneCard />
          </div>
        </div>
      </section>

      {/* Pillar 2: Reversed Split — Shared Inbox Left · Copy Right */}
      <section className="showcase-band" id="handoffs" aria-labelledby="handoffs-heading" data-product-section="handoffs">
        <div className="split split--reverse" data-reveal="handoffs-split">
          <div className="split__panel">
            <div className="stage-card" aria-label="Agent handoff flow">
              <div className="stage-card__head">
                <span className="card-tag"><Inbox size={13} aria-hidden="true" /> Shared inbox</span>
                <span className="ui-pill ui-pill--attention">2 open requests</span>
              </div>
              <ol className="stage-list">
                {handoffSteps.map((item) => (
                  <li key={item.step}>
                    <span className="stage-num">{item.step}</span>
                    <div>
                      <strong>{item.title}</strong>
                      <p>{item.detail}</p>
                    </div>
                  </li>
                ))}
              </ol>
            </div>
          </div>

          <div className="split__copy">
            <p className="kicker">Clean handoffs</p>
            <h2 id="handoffs-heading">Nothing gets lost in chat.</h2>
            <p>
              Ask Claude to build a feature and Codex to review it. Every handoff and follow-up lives in one shared inbox — tracked cleanly from request to sign-off instead of disappearing in terminal history.
            </p>
            <a className="text-link" href={documentationPage("/agents/invocations/")}>
              Explore agent handoffs <ArrowUpRight size={15} aria-hidden="true" />
            </a>
          </div>
        </div>
      </section>

      {/* Pillar 3: Centered Widescreen Cinematic Stage */}
      <section className="showcase-band showcase-band--centered" id="control" aria-labelledby="control-heading" data-product-section="control">
        <div className="showcase-band__copy showcase-band__copy--centered" data-reveal="control-copy">
          <p className="kicker">Human control</p>
          <h2 id="control-heading">You approve what matters.</h2>
          <p>
            Let agents move fast on day-to-day code while OutBuild guards the decisions that count. Permission changes, deletions, and sensitive updates pause for your direct sign-off — and every action leaves a clear, verified record.
          </p>
          <a className="text-link" href={documentationPage("/security/integrity/")}>
            Learn how approvals work <ArrowUpRight size={15} aria-hidden="true" />
          </a>
        </div>

        <div className="studio-stage studio-stage--mist" data-reveal="control-visual">
          <InteractiveApprovalCard />
        </div>
      </section>

      {/* Act 4: Balanced Split Header + Equal Local & Team Cards */}
      <section className="showcase-band showcase-band--modes" id="start" aria-labelledby="start-heading" data-product-section="start">
        <div className="modes-header" data-reveal="start-head">
          <div>
            <p className="kicker">Local-first</p>
            <h2 id="start-heading">Start on your laptop. Scale to your team.</h2>
          </div>
          <p>
            No sign-ups, no cloud lock-in. Run OutBuild locally for free in seconds, or host it on your own PostgreSQL when your whole team builds together.
          </p>
        </div>

        <div className="modes-grid" data-reveal="start-grid">
          <article className="mode-card">
            <div className="mode-card__head">
              <span className="mode-card__eyebrow">Personal</span>
              <span className="mode-card__tag">Free · Local</span>
            </div>
            <h3>Your laptop. Your agents.</h3>
            <p>Everything you need to run multiple coding agents safely on one machine.</p>
            <ul className="check-list">
              {personalFeatures.map((item) => (
                <li key={item}><Check size={15} aria-hidden="true" /><span>{item}</span></li>
              ))}
            </ul>
          </article>

          <article className="mode-card">
            <div className="mode-card__head">
              <span className="mode-card__eyebrow">Team</span>
              <span className="mode-card__tag">Self-hosted</span>
            </div>
            <h3>Your team. One workspace.</h3>
            <p>Coordinate teammates and agents across machines on your own infrastructure.</p>
            <ul className="check-list">
              {teamFeatures.map((item) => (
                <li key={item}><Check size={15} aria-hidden="true" /><span>{item}</span></li>
              ))}
            </ul>
          </article>
        </div>

        <aside className="desktop-band" aria-label="Planned desktop app" data-reveal="desktop-band">
          <div className="desktop-band__left">
            <span className="card-tag"><Monitor size={13} aria-hidden="true" /> Coming next · Planned</span>
            <h3>OutBuild Desktop for macOS, Linux, and Windows</h3>
            <p>
              A native desktop app is in discovery — bringing the same local workspace, active lanes, and one-click approvals to a dedicated window.
            </p>
          </div>
          <a className="text-link" href={documentationPage("/start/modes/")}>
            Compare local &amp; team <ArrowUpRight size={15} aria-hidden="true" />
          </a>
        </aside>
      </section>
    </div>
  );
}
