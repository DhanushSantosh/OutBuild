import { ImageResponse } from "next/og";
import { site } from "@/lib/site";

export const ogSize = { width: 1200, height: 630 } as const;
export const ogContentType = "image/png" as const;

const canvas = "#09090B";
const surface = "#131317";
const border = "rgba(255, 255, 255, 0.12)";
const primary = "#F4F4F5";
const secondary = "#A1A1AA";
const muted = "#7E7E87";
const auroraGradient = "linear-gradient(90deg, #38BDF8 0%, #6366F1 52%, #34D399 100%)";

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
          fontFamily: "sans-serif",
          boxSizing: "border-box",
          position: "relative",
        }}
      >
        {/* Top Signal Aurora hairline */}
        <div
          style={{
            position: "absolute",
            top: 0,
            left: 0,
            right: 0,
            height: "4px",
            background: auroraGradient,
            display: "flex",
          }}
        />

        <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between" }}>
          <div style={{ display: "flex", alignItems: "center", gap: "16px" }}>
            <svg width="42" height="42" viewBox="0 0 32 32" fill="none">
              <defs>
                <linearGradient id="ob-og-aurora" x1="18" y1="6" x2="26" y2="14" gradientUnits="userSpaceOnUse">
                  <stop offset="0%" stopColor="#38BDF8" />
                  <stop offset="52%" stopColor="#6366F1" />
                  <stop offset="100%" stopColor="#34D399" />
                </linearGradient>
              </defs>
              <rect x="0.5" y="0.5" width="31" height="31" rx="7" fill={surface} stroke={border} strokeWidth="1" />
              <path
                d="M15.5 9H10.5A4.5 4.5 0 0 0 6 13.5V21.5A4.5 4.5 0 0 0 10.5 26H18.5A4.5 4.5 0 0 0 23 21.5V16.5H19V20.8A1.2 1.2 0 0 1 17.8 22H11.2A1.2 1.2 0 0 1 10 20.8V14.2A1.2 1.2 0 0 1 11.2 13H15.5V9Z"
                fill={primary}
              />
              <path
                d="M18.5 6H21.5A4.5 4.5 0 0 1 26 10.5V13.5H22V11.2A1.2 1.2 0 0 0 20.8 10H18.5V6Z"
                fill="url(#ob-og-aurora)"
              />
            </svg>
            <span style={{ color: primary, fontSize: "28px", fontWeight: 600, letterSpacing: "-0.03em" }}>
              OutBuild
            </span>
          </div>
          <span style={{ color: muted, fontSize: "18px", letterSpacing: "-0.01em" }}>
            Better software. Built together.
          </span>
        </div>

        <div style={{ display: "flex", flexDirection: "column", gap: "18px", maxWidth: "960px" }}>
          <span style={{ color: "#38BDF8", fontSize: "18px", fontWeight: 500, letterSpacing: "0.1em", textTransform: "uppercase" }}>
            {kicker}
          </span>
          <span style={{ color: primary, fontSize: "62px", fontWeight: 500, lineHeight: 1.06, letterSpacing: "-0.04em" }}>
            {title}
          </span>
        </div>

        <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", borderTop: `1px solid ${border}`, paddingTop: "24px" }}>
          <span style={{ color: secondary, fontSize: "19px" }}>{new URL(site.marketingSiteUrl).host}</span>
          <span style={{ color: muted, fontSize: "17px" }}>Agentic Engineering Workspace · Apache-2.0</span>
        </div>
      </div>
    ),
    ogSize,
  );
}
