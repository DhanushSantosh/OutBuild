import { BrandMark } from "@/components/BrandMark";

type SiteHeaderNavItem = {
  label: string;
  href: string;
};

type SiteHeaderProperties = {
  documentationUrl: string;
  navItems?: readonly SiteHeaderNavItem[];
};

const defaultNavItems: readonly SiteHeaderNavItem[] = [
  { label: "Features", href: "/#features" },
  { label: "Handoffs", href: "/#handoffs" },
  { label: "Control", href: "/#control" },
  { label: "Local & Team", href: "/#start" }
];

export function SiteHeader({ documentationUrl, navItems = defaultNavItems }: SiteHeaderProperties) {
  return (
    <header className="site-header" data-site-header>
      <div className="site-header__inner">
        <a className="brand" href="/" aria-label="OutBuild home">
          <BrandMark />
          <span>OutBuild</span>
        </a>
        <button
          className="menu-toggle"
          type="button"
          aria-expanded="false"
          aria-controls="site-navigation"
          aria-label="Open navigation"
          data-menu-toggle
        >
          <span aria-hidden="true" />
          <span aria-hidden="true" />
        </button>
        <nav
          className="site-navigation"
          id="site-navigation"
          aria-label="Primary navigation"
          data-site-navigation
        >
          {navItems.map((item) => (
            <a key={item.href} href={item.href}>{item.label}</a>
          ))}
          <a href={documentationUrl}>Docs</a>
          <a className="nav-cta" href="/download">Download</a>
        </nav>
      </div>
    </header>
  );
}
