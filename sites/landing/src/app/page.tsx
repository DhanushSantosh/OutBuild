import { ArrowUpRight, Copy } from "lucide-react";
import { NarrativeChapters } from "@/components/NarrativeChapters";
import { SiteFooter } from "@/components/SiteFooter";
import { SiteHeader } from "@/components/SiteHeader";
import { SpatialFieldCanvas } from "@/components/SpatialFieldCanvas";
import { WorkspaceBlueprint } from "@/components/WorkspaceBlueprint";
import { getDownloadData } from "@/lib/downloads";
import { documentationPage, site } from "@/lib/site";
import { softwareApplicationJsonLd } from "@/lib/structuredData";

export default async function HomePage() {
  const { installerMethods, downloadRelease } = await getDownloadData();
  const unixInstall = installerMethods[0];

  return (
    <>
      <script
        type="application/ld+json"
        dangerouslySetInnerHTML={{ __html: JSON.stringify(softwareApplicationJsonLd) }}
      />
      <a className="skip-link" href="#main-content">Skip to content</a>
      <SiteHeader documentationUrl={site.documentationUrl} />

      <main id="main-content" tabIndex={-1} className="site-main">
        {/* HERO — Sculptural 3D Spatial Field + Brutal Editorial Restraint */}
        <section className="hero-stage" id="top">
          <SpatialFieldCanvas />

          <div className="hero-inner">
            <div className="hero-editorial">
              <h1>
                Better software.
                <br />
                Built together.
              </h1>
              <p className="hero-statement">
                The shared engineering workspace for you and your coding agents —
                coordinating work, governing decisions, and keeping a verifiable record of every change.
              </p>

              <div className="hero-actions">
                <a className="btn-hero btn-hero--primary" href="/download">
                  Install OutBuild
                </a>
                <a className="btn-hero btn-hero--link" href={documentationPage("/start/quickstart/")}>
                  Read the manual <ArrowUpRight size={15} aria-hidden="true" />
                </a>
              </div>
            </div>
          </div>

          {/* Flush Architectural Specification Strip — zero floating pill soup */}
          <div className="hero-spec-bar">
            <div className="hero-spec-bar__inner">
              <span>Claude Code · Codex · OpenCode · Custom Providers</span>
              <span>Personal SQLite &amp; Team PostgreSQL</span>
              <span>Apache-2.0 · Local-first · {downloadRelease.tag}</span>
            </div>
          </div>
        </section>

        {/* CHAPTER 1 — THE UNIFIED WORKSPACE (OUTBUILD DESKTOP APP BLUEPRINT) */}
        <section className="section-band" id="workspace" data-product-section>
          <div className="section-inner">
            <div className="section-head-narrow">
              <p className="section-index">Workspace</p>
              <h2>One shared control surface for every agent on the repo.</h2>
              <p className="section-prose">
                Your coding agents keep doing the coding. OutBuild brings Command, Work, Relay, and Project context into one unified Machined Graphite workspace across CLI, TUI, and the upcoming desktop app.
              </p>
            </div>

            <WorkspaceBlueprint />
          </div>
        </section>

        {/* CHAPTERS 2, 3 & 4 — GOVERNANCE, VERIFIABLE HISTORY, LOCAL TO TEAM */}
        <NarrativeChapters />

        {/* CALM CLOSING BAND */}
        <section className="closing-band" aria-labelledby="closing-heading">
          <div className="section-inner closing-grid">
            <div>
              <p className="section-index">Get started</p>
              <h2 id="closing-heading">Start locally. Build together.</h2>
              <p className="section-prose">
                Single binary, zero telemetry, Apache-2.0. Runs on macOS, Linux, and Windows.
              </p>
            </div>

            <div className="closing-actions">
              <a className="btn-hero btn-hero--primary" href="/download">
                Install OutBuild
              </a>
              {unixInstall && (
                <>
                  <code id="closing-install-command" className="sr-only">
                    {unixInstall.command}
                  </code>
                  <button
                    type="button"
                    className="btn-hero btn-hero--outline"
                    data-copy-command
                    data-command-source="closing-install-command"
                    aria-live="polite"
                    aria-label={`Copy installer for ${downloadRelease.tag}`}
                  >
                    <Copy size={14} aria-hidden="true" />
                    <span data-copy-label>Copy installer</span>
                  </button>
                </>
              )}
              <a className="text-link" href={documentationPage("/start/quickstart/")}>
                Quickstart <ArrowUpRight size={14} aria-hidden="true" />
              </a>
            </div>
          </div>
        </section>
      </main>

      <SiteFooter />
    </>
  );
}
