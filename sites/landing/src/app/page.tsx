import { ArrowUpRight, Copy } from "lucide-react";
import { ProductSections } from "@/components/ProductSections";
import { SiteFooter } from "@/components/SiteFooter";
import { SiteHeader } from "@/components/SiteHeader";
import { WorkspaceShowcase } from "@/components/WorkspaceShowcase";
import { getDownloadData } from "@/lib/downloads";
import { documentationPage, site } from "@/lib/site";
import { softwareApplicationJsonLd } from "@/lib/structuredData";

const ecosystem = [
  "Claude Code",
  "Codex",
  "OpenCode",
  "Custom Agents",
  "MCP",
  "macOS · Linux · Windows"
] as const;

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

      <main id="main-content" tabIndex={-1}>
        <section className="hero" id="top" data-reveal="hero">
          <div className="hero-inner">
            <div className="hero-copy hero-copy--centered">
              <h1>Better software.<br />Built together.</h1>
              <p className="hero-summary">
                The shared workspace for your coding agents. Run Claude Code, Codex, OpenCode, and custom agents on the same codebase — without them overwriting each other&rsquo;s work.
              </p>

              <div className="hero-bar hero-bar--centered">
                <div className="hero-actions">
                  <a className="action action--primary" href="/download">
                    Install OutBuild
                  </a>
                  <a className="action action--secondary" href={documentationPage("/start/quickstart/")}>
                    Quickstart <ArrowUpRight size={15} aria-hidden="true" />
                  </a>
                </div>

                {unixInstall && (
                  <div className="install-pill" aria-label="Quick install command">
                    <span className="install-pill__prompt" aria-hidden="true">$</span>
                    <code id="hero-install-command">{unixInstall.command}</code>
                    <button
                      type="button"
                      data-copy-command
                      data-command-source="hero-install-command"
                      aria-live="polite"
                      aria-label={`Copy ${downloadRelease.tag} install command`}
                    >
                      <Copy size={13} aria-hidden="true" />
                      <span data-copy-label>Copy</span>
                    </button>
                  </div>
                )}
              </div>
            </div>

            <div className="studio-stage studio-stage--hero">
              <WorkspaceShowcase />
            </div>
          </div>

          <div className="ecosystem-bar" aria-label="Works with your tools">
            <span className="ecosystem-bar__label">Works with the agents you already use</span>
            <ul>
              {ecosystem.map((item) => (
                <li key={item}>{item}</li>
              ))}
            </ul>
          </div>
        </section>

        <ProductSections />

        <section className="closing" aria-labelledby="closing-heading" data-reveal="closing">
          <div className="closing__inner">
            <h2 id="closing-heading">Give your agents a real workspace.</h2>
            <p>Open-source under Apache-2.0. Free forever. Zero telemetry. Installs in ten seconds.</p>
            <div className="closing__actions">
              <a className="action action--primary" href="/download">Install OutBuild</a>
              <a className="action action--secondary" href={documentationPage("/start/quickstart/")}>
                Read the quickstart <ArrowUpRight size={15} aria-hidden="true" />
              </a>
            </div>
          </div>
        </section>
      </main>

      <SiteFooter />
    </>
  );
}
