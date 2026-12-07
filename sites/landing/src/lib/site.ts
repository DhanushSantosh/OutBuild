const fallbackMarketingSiteUrl = "https://outbuild.dev";
const fallbackDocumentationUrl = "https://docs.outbuild.dev";

export const site = {
  name: "OutBuild",
  tagline: "Better software. Built together.",
  documentationUrl: process.env.NEXT_PUBLIC_DOCS_URL ?? fallbackDocumentationUrl,
  marketingSiteUrl: process.env.NEXT_PUBLIC_SITE_URL ?? fallbackMarketingSiteUrl,
  repositoryUrl: "https://github.com/DhanushSantosh/AgentComms"
} as const;

export function documentationPage(path: string): string {
  return new URL(path, `${site.documentationUrl}/`).toString();
}

export const utilityNavItems = [
  { label: "Download", href: "/download" },
  { label: "Releases", href: "/releases" },
  { label: "Security", href: "/security" },
  { label: "License", href: "/license" },
  { label: "Support", href: "/support" }
] as const;
