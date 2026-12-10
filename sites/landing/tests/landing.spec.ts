import { expect, test } from "@playwright/test";

const sections = [
  { id: "workspace", heading: "One shared control surface for every agent on the repo." },
  { id: "governance", heading: "Routine work runs fast. Elevated decisions stop at you." },
  { id: "integrity", heading: "Every claim, relay, and approval is hash-chained." },
  { id: "architecture", heading: "Start locally with SQLite. Move to PostgreSQL without rewriting workflows." },
] as const;

test("presents OutBuild hero, clean CTAs, and four narrative chapters in order", async ({ page, context }) => {
  await context.grantPermissions(["clipboard-read", "clipboard-write"]);
  await page.goto("/");

  await expect(page.getByRole("heading", { level: 1, name: /Better software\.\s*Built together\./ })).toBeVisible();
  await expect(page.locator(".hero-stage").getByRole("link", { name: "Install OutBuild", exact: true })).toHaveAttribute("href", "/download");
  await expect(page.getByRole("link", { name: "Docs", exact: true }).first()).toHaveAttribute("href", "https://docs.outbuild.dev");

  const ids = await page.locator("[data-product-section]").evaluateAll((els) => els.map((el) => el.id));
  expect(ids).toEqual(sections.map((s) => s.id));

  const closingCopy = page.locator(".closing-band button[data-copy-command]");
  if (await closingCopy.count()) {
    await closingCopy.click();
    await expect.poll(() => page.evaluate(() => navigator.clipboard.readText())).toContain("OUTBUILD_VERSION=");
  } else {
    await expect(page.locator(".closing-band").getByRole("link", { name: "Install OutBuild", exact: true })).toHaveAttribute("href", "/download");
  }
});

test("workspace blueprint switches cleanly between Command, Work, Relay, and Project views", async ({ page }) => {
  await page.goto("/");

  const app = page.locator("[data-workspace-blueprint]");
  await app.scrollIntoViewIfNeeded();
  await expect(app).toContainText("Claude Code");

  await app.getByRole("tab", { name: /Work/ }).click();
  await expect(app).toContainText("Declared work leases govern ownership");

  await app.getByRole("tab", { name: /Relay/ }).click();
  await expect(app).toContainText("INV-7F2A");
  await app.getByRole("option", { name: /INV-7F31/ }).click();
  await expect(app).toContainText("Active runtime execution");

  await app.getByRole("tab", { name: /Project/ }).click();
  await expect(app).toContainText("Registered Providers (v1.1.0)");
  await expect(app).toContainText("gemini");
});

test("governance console signs receipts and integrity chain detects tampering", async ({ page }) => {
  await page.goto("/");

  const consoleBox = page.locator("[data-governance-console]");
  await consoleBox.scrollIntoViewIfNeeded();
  await consoleBox.getByRole("button", { name: "Sign & approve" }).click();
  await expect(consoleBox).toContainText("APPROVED · SIGNED");
  await expect(consoleBox).toContainText("PERSONAL_AUTHORITATIVE");

  const integrity = page.locator("#integrity");
  await integrity.scrollIntoViewIfNeeded();
  await expect(integrity).toContainText("6 / 6 records verified");
  await integrity.locator("[data-tamper-toggle]").click();
  await expect(integrity).toContainText("Chain broken at #142");
  await expect(integrity).toContainText("MISMATCH");
  await integrity.locator("[data-tamper-toggle]").click();
  await expect(integrity).toContainText("6 / 6 records verified");
});

test("mobile navigation opens, closes, and preserves keyboard semantics", async ({ page, isMobile }) => {
  test.skip(!isMobile, "Mobile-only navigation behavior");
  await page.goto("/");

  const toggle = page.getByRole("button", { name: "Open navigation" });
  await expect(toggle).toHaveAttribute("aria-expanded", "false");
  await toggle.click();
  await expect(toggle).toHaveAttribute("aria-expanded", "true");
  await expect(page.getByRole("navigation", { name: "Primary navigation" })).toBeVisible();
  await page.getByRole("navigation", { name: "Primary navigation" }).getByRole("link", { name: "Architecture", exact: true }).click();
  await expect(toggle).toHaveAttribute("aria-expanded", "false");
});

test("navigation anchors land on real sections", async ({ page }) => {
  await page.goto("/");
  const hrefs = await page.locator("[data-site-navigation] a[href^='/#']").evaluateAll((links) => links.map((link) => link.getAttribute("href")));
  expect(hrefs.length).toBeGreaterThan(0);
  for (const href of hrefs) {
    await expect(page.locator(href!.slice(1)), `${href} must exist`).toHaveCount(1);
  }
});

test("supports a keyboard skip path", async ({ page }) => {
  await page.goto("/");
  await page.keyboard.press("Tab");
  const skipLink = page.getByRole("link", { name: "Skip to content" });
  await expect(skipLink).toBeFocused();
  await skipLink.press("Enter");
  await expect(page.locator("#main-content")).toBeFocused();
});

test("product sections remain readable without JavaScript", async ({ browser }) => {
  const context = await browser.newContext({ javaScriptEnabled: false });
  const page = await context.newPage();
  await page.goto("http://127.0.0.1:4333/");
  for (const { heading } of sections) {
    await expect(page.getByRole("heading", { level: 2, name: heading, exact: true })).toBeVisible();
  }
  await expect(page.getByRole("contentinfo")).toBeVisible();
  await context.close();
});

