import { expect, test } from "@playwright/test";

const productSections = [
  {
    id: "features",
    heading: "No more overwritten files.",
    path: "/guide/work/"
  },
  {
    id: "handoffs",
    heading: "Nothing gets lost in chat.",
    path: "/agents/invocations/"
  },
  {
    id: "control",
    heading: "You approve what matters.",
    path: "/security/integrity/"
  },
  {
    id: "start",
    heading: "Start on your laptop. Scale to your team.",
    path: "/start/modes/"
  }
] as const;

test("presents the OutBuild positioning, quick install, and four product bands in order", async ({ page, context }) => {
  await context.grantPermissions(["clipboard-read", "clipboard-write"]);
  await page.goto("/");

  await expect(page.getByRole("heading", { level: 1, name: /Better software\.\s*Built together\./ })).toBeVisible();
  await expect(page.locator(".hero").getByRole("link", { name: "Install OutBuild", exact: true })).toHaveAttribute("href", "/download");
  await expect(page.getByRole("link", { name: "Docs", exact: true }).first()).toHaveAttribute("href", "https://docs.outbuild.dev");

  await page.locator(".install-pill button[data-copy-command]").click();
  await expect.poll(() => page.evaluate(() => navigator.clipboard.readText())).toContain("OUTBUILD_VERSION=");

  const ids = await page.locator("[data-product-section]").evaluateAll((sections) => sections.map((section) => section.id));
  expect(ids).toEqual(productSections.map((section) => section.id));
});

test("interactive workspace showcase switches views cleanly by click and keyboard", async ({ page }) => {
  await page.goto("/");

  const showcase = page.locator("[data-workspace-showcase]");
  await expect(showcase).toBeVisible();

  const activeTab = showcase.getByRole("tab", { name: /Active work/ });
  const requestsTab = showcase.getByRole("tab", { name: /Open requests/ });
  const approvalsTab = showcase.getByRole("tab", { name: /Your approval/ });
  const activityTab = showcase.getByRole("tab", { name: /Activity/ });

  await expect(activeTab).toHaveAttribute("aria-selected", "true");
  await expect(showcase).toContainText("Collision stopped automatically");

  await requestsTab.click();
  await expect(requestsTab).toHaveAttribute("aria-selected", "true");
  await expect(showcase).toContainText("outbuild attention");
  await expect(showcase).toContainText("Needs review");

  await requestsTab.focus();
  await page.keyboard.press("ArrowRight");
  await expect(approvalsTab).toHaveAttribute("aria-selected", "true");
  await expect(showcase).toContainText("WAITING FOR YOUR SIGN-OFF");
  await showcase.getByRole("button", { name: "Approve", exact: true }).click();
  await expect(showcase).toContainText("Signed and recorded in verified workspace history.");

  await approvalsTab.focus();
  await page.keyboard.press("ArrowRight");
  await expect(activityTab).toHaveAttribute("aria-selected", "true");
  await expect(showcase).toContainText("Approved Claude coordinator role");
  await expect(showcase).toContainText("Every decision attributed and tamper-proof");
});

test("interactive lane and approval cards respond immediately to user clicks", async ({ page }) => {
  await page.goto("/");

  const features = page.locator("#features");
  await features.scrollIntoViewIfNeeded();
  await expect(features).toContainText("Blocked");
  await features.getByRole("button", { name: "Claim src/billing/" }).click();
  await expect(features).toContainText("OpenCode claimed an open folder in parallel");

  const control = page.locator("#control");
  await control.scrollIntoViewIfNeeded();
  await expect(control).toContainText("421 verified actions");
  await control.getByRole("button", { name: "Approve", exact: true }).click();
  await expect(control).toContainText("Approved by you");
  await expect(control).toContainText("422 verified actions");
});

