import { BrandMark } from "@/components/BrandMark";
import { getLatestVersion } from "@/lib/latestRelease";
import { documentationPage, site } from "@/lib/site";

export async function SiteFooter() {
  const version = await getLatestVersion();

  return (
    <footer className="site-footer" data-reveal="footer">
      <div className="site-footer-main">
        <div className="site-footer-about">
          <a className="brand brand--footer" href="/" aria-label="OutBuild home">
            <BrandMark />
            <span>OutBuild</span>
          </a>
          <p>Better software. Built together. The open-source, local-first shared workspace for your coding agents.</p>
        </div>

        <nav aria-label="Footer navigation" className="site-footer-nav">
          <div>
            <p>Product</p>
            <a href="/download">Download</a>
            <a href="/releases">Releases</a>
            <a href={documentationPage("/releases/changelog/")}>Changelog</a>
            <a href={site.documentationUrl}>Docs</a>
          </div>
          <div>
            <p>Community</p>
            <a href="/support">Contact</a>
            <a href="/support#report-issue">Report an issue</a>
            <a href={site.repositoryUrl}>GitHub</a>
          </div>
          <div>
            <p>Legal</p>
            <a href="/security">Security</a>
            <a href="/license">License</a>
            <a href="/privacy">Privacy</a>
          </div>
        </nav>
      </div>

      <div className="site-footer-bottom">
        <span>OutBuild is free and open source under Apache-2.0.</span>
        <span>OUTBUILD / {version ? "v" + version : "Unreleased"}</span>
      </div>
    </footer>
  );
}
