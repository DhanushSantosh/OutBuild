#!/usr/bin/env node
// Rasterizes the monochrome OutBuild app icon set (favicon.ico,
// apple-touch-icon.png, icon-192.png, icon-512.png, icon-512-maskable.png)
// from the canonical OutBuild Design System mark geometry.
//
// Usage: node scripts/generate-icons.mjs <landing|docs>

import { mkdir, writeFile } from "node:fs/promises";
import { resolve } from "node:path";
import sharp from "sharp";
import pngToIco from "png-to-ico";

const site = process.argv[2];
if (site !== "landing" && site !== "docs") {
  console.error("Usage: node scripts/generate-icons.mjs <landing|docs>");
  process.exit(1);
}

const repoRoot = resolve(import.meta.dirname, "..");
const publicDir = resolve(repoRoot, "sites", site, "public");

function markSvg(size) {
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${size}" height="${size}" viewBox="0 0 32 32" fill="none">
  <rect width="32" height="32" rx="7" fill="#09090B"/>
  <path d="M7 9.5A2.5 2.5 0 0 1 9.5 7H19.5v4H11v8.5H7V9.5Z" fill="#F4F4F5"/>
  <path d="M25 22.5a2.5 2.5 0 0 1-2.5 2.5H12.5v-4H21v-8.5h4v10Z" fill="#F4F4F5"/>
  <rect x="13.5" y="13.5" width="5" height="5" rx="1" fill="#F4F4F5"/>
</svg>`;
}

async function renderPng(outputName, size, { maskablePadding = 0 } = {}) {
  const outputPath = resolve(publicDir, outputName);
  if (maskablePadding > 0) {
    const inner = Math.round(size * (1 - maskablePadding * 2));
    const innerPng = await sharp(Buffer.from(markSvg(inner)), { density: 384 })
      .resize(inner, inner)
      .png()
      .toBuffer();
    await sharp({ create: { width: size, height: size, channels: 4, background: { r: 9, g: 9, b: 11, alpha: 1 } } })
      .composite([{ input: innerPng, gravity: "center" }])
      .png()
      .toFile(outputPath);
    return;
  }
  await sharp(Buffer.from(markSvg(size)), { density: 384 }).resize(size, size).png().toFile(outputPath);
}

await mkdir(publicDir, { recursive: true });

await renderPng("apple-touch-icon.png", 180);
await renderPng("icon-192.png", 192);
await renderPng("icon-512.png", 512);
await renderPng("icon-512-maskable.png", 512, { maskablePadding: 0.1 });

const icoSizes = [16, 32, 48];
const icoPngs = await Promise.all(
  icoSizes.map((size) => sharp(Buffer.from(markSvg(size)), { density: 384 }).resize(size, size).png().toBuffer())
);
const ico = await pngToIco(icoPngs);
await writeFile(resolve(publicDir, "favicon.ico"), ico);

console.log(`Generated OutBuild monochrome icon set for ${site} in ${publicDir}`);