test("works cleanly with reduced motion and a 320px narrow viewport without horizontal overflow", async ({ page }) => {
  await page.emulateMedia({ reducedMotion: "reduce" });
  await page.setViewportSize({ width: 320, height: 740 });
  await page.goto("/");
  for (const { id } of sections) {
    const section = page.locator(`#${id}`);
    await section.scrollIntoViewIfNeeded();
    expect(await section.evaluate((el) => el.getBoundingClientRect().right)).toBeLessThanOrEqual(321);
  }
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(321);
});

test("provides a source build and displays installers only when available", async ({ page, context }) => {
  await context.grantPermissions(["clipboard-read", "clipboard-write"]);
  await page.goto("/download");

  await expect(page.getByRole("heading", { level: 1, name: /OutBuild, ready to run/ })).toBeVisible();
  await expect(page.getByRole("heading", { level: 2, name: "Building from source?" })).toBeVisible();
  const installer = page.getByRole("button", { name: "Copy Linux + macOS install command" });
  if (await installer.count()) {
    await expect(page.getByText("Verified release", { exact: true })).toBeVisible();
    await expect(page.getByRole("button", { name: "Copy Linux + macOS install command" })).toBeVisible();
  } else {
    await expect(page.getByText("No binary downloads", { exact: true })).toBeVisible();
    await expect(page.locator("code").filter({ hasText: "OUTBUILD_VERSION=" })).toHaveCount(0);
  }
  await page.getByRole("button", { name: "Copy Build from source command" }).click();
  await expect.poll(() => page.evaluate(() => navigator.clipboard.readText())).toContain("go build");
});

test("hydrates the download page without animation class drift", async ({ page }) => {
  const hydrationErrors: string[] = [];
  page.on("console", (message) => {
    if (message.type() === "error" && message.text().toLowerCase().includes("hydrat")) {
      hydrationErrors.push(message.text());
    }
  });

  await page.goto("/download");
  await expect(page.locator('[data-reveal="download-intro"]')).toHaveClass(/is-revealed/);
  expect(hydrationErrors).toEqual([]);
});

test("returns a branded not-found response", async ({ page }) => {
  const response = await page.goto("/missing-page");

  expect(response?.status()).toBe(404);
  await expect(page.getByRole("heading", { level: 1, name: "This page left the workspace scope." })).toBeVisible();
  await expect(page.getByRole("link", { name: /Return home/ })).toHaveAttribute("href", "/");
});

test("footer links to native pages and docs changelog", async ({ page }) => {
  await page.goto("/");

  const footer = page.locator(".site-footer");
  await expect(footer.getByRole("link", { name: "Releases", exact: true })).toHaveAttribute("href", "/releases");
  await expect(footer.getByRole("link", { name: "Security", exact: true })).toHaveAttribute("href", "/security");
  await expect(footer.getByRole("link", { name: "License", exact: true })).toHaveAttribute("href", "/license");
  await expect(footer.getByRole("link", { name: "Contact", exact: true })).toHaveAttribute("href", "/support");
  await expect(footer.getByRole("link", { name: "Privacy", exact: true })).toHaveAttribute("href", "/privacy");
  await expect(footer.getByRole("link", { name: "Changelog", exact: true })).toHaveAttribute(
    "href",
    "https://docs.outbuild.dev/releases/changelog/"
  );
});

test("shows the stable release archive", async ({ page }) => {
  await page.goto("/releases");

  await expect(page.getByRole("heading", { level: 1, name: /Nothing ships without a changelog/ })).toBeVisible();
  await expect(page.getByRole("heading", { name: "v1.1.0", exact: true })).toBeVisible();
  await expect(page.getByRole("article")).toContainText("Open Frequencies");
  await page.getByLabel("Release", { exact: true }).selectOption("v1.0.0");
  await expect(page.getByRole("article")).toContainText("Pilot");
  await expect(page.getByRole("link", { name: /Read the full changelog/ })).toHaveAttribute(
    "href",
    "https://docs.outbuild.dev/releases/changelog/"
  );
  await expect(page.getByRole("link", { name: /beta release archive/ })).toHaveCount(0);
});

test("shows Apache 2.0 text, clickable advisory/support links, and breadcrumb back navigation", async ({ page }) => {
  await page.goto("/license");
  await expect(page.getByRole("heading", { level: 1 })).toContainText("Use it. Modify it.");
  await expect(page.getByText(/TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION/)).toBeVisible();

  await page.goto("/security");
  await expect(page.locator("#advisory-url")).toHaveText("https://github.com/DhanushSantosh/OutBuild/security/advisories/new");
  await expect(page.getByRole("link", { name: /security\/advisories\/new/ })).toBeVisible();

  await page.goto("/support");
  await expect(page.getByRole("link", { name: "security policy" })).toHaveAttribute("href", "/security");
  await expect(page.getByRole("link", { name: /issues\/new/ })).toBeVisible();

  await page.goto("/privacy");
  await expect(page.getByRole("heading", { level: 1 })).toContainText("Nothing to disclose");
  await expect(page.getByRole("link", { name: "security policy" })).toHaveAttribute("href", "/security");

  await page.goto("/");
  await page.goto("/security");
  await page.getByRole("button", { name: "Back" }).click();
  await expect(page).toHaveURL("/");
});
