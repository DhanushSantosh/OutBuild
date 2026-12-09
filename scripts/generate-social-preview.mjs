import { readFile, writeFile } from "node:fs/promises";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import satori from "satori";
import { Resvg } from "@resvg/resvg-js";

const rootDir = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const fontsDir = resolve(rootDir, "sites/docs/og-fonts");
const outputPath = resolve(rootDir, ".github/social-preview.png");

const canvas = "#09090B";
const surface = "#131317";
const border = "rgba(255, 255, 255, 0.12)";
const hairline = "rgba(255, 255, 255, 0.10)";
const primary = "#F4F4F5";
const secondary = "#A1A1AA";
const muted = "#7E7E87";
const signal = "#38BDF8";
const auroraBar = "linear-gradient(90deg, #38BDF8 0%, #6366F1 52%, #34D399 100%)";

const [manropeRegular, manropeBold] = await Promise.all([
  readFile(resolve(fontsDir, "manrope-400.ttf")),
  readFile(resolve(fontsDir, "manrope-700.ttf")),
]);

const svg = await satori(
  {
    type: "div",
    props: {
      style: {
        width: "1280px",
        height: "640px",
        boxSizing: "border-box",
        display: "flex",
        flexDirection: "column",
        justifyContent: "space-between",
        backgroundColor: canvas,
        backgroundImage:
          "radial-gradient(circle at 86% 16%, rgba(56, 189, 248, 0.11) 0%, rgba(99, 102, 241, 0.06) 36%, rgba(9, 9, 11, 0) 68%)",
        padding: "84px",
        fontFamily: "Manrope",
        position: "relative",
      },
      children: [
        {
          type: "div",
          props: {
            style: {
              position: "absolute",
              top: 0,
              left: 0,
              right: 0,
              height: "4px",
              background: auroraBar,
              display: "flex",
            },
          },
        },
        {
          type: "div",
          props: {
            style: {
              display: "flex",
              alignItems: "center",
              justifyContent: "space-between",
            },
            children: [
              {
                type: "div",
                props: {
                  style: { display: "flex", alignItems: "center", gap: "18px" },
                  children: [
                    {
                      type: "svg",
                      props: {
                        width: 56,
                        height: 56,
                        viewBox: "0 0 32 32",
                        fill: "none",
                        children: [
                          {
                            type: "defs",
                            props: {
                              children: [
                                {
                                  type: "linearGradient",
                                  props: {
                                    id: "ob-social-aurora",
                                    x1: "18",
                                    y1: "6",
                                    x2: "26",
                                    y2: "14",
                                    gradientUnits: "userSpaceOnUse",
                                    children: [
                                      { type: "stop", props: { offset: "0%", stopColor: "#38BDF8" } },
                                      { type: "stop", props: { offset: "52%", stopColor: "#6366F1" } },
                                      { type: "stop", props: { offset: "100%", stopColor: "#34D399" } },
                                    ],
                                  },
                                },
                              ],
                            },
                          },
                          {
                            type: "rect",
                            props: {
                              x: "0.5",
                              y: "0.5",
                              width: "31",
                              height: "31",
                              rx: "7",
                              fill: surface,
                              stroke: border,
                              strokeWidth: "1",
                            },
                          },
                          {
                            type: "path",
                            props: {
                              d: "M15.5 9H10.5A4.5 4.5 0 0 0 6 13.5V21.5A4.5 4.5 0 0 0 10.5 26H18.5A4.5 4.5 0 0 0 23 21.5V16.5H19V20.8A1.2 1.2 0 0 1 17.8 22H11.2A1.2 1.2 0 0 1 10 20.8V14.2A1.2 1.2 0 0 1 11.2 13H15.5V9Z",
                              fill: primary,
                            },
                          },
                          {
                            type: "path",
                            props: {
                              d: "M18.5 6H21.5A4.5 4.5 0 0 1 26 10.5V13.5H22V11.2A1.2 1.2 0 0 0 20.8 10H18.5V6Z",
                              fill: "url(#ob-social-aurora)",
                            },
                          },
                        ],
                      },
                    },
                    {
                      type: "span",
                      props: {
                        style: {
                          color: primary,
                          fontSize: "36px",
                          fontWeight: 700,
                          letterSpacing: "-0.03em",
                        },
                        children: "OutBuild",
                      },
                    },
                  ],
                },
              },
              {
                type: "span",
                props: {
                  style: {
                    color: muted,
                    fontSize: "18px",
                    fontWeight: 400,
                    letterSpacing: "0.01em",
                  },
                  children: "DhanushSantosh / OutBuild",
                },
              },
            ],
          },
        },
        {
          type: "div",
          props: {
            style: {
              display: "flex",
              flexDirection: "column",
              gap: "18px",
              maxWidth: "960px",
            },
            children: [
              {
                type: "span",
                props: {
                  style: {
                    color: signal,
                    fontSize: "15px",
                    fontWeight: 700,
                    letterSpacing: "0.14em",
                    textTransform: "uppercase",
                  },
                  children: "AGENTIC ENGINEERING WORKSPACE",
                },
              },
              {
                type: "span",
                props: {
                  style: {
                    color: primary,
                    fontSize: "58px",
                    fontWeight: 700,
                    lineHeight: 1.06,
                    letterSpacing: "-0.04em",
                  },
                  children: "Better software. Built together.",
                },
              },
              {
                type: "span",
                props: {
                  style: {
                    color: secondary,
                    fontSize: "22px",
                    fontWeight: 400,
                    lineHeight: 1.45,
                    letterSpacing: "-0.01em",
                    maxWidth: "880px",
                  },
                  children:
                    "Governed, event-sourced coordination for concurrent coding agents — leases, handoffs, approvals, and verifiable signed history.",
                },
              },
            ],
          },
        },
        {
          type: "div",
          props: {
            style: {
              display: "flex",
              alignItems: "center",
              justifyContent: "space-between",
              borderTop: `1px solid ${hairline}`,
              paddingTop: "24px",
            },
            children: [
              {
                type: "div",
                props: {
                  style: { display: "flex", alignItems: "center", gap: "12px" },
                  children: [
                    {
                      type: "span",
                      props: {
                        style: { color: primary, fontSize: "19px", fontWeight: 700 },
                        children: "outbuild.dev",
                      },
                    },
                    {
                      type: "span",
                      props: {
                        style: { color: muted, fontSize: "18px" },
                        children: "·",
                      },
                    },
                    {
                      type: "span",
                      props: {
                        style: { color: secondary, fontSize: "18px", fontWeight: 400 },
                        children: "docs.outbuild.dev",
                      },
                    },
                  ],
                },
              },
              {
                type: "span",
                props: {
                  style: { color: muted, fontSize: "17px", fontWeight: 400 },
                  children: "CLI · TUI · MCP · macOS  ·  Apache-2.0",
                },
              },
            ],
          },
        },
      ],
    },
  },
  {
    width: 1280,
    height: 640,
    fonts: [
      { name: "Manrope", data: manropeRegular, weight: 400, style: "normal" },
      { name: "Manrope", data: manropeBold, weight: 700, style: "normal" },
    ],
  },
);

const png = new Resvg(svg, { fitTo: { mode: "width", value: 1280 } }).render().asPng();
await writeFile(outputPath, png);
console.log(`Generated ${outputPath} (${png.byteLength} bytes)`);
