import { PHASE_DEVELOPMENT_SERVER } from "next/constants";
import type { NextConfig } from "next";

export default function nextConfig(phase: string): NextConfig {
  const isDev = phase === PHASE_DEVELOPMENT_SERVER;
  return {
    distDir: isDev ? ".next" : "dist",
    env: {
      NEXT_PUBLIC_DOCS_URL: process.env.NEXT_PUBLIC_DOCS_URL ?? "https://docs.outbuild.dev",
      NEXT_PUBLIC_SITE_URL: process.env.NEXT_PUBLIC_SITE_URL ?? "https://outbuild.dev"
    },
    images: { unoptimized: true },
    output: "export",
    trailingSlash: true,
    ...(isDev && {
      allowedDevOrigins: ["127.0.0.1", "localhost", ...(process.env.SITES_PUBLIC_HOST ? [process.env.SITES_PUBLIC_HOST] : [])]
    })
  };
}
