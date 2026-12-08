#!/usr/bin/env node
// Rasterizes the OutBuild app icon set (favicon.ico, apple-touch-icon.png,
// icon-192.png, icon-512.png, icon-512-maskable.png) from the canonical
// OutBuild Design System v3.1 "Outward Frame" + Signal Aurora geometry.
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
  <defs>
    <linearGradient id="ob-icon-aurora" x1="18" y1="6" x2="26" y2="14" gradientUnits="userSpaceOnUse">
      <stop offset="0%" stop-color="#38BDF8"/>
      <stop offset="52%" stop-color="#6366F1"/>
      <stop offset="100%" stop-color="#34D399"/>
    </linearGradient>
  </defs>
  <rect width="32" height="32" rx="7" fill="#09090B"/>
  <path d="M15.5 9H10.5A4.5 4.5 0 0 0 6 13.5V21.5A4.5 4.5 0 0 0 10.5 26H18.5A4.5 4.5 0 0 0 23 21.5V16.5H19V20.8A1.2 1.2 0 0 1 17.8 22H11.2A1.2 1.2 0 0 1 10 20.8V14.2A1.2 1.2 0 0 1 11.2 13H15.5V9Z" fill="#F4F4F5"/>
  <path d="M18.5 6H21.5A4.5 4.5 0 0 1 26 10.5V13.5H22V11.2A1.2 1.2 0 0 0 20.8 10H18.5V6Z" fill="url(#ob-icon-aurora)"/>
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

console.log(`Generated OutBuild Outward Frame icon set for ${site} in ${publicDir}`);
