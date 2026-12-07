import { ImageResponse } from "next/og";
import { site } from "@/lib/site";

export const ogSize = { width: 1200, height: 630 } as const;
export const ogContentType = "image/png" as const;

const canvas = "#09090B";
const surface = "#111114";
const border = "#27272A";
const primary = "#F4F4F5";
const secondary = "#A1A1AA";
const muted = "#71717A";

export function renderOgImage(title: string, kicker: string): ImageResponse {
  return new ImageResponse(
    (
      <div
        style={{
          width: "100%",
          height: "100%",
          display: "flex",
          flexDirection: "column",
          justifyContent: "space-between",
          background: canvas,
          padding: "72px 80px",
          fontFamily: "sans-serif"
        }}
      >
        <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between" }}>
          <div style={{ display: "flex", alignItems: "center", gap: "16px" }}>
            <svg width="42" height="42" viewBox="0 0 32 32" fill="none">
              <rect width="32" height="32" rx="7" fill={surface} stroke={border} strokeWidth="1" />
              <path d="M7 9.5A2.5 2.5 0 0 1 9.5 7H19.5v4H11v8.5H7V9.5Z" fill={primary} />
              <path d="M25 22.5a2.5 2.5 0 0 1-2.5 2.5H12.5v-4H21v-8.5h4v10Z" fill={primary} />
              <rect x="13.5" y="13.5" width="5" height="5" rx="1" fill={primary} />
            </svg>
            <span style={{ color: primary, fontSize: "28px", fontWeight: 600, letterSpacing: "-0.03em" }}>
              OutBuild
            </span>
          </div>
          <span style={{ color: muted, fontSize: "19px", letterSpacing: "-0.01em" }}>
            Better software. Built together.
          </span>
        </div>

        <div style={{ display: "flex", flexDirection: "column", gap: "18px", maxWidth: "960px" }}>
          <span style={{ color: secondary, fontSize: "20px", fontWeight: 500, letterSpacing: "0.08em", textTransform: "uppercase" }}>
            {kicker}
          </span>
          <span style={{ color: primary, fontSize: "62px", fontWeight: 600, lineHeight: 1.06, letterSpacing: "-0.035em" }}>
            {title}
          </span>
        </div>

        <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", borderTop: `1px solid ${border}`, paddingTop: "24px" }}>
          <span style={{ color: secondary, fontSize: "20px" }}>{new URL(site.marketingSiteUrl).host}</span>
          <span style={{ color: muted, fontSize: "18px" }}>Open-source · Local-first · Agent-agnostic</span>
        </div>
      </div>
    ),
    ogSize
  );
}
