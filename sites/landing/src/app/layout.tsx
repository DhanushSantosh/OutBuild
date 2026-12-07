import type { Metadata, Viewport } from "next";
import localFont from "next/font/local";
import type { ReactNode } from "react";
import { MotionHydrationBridge } from "@/components/MotionHydrationBridge";
import { site } from "@/lib/site";
import "./globals.css";

const sansFont = localFont({
  src: "./fonts/manrope-latin-variable.woff2",
  variable: "--font-sans",
  display: "swap",
  weight: "200 800"
});

const monoFont = localFont({
  src: [
    { path: "./fonts/commit-mono-latin-400.woff2", weight: "400" },
    { path: "./fonts/commit-mono-latin-700.woff2", weight: "700" }
  ],
  variable: "--font-mono",
  display: "swap"
});

const fontVariables = [sansFont.variable, monoFont.variable].join(" ");

const title = "OutBuild — Better software. Built together.";
const description = "OutBuild is the open-source, local-first engineering workspace for teams running concurrent coding agents on the same codebase.";

export const metadata: Metadata = {
  metadataBase: new URL(site.marketingSiteUrl),
  title,
  description,
  alternates: { canonical: "/" },
  manifest: "/site.webmanifest",
  icons: {
    icon: [
      { url: "/favicon.svg", type: "image/svg+xml" },
      { url: "/favicon.ico", sizes: "48x48" }
    ],
    apple: "/apple-touch-icon.png"
  },
  openGraph: {
    type: "website",
    title,
    description,
    url: "/"
  },
  twitter: { card: "summary_large_image", title, description }
};

const organizationJsonLd = {
  "@context": "https://schema.org",
  "@type": "Organization",
  name: "OutBuild",
  url: site.marketingSiteUrl,
  logo: new URL("/icon-512.png", site.marketingSiteUrl).toString(),
  sameAs: [site.repositoryUrl]
};

export const viewport: Viewport = { themeColor: "#09090B", width: "device-width", initialScale: 1 };

export default function RootLayout({ children }: Readonly<{ children: ReactNode }>) {
  return (
    <html lang="en" className={fontVariables} suppressHydrationWarning>
      <head>
        <script
          type="application/ld+json"
          dangerouslySetInnerHTML={{ __html: JSON.stringify(organizationJsonLd) }}
        />
        <script dangerouslySetInnerHTML={{ __html: `document.documentElement.classList.add("motion-ready");` }} />
      </head>
      <body>
        <MotionHydrationBridge />
        {children}
        <script src="/landing.js" defer />
      </body>
    </html>
  );
}
