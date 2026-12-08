import { readFile } from "node:fs/promises";
import { resolve } from "node:path";
import satori from "satori";
import { Resvg } from "@resvg/resvg-js";

const ogFontsDir = resolve(process.cwd(), "og-fonts");

const canvas = "#09090B";
const surface = "#131317";
const border = "rgba(255, 255, 255, 0.12)";
const primary = "#F4F4F5";
const secondary = "#A1A1AA";
const muted = "#7E7E87";
const signal = "#38BDF8";
const auroraBar = "linear-gradient(90deg, #38BDF8 0%, #6366F1 52%, #34D399 100%)";

const docsHost = new URL(process.env.DOCS_SITE_URL ?? "https://docs.outbuild.dev").host;

let cachedFonts: Awaited<ReturnType<typeof loadFonts>> | undefined;

async function loadFonts() {
  const [manropeRegular, manropeBold] = await Promise.all([
    readFile(resolve(ogFontsDir, "manrope-400.ttf")),
    readFile(resolve(ogFontsDir, "manrope-700.ttf"))
  ]);
  return [
    { name: "Manrope", data: manropeRegular, weight: 400 as const, style: "normal" as const },
    { name: "Manrope", data: manropeBold, weight: 700 as const, style: "normal" as const }
  ];
}

export async function renderOgImage(title: string, kicker: string): Promise<Buffer> {
  cachedFonts ??= await loadFonts();

  const svg = await satori(
    {
      type: "div",
      props: {
        style: {
          width: "1200px",
          height: "630px",
          boxSizing: "border-box",
          display: "flex",
          flexDirection: "column",
          justifyContent: "space-between",
          background: canvas,
          padding: "64px 76px",
          fontFamily: "Manrope",
          position: "relative"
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
                display: "flex"
              }
            }
          },
          {
            type: "div",
            props: {
              style: { display: "flex", alignItems: "center", justifyContent: "space-between" },
              children: [
                {
                  type: "div",
                  props: {
                    style: { display: "flex", alignItems: "center", gap: "16px" },
                    children: [
                      {
                        type: "svg",
                        props: {
                          width: 42,
                          height: 42,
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
                                      id: "ob-docs-og-aurora",
                                      x1: "18",
                                      y1: "6",
                                      x2: "26",
                                      y2: "14",
                                      gradientUnits: "userSpaceOnUse",
                                      children: [
                                        { type: "stop", props: { offset: "0%", stopColor: "#38BDF8" } },
                                        { type: "stop", props: { offset: "52%", stopColor: "#6366F1" } },
                                        { type: "stop", props: { offset: "100%", stopColor: "#34D399" } }
                                      ]
                                    }
                                  }
                                ]
                              }
                            },
                            { type: "rect", props: { x: "0.5", y: "0.5", width: "31", height: "31", rx: "7", fill: surface, stroke: border, strokeWidth: "1" } },
                            {
                              type: "path",
                              props: {
                                d: "M15.5 9H10.5A4.5 4.5 0 0 0 6 13.5V21.5A4.5 4.5 0 0 0 10.5 26H18.5A4.5 4.5 0 0 0 23 21.5V16.5H19V20.8A1.2 1.2 0 0 1 17.8 22H11.2A1.2 1.2 0 0 1 10 20.8V14.2A1.2 1.2 0 0 1 11.2 13H15.5V9Z",
                                fill: primary
                              }
                            },
                            {
                              type: "path",
                              props: {
                                d: "M18.5 6H21.5A4.5 4.5 0 0 1 26 10.5V13.5H22V11.2A1.2 1.2 0 0 0 20.8 10H18.5V6Z",
                                fill: "url(#ob-docs-og-aurora)"
                              }
                            }
                          ]
                        }
                      },
                      {
                        type: "span",
                        props: {
                          style: { color: primary, fontSize: "28px", fontWeight: 700, letterSpacing: "-0.03em" },
                          children: "OutBuild Docs"
                        }
                      }
                    ]
                  }
                },
                {
                  type: "span",
                  props: { style: { color: muted, fontSize: "19px" }, children: "Better software. Built together." }
                }
              ]
            }
          },
          {
            type: "div",
            props: {
              style: { display: "flex", flexDirection: "column", gap: "18px", maxWidth: "960px" },
              children: [
                {
                  type: "span",
                  props: {
                    style: {
                      color: signal,
                      fontSize: "20px",
                      fontWeight: 700,
                      letterSpacing: "0.08em",
                      textTransform: "uppercase"
                    },
                    children: kicker
                  }
                },
                {
                  type: "span",
                  props: {
                    style: {
                      color: primary,
                      fontSize: "58px",
                      fontWeight: 700,
                      lineHeight: 1.08,
                      letterSpacing: "-0.035em"
                    },
                    children: title
                  }
                }
              ]
            }
          },
          {
            type: "div",
            props: {
              style: { display: "flex", alignItems: "center", justifyContent: "space-between", borderTop: `1px solid ${border}`, paddingTop: "24px" },
              children: [
                { type: "span", props: { style: { color: secondary, fontSize: "20px" }, children: docsHost } },
                { type: "span", props: { style: { color: muted, fontSize: "18px" }, children: "Operating manual · CLI & MCP reference" } }
              ]
            }
          }
        ]
      }
    } as unknown as Parameters<typeof satori>[0],
    { width: 1200, height: 630, fonts: cachedFonts }
  );

  const resvg = new Resvg(svg, { fitTo: { mode: "width", value: 1200 } });
  return resvg.render().asPng();
}
