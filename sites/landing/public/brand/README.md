# OutBuild Brand Assets

Canonical vector assets for **OutBuild** (`outbuild.dev`, `docs.outbuild.dev`, Desktop App, and CLI/TUI), governed by the OutBuild Unified Design System v3.1 (`sites/design-system/tokens.json` & `outbuild-tokens.css`).

## Mark Geometry (`Outward Frame`)
Built on a strict `32×32` architectural grid: a machined rounded-square `O` enclosure with a cantilevered upper-right quadrant carrying the **Signal Aurora** gradient (`#38BDF8 → #6366F1 → #34D399`, cycling slowly over 14s on animated surfaces and respecting `prefers-reduced-motion`).

## Included Sources
- `outbuild-mark.svg` — Static primary mark (`#F4F4F5` + Signal Aurora on `#09090B` tile, `32×32`)
- `outbuild-mark-animated.svg` — Animated primary mark (slow 14s Signal Aurora drift with automatic reduced-motion static fallback)
- `outbuild-mark-light.svg` — Light surface variant (`#09090B` + Deep Signal Aurora on `#F6F5F0` tile)
- `outbuild-wordmark.svg` — Horizontal dark lockup (`OutBuild`)
- `outbuild-wordmark-light.svg` — Horizontal light lockup (`OutBuild`)

## Raster Exports
`favicon.ico`, `apple-touch-icon.png` (180), `icon-192.png`, `icon-512.png`, and `icon-512-maskable.png` (with 10% safe zone) are generated directly from the identical `Outward Frame` vector geometry via `npm run sites:generate-icons`.

## License & Provenance
Original project-owned geometric SVG assets distributed under Apache-2.0.
