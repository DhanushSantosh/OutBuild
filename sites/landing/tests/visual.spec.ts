import { expect, test } from "@playwright/test";

const visualSnapshotTimeoutMilliseconds = 15_000;

test("landing page visual baselines", async ({ page }) => {
  await page.emulateMedia({ reducedMotion: "reduce" });
  await page.goto("/");
  await page.evaluate(() => document.fonts.ready);
  await expect(page).toHaveScreenshot("landing-hero.png", {
    timeout: visualSnapshotTimeoutMilliseconds
  });
  await page.goto("/#workspace");
  await expect(page).toHaveScreenshot("landing-workspace.png", {
    timeout: visualSnapshotTimeoutMilliseconds
  });
  await page.goto("/#integrity");
  await expect(page).toHaveScreenshot("landing-integrity.png", {
    timeout: visualSnapshotTimeoutMilliseconds
  });
  await page.goto("/download");
  await page.evaluate(() => document.fonts.ready);
  await expect(page).toHaveScreenshot("download-page.png", {
    timeout: visualSnapshotTimeoutMilliseconds
  });
});
