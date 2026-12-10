import fs from "node:fs";
import path from "node:path";
import { defineConfig } from "@playwright/test";

function findChromiumExecutable(): string | undefined {
  if (process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH) {
    return process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH;
  }
  if (process.env.CI) {
    return undefined;
  }
  const localAppData = process.env.LOCALAPPDATA ?? "";
  const candidates = [
    path.join(localAppData, "ms-playwright", "chromium-1200", "chrome-win64", "chrome.exe"),
    "D:\\cache\\playwright\\chromium-1200\\chrome-win64\\chrome.exe",
    "C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe",
    "C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe",
  ];
  return candidates.find((p) => p && fs.existsSync(p));
}

const executablePath = findChromiumExecutable();

export default defineConfig({
  testDir: "./tests",
  timeout: 30000,
  fullyParallel: false,
  reporter: "list",
  use: {
    headless: true,
    launchOptions: executablePath ? { executablePath } : undefined,
  },
});
