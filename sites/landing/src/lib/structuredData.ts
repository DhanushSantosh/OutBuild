import { site } from "@/lib/site";

export const softwareApplicationJsonLd = {
  "@context": "https://schema.org",
  "@type": "SoftwareApplication",
  name: "OutBuild",
  description:
    "Better software. Built together. OutBuild is the open-source, local-first agentic engineering workspace for humans and concurrent coding agents.",
  applicationCategory: "DeveloperApplication",
  operatingSystem: "Linux, macOS, Windows",
  license: "https://github.com/DhanushSantosh/AgentComms/blob/main/LICENSE",
  downloadUrl: new URL("/download/", site.marketingSiteUrl).toString(),
  url: site.marketingSiteUrl
} as const;
