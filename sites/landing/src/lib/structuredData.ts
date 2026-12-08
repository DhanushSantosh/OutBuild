import { site } from "@/lib/site";

export const softwareApplicationJsonLd = {
  "@context": "https://schema.org",
  "@type": "SoftwareApplication",
  name: "OutBuild",
  description:
    "Better software. Built together. OutBuild is the open-source, local-first agentic engineering workspace for you and your concurrent coding agents.",
  applicationCategory: "DeveloperApplication",
  operatingSystem: "Linux, macOS, Windows",
  license: "https://github.com/DhanushSantosh/OutBuild/blob/main/LICENSE",
  downloadUrl: new URL("/download/", site.marketingSiteUrl).toString(),
  url: site.marketingSiteUrl
} as const;