test("mobile navigation opens, closes, and preserves keyboard semantics", async ({ page, isMobile }) => {
  test.skip(!isMobile, "Mobile-only navigation behavior");
  await page.goto("/");

  const toggle = page.getByRole("button", { name: "Open navigation" });
  await expect(toggle).toHaveAttribute("aria-expanded", "false");
  await toggle.click();
  await expect(toggle).toHaveAttribute("aria-expanded", "true");
  await expect(page.getByRole("navigation", { name: "Primary navigation" })).toBeVisible();
  await page.getByRole("navigation", { name: "Primary navigation" }).getByRole("link", { name: "Control", exact: true }).click();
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

test("product bands reveal cleanly, link to real docs, and label desktop as planned", async ({ page }) => {
  await page.goto("/");
  for (const { id, heading, path } of productSections) {
    const section = page.locator(`#${id}`);
    await section.scrollIntoViewIfNeeded();
    await expect(section.getByRole("heading", { level: 2 })).toHaveText(heading);
    await expect(section.locator(".text-link").first()).toHaveAttribute("href", `https://docs.outbuild.dev${path}`);
    expect(await section.evaluate((el) => el.getBoundingClientRect().right)).toBeLessThanOrEqual(page.viewportSize()!.width + 1);
  }

  await expect(page.locator(".mode-card")).toHaveCount(2);
  await expect(page.locator(".desktop-band")).toContainText("Coming next · Planned");
});

test("product sections remain readable without JavaScript", async ({ browser }) => {
  const context = await browser.newContext({ javaScriptEnabled: false });
  const page = await context.newPage();
  await page.goto("http://127.0.0.1:4333/");
  for (const { heading } of productSections) {
    await expect(page.getByRole("heading", { level: 2, name: heading, exact: true })).toBeVisible();
  }
  await expect(page.getByRole("contentinfo")).toBeVisible();
  await context.close();
});

test("lower page works with reduced motion and a 320px narrow viewport", async ({ page }) => {
  await page.emulateMedia({ reducedMotion: "reduce" });
  await page.setViewportSize({ width: 320, height: 740 });
  await page.goto("/");
  for (const { id } of productSections) {
    const section = page.locator(`#${id}`);
    await section.scrollIntoViewIfNeeded();
    expect(await section.evaluate((el) => el.getBoundingClientRect().right)).toBeLessThanOrEqual(321);
    await expect(section.locator(".text-link").first()).toBeVisible();
  }
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(320);
});

test("reveals the footer after a reload", async ({ page }) => {
  await page.goto("/");
  await page.evaluate(() => window.scrollTo(0, document.documentElement.scrollHeight));
  await page.reload();

  const footer = page.locator(".site-footer");
  await footer.scrollIntoViewIfNeeded();
  await expect(footer).toHaveClass(/is-revealed/);
  await expect(footer.getByRole("link", { name: "OutBuild home" })).toBeVisible();
  await expect(footer.getByRole("navigation", { name: "Footer navigation" })).toBeVisible();
});

test("offers the verified OutBuild installer commands and build-from-source path", async ({ page, context }) => {
  await context.grantPermissions(["clipboard-read", "clipboard-write"]);
  await page.goto("/download");

  await expect(page.getByRole("heading", { level: 1, name: /OutBuild, ready to run/ })).toBeVisible();
  await expect(page.getByText("Verified release", { exact: true })).toBeVisible();
  await expect(page.locator("[data-copy-command]")).toHaveCount(3);
  await expect(page.locator("code").filter({ hasText: "OUTBUILD_VERSION=" })).toBeVisible();
  await expect(page.locator("code").filter({ hasText: "install.ps1" })).toBeVisible();
  await expect(page.getByRole("heading", { level: 2, name: "Building from source?" })).toBeVisible();

  await page.getByRole("button", { name: "Copy Linux + macOS install command" }).click();
  await expect(page.getByRole("button", { name: "Copy Linux + macOS install command" })).toContainText("Command copied");
  await expect.poll(() => page.evaluate(() => navigator.clipboard.readText())).toContain("OUTBUILD_VERSION=");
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

test("keeps beta history on docs and shows the stable releases", async ({ page }) => {
  await page.goto("/releases");

  await expect(page.getByRole("heading", { level: 1, name: /Nothing ships without a changelog/ })).toBeVisible();
  await expect(page.getByRole("heading", { name: "v1.1.0", exact: true })).toBeVisible();
  await expect(page.getByRole("article")).toContainText("Open Frequencies");
  await page.getByLabel("Release", { exact: true }).selectOption("v1.0.0");
  await expect(page.getByRole("article")).toContainText("Pilot");
  await expect(page.getByRole("link", { name: /Browse the beta release archive/ })).toHaveAttribute(
    "href",
    "https://docs.outbuild.dev/releases/changelog/#beta-archive"
  );
});

test("shows Apache 2.0 text, clickable advisory/support links, and breadcrumb back navigation", async ({ page }) => {
  await page.goto("/license");
  await expect(page.getByRole("heading", { level: 1 })).toContainText("Use it. Modify it.");
  await expect(page.getByText(/TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION/)).toBeVisible();

  await page.goto("/security");
  await expect(page.locator("#advisory-url")).toHaveText("https://github.com/DhanushSantosh/AgentComms/security/advisories/new");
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
