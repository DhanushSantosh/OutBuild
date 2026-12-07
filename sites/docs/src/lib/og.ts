import { readFile } from "node:fs/promises";
import { resolve } from "node:path";
import satori from "satori";
import { Resvg } from "@resvg/resvg-js";

const ogFontsDir = resolve(process.cwd(), "og-fonts");

const canvas = "#09090B";
const surface = "#111114";
const border = "#27272A";
const primary = "#F4F4F5";
const secondary = "#A1A1AA";
const muted = "#71717A";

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
          fontFamily: "Manrope"
        },
        children: [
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
                            { type: "rect", props: { width: "32", height: "32", rx: "7", fill: surface, stroke: border, strokeWidth: "1" } },
                            { type: "path", props: { d: "M7 9.5A2.5 2.5 0 0 1 9.5 7H19.5v4H11v8.5H7V9.5Z", fill: primary } },
                            { type: "path", props: { d: "M25 22.5a2.5 2.5 0 0 1-2.5 2.5H12.5v-4H21v-8.5h4v10Z", fill: primary } },
                            { type: "rect", props: { x: "13.5", y: "13.5", width: "5", height: "5", rx: "1", fill: primary } }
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
                      color: secondary,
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
