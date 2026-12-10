import fs from "node:fs";
import http from "node:http";
import type { AddressInfo } from "node:net";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { expect, test } from "@playwright/test";

const distDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../../server/web/dist");

interface MockServerState {
  statusPayload: Record<string, unknown>;
  publicPayload: Record<string, unknown>;
  publicEnabled: boolean;
  sseFail: boolean;
  pollHits: number;
  sseClients: Set<http.ServerResponse>;
}

function contentType(filePath: string): string {
  if (filePath.endsWith(".html")) return "text/html; charset=utf-8";
  if (filePath.endsWith(".css")) return "text/css; charset=utf-8";
  if (filePath.endsWith(".js")) return "text/javascript; charset=utf-8";
  return "application/octet-stream";
}

function createMockServer(
  state: MockServerState,
): Promise<{ baseUrl: string; close: () => Promise<void> }> {
  const server = http.createServer((req, res) => {
    const reqUrl = new URL(req.url ?? "/", "http://127.0.0.1");
    let pathname = reqUrl.pathname;
    if (pathname.startsWith("/presence/")) {
      pathname = pathname.slice("/presence".length);
    } else if (pathname === "/presence") {
      pathname = "/";
    }

    res.setHeader("Cache-Control", "no-store");
    res.setHeader(
      "Content-Security-Policy",
      "default-src 'self'; script-src 'self'; style-src 'self'; connect-src 'self'; frame-ancestors 'self'",
    );

    if (pathname === "/widget-host") {
      res.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
      res.end(
        '<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><title>Widget Host</title></head>' +
          "<body><main><h1>Blog</h1></main>" +
          '<state-of-me-status endpoint="/presence/v1/public/users/alice"></state-of-me-status>' +
          '<script defer src="/presence/widget.js?v=0.18.0"></script></body></html>',
      );
      return;
    }

    if (pathname === "/v1/accounts/stream" || pathname === "/v1/public/users/alice/stream") {
      if (state.sseFail) {
        res.writeHead(503, { "Content-Type": "application/json" });
        res.end(JSON.stringify({ detail: "SSE disabled" }));
        return;
      }
      if (pathname.includes("/public/") && !state.publicEnabled) {
        res.writeHead(404, { "Content-Type": "application/json" });
        res.end(JSON.stringify({ detail: "not found" }));
        return;
      }
      res.writeHead(200, {
        "Content-Type": "text/event-stream; charset=utf-8",
        "Cache-Control": "no-store",
      });
      const payload = pathname.includes("/public/") ? state.publicPayload : state.statusPayload;
      res.write(`event: snapshot\ndata: ${JSON.stringify(payload)}\n\n`);
      state.sseClients.add(res);
      req.on("close", () => state.sseClients.delete(res));
      return;
    }

    if (pathname === "/v1/accounts/status") {
      state.pollHits++;
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(JSON.stringify(state.statusPayload));
      return;
    }

    if (pathname === "/v1/public/users/alice") {
      state.pollHits++;
      if (!state.publicEnabled) {
        res.writeHead(404, { "Content-Type": "application/json" });
        res.end(JSON.stringify({ detail: "未开启公开分享" }));
        return;
      }
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(JSON.stringify(state.publicPayload));
      return;
    }

    if (pathname === "/v1/accounts/info") {
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(
        JSON.stringify({
          registration: true,
          groups: ["123456"],
          version: "0.18.0",
          sse: true,
        }),
      );
      return;
    }

    if (pathname === "/v1/accounts/me") {
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(
        JSON.stringify({
          name: "alice",
          devices: [{ id: "d1", label: "Pixel 9", platform: "android", phase: "synced" }],
          qq: ["111111"],
          groups: ["123456"],
          pending: [],
          public: state.publicEnabled,
          public_fields: ["app", "device_state.battery_percent"],
          group_scopes: { "123456": ["app"] },
          scope_revision: 3,
        }),
      );
      return;
    }

    if (pathname === "/v1/accounts/usage") {
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(
        JSON.stringify({
          status: "available",
          devices: [
            {
              device: "d1",
              device_label: "Pixel 9",
              timezone: "Asia/Shanghai",
              sampled_at: 1792800000,
              days: [
                {
                  date: "2026-12-09",
                  screen_ms: 14400000,
                  unlocked_ms: 10800000,
                  unlocks: 42,
                  hourly_screen_ms: Array.from({ length: 24 }, (_, i) =>
                    i === 10 ? 3600000 : 300000,
                  ),
                  apps: [
                    {
                      package: "com.example.reader",
                      label: "阅读器",
                      foreground_ms: 7200000,
                      sessions: 5,
                    },
                    {
                      package: "com.example.music",
                      label: "音乐",
                      foreground_ms: 3600000,
                      sessions: 3,
                    },
                  ],
                },
              ],
            },
          ],
        }),
      );
      return;
    }

    if (pathname === "/v1/accounts/public" || pathname === "/v1/accounts/devices/revoke") {
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(JSON.stringify({ ok: true, scope_revision: 4 }));
      return;
    }

    const mapped =
      pathname === "/"
        ? "index.html"
        : pathname === "/account"
          ? "account.html"
          : pathname.replace(/^\/+/, "");
    const target = path.resolve(distDir, mapped);
    if (
      !target.startsWith(distDir) ||
      !fs.existsSync(target) ||
      fs.statSync(target).isDirectory()
    ) {
      res.writeHead(404);
      res.end("Not Found");
      return;
    }
    res.writeHead(200, { "Content-Type": contentType(target) });
    fs.createReadStream(target).pipe(res);
  });

  return new Promise((resolve) => {
    server.listen(0, "127.0.0.1", () => {
      const addr = server.address() as AddressInfo;
      resolve({
        baseUrl: `http://127.0.0.1:${addr.port}`,
        close: () =>
          new Promise((done) => {
            for (const c of state.sseClients) c.end();
            server.close(() => done());
          }),
      });
    });
  });
}

test("Slate light and dark CSS variables match spec and toggle persists", async ({ page }) => {
  const state: MockServerState = {
    statusPayload: { status: "unavailable", devices: [] },
    publicPayload: { status: "unavailable", devices: [] },
    publicEnabled: true,
    sseFail: false,
    pollHits: 0,
    sseClients: new Set(),
  };
  const srv = await createMockServer(state);
  try {
    await page.emulateMedia({ colorScheme: "light" });
    await page.goto(`${srv.baseUrl}/presence/`);

    const readTokens = () =>
      page.evaluate(() => {
        const s = getComputedStyle(document.documentElement);
        return {
          bg: s.getPropertyValue("--som-bg").trim().toLowerCase(),
          primary: s.getPropertyValue("--som-primary").trim().toLowerCase(),
          fg: s.getPropertyValue("--som-fg").trim().toLowerCase(),
        };
      });

    expect(await readTokens()).toEqual({
      bg: "#eaf0f5",
      primary: "#235d91",
      fg: "#20354a",
    });

    await page.getByRole("button", { name: "深色" }).click();
    expect(await readTokens()).toEqual({
      bg: "#0f1822",
      primary: "#5fa0db",
      fg: "#e4edf5",
    });

    const savedTheme = await page.evaluate(() => localStorage.getItem("state-of-me:web-theme"));
    expect(savedTheme).toBe("dark");
  } finally {
    await srv.close();
  }
});

test("Zero requestAnimationFrame idle spin when no active media is playing", async ({ page }) => {
  const state: MockServerState = {
    statusPayload: {
      status: "available",
      devices: [
        {
          device: "pc-1",
          device_label: "Workstation",
          age_seconds: 2,
          expires_in: 40,
          app: "code.exe",
          app_details: { label: "VS Code" },
          device_state: { battery_percent: 90, charging: true },
        },
      ],
    },
    publicPayload: { status: "unavailable", devices: [] },
    publicEnabled: false,
    sseFail: false,
    pollHits: 0,
    sseClients: new Set(),
  };
  const srv = await createMockServer(state);
  try {
    await page.addInitScript(() => {
      const origRaf = window.requestAnimationFrame.bind(window);
      (window as unknown as { __rafCount: number }).__rafCount = 0;
      window.requestAnimationFrame = (cb: FrameRequestCallback) => {
        (window as unknown as { __rafCount: number }).__rafCount++;
        return origRaf(cb);
      };
    });

    await page.goto(`${srv.baseUrl}/presence/`);
    await expect(page.locator("#cards article")).toHaveCount(1);

    // Reset counter after initial render, then observe 1000ms idle period.
    await page.evaluate(() => {
      (window as unknown as { __rafCount: number }).__rafCount = 0;
    });
    await page.waitForTimeout(1050);

    const idleRafCount = await page.evaluate(
      () => (window as unknown as { __rafCount: number }).__rafCount,
    );
    expect(idleRafCount).toBeLessThanOrEqual(1);
  } finally {
    await srv.close();
  }
});

test("SSE falls back to polling when EventSource fails", async ({ page }) => {
  const state: MockServerState = {
    statusPayload: {
      status: "available",
      devices: [
        {
          device: "phone-1",
          device_label: "Pixel 9",
          age_seconds: 1,
          expires_in: 30,
          app: "reader",
        },
      ],
    },
    publicPayload: { status: "unavailable", devices: [] },
    publicEnabled: false,
    sseFail: true,
    pollHits: 0,
    sseClients: new Set(),
  };
  const srv = await createMockServer(state);
  try {
    await page.goto(`${srv.baseUrl}/presence/`);
    await expect(page.locator("#cards article")).toHaveCount(1);
    expect(state.pollHits).toBeGreaterThanOrEqual(1);
  } finally {
    await srv.close();
  }
});

test("Halo widget renders, expands/collapses, and clears on SSE unavailable", async ({ page }) => {
  const state: MockServerState = {
    statusPayload: { status: "unavailable", devices: [] },
    publicPayload: {
      status: "available",
      devices: [
        {
          device: "anon",
          expires_in: 30,
          age_seconds: 1,
          device_state: { battery_percent: 78 },
        },
      ],
    },
    publicEnabled: true,
    sseFail: false,
    pollHits: 0,
    sseClients: new Set(),
  };
  const srv = await createMockServer(state);
  try {
    await page.goto(`${srv.baseUrl}/widget-host`);
    const widget = page.locator("state-of-me-status");
    await expect(widget).toBeAttached();
    await expect(widget).toHaveAttribute("collapsed", "");

    const collapseBtn = widget.locator("button.collapse");
    await collapseBtn.click();
    await expect(widget).not.toHaveAttribute("collapsed", "");
    await expect(collapseBtn).toHaveAttribute("aria-expanded", "true");
    await expect(widget.locator(".state")).toContainText("设备近况");

    // Push SSE unavailable event
    for (const client of state.sseClients) {
      client.write('event: unavailable\ndata: {"status":"unavailable"}\n\n');
    }
    await expect(widget.locator(".state")).toContainText("暂无动态");
  } finally {
    await srv.close();
  }
});

test("Account page renders CSP-safe SVG charts, real visitor card preview, and non-blocking modal", async ({
  page,
}) => {
  const state: MockServerState = {
    statusPayload: { status: "unavailable", devices: [] },
    publicPayload: {
      status: "available",
      devices: [
        {
          device: "anon",
          expires_in: 45,
          age_seconds: 3,
          app: "com.example.reader",
          device_state: { battery_percent: 85 },
        },
      ],
    },
    publicEnabled: true,
    sseFail: false,
    pollHits: 0,
    sseClients: new Set(),
  };
  const srv = await createMockServer(state);
  try {
    let nativeDialogOpened = false;
    page.on("dialog", async (dialog) => {
      nativeDialogOpened = true;
      await dialog.dismiss();
    });

    await page.goto(`${srv.baseUrl}/presence/account`);
    await expect(page.locator("#account-panel")).toBeVisible();

    // Open usage section and verify SVG charts with zero inline style attributes
    await page.locator("summary", { hasText: "手机使用统计" }).click();
    await page.locator("#refresh-usage").click();
    await expect(page.locator("#usage-results svg.som-bar-chart")).toHaveCount(2);
    await expect(page.locator("#usage-results svg.som-h-bar")).toHaveCount(2);
    const inlineStylesInUsage = await page.locator("#usage-results [style]").count();
    expect(inlineStylesInUsage).toBe(0);

    // Open public section, preview visitor card, toggle raw JSON, and trigger non-blocking modal
    await page.locator("#public-details summary").first().click();
    await page.locator("#preview-public").click();
    await expect(page.locator("#public-preview-card article")).toHaveCount(1);
    await page.locator("#toggle-public-json").click();
    await expect(page.locator("#public-preview")).toBeVisible();

    await page.locator("#public-scopes button", { hasText: "选择全部现有字段" }).click();
    await expect(page.locator("#confirm-dialog")).toBeVisible();
    await page.locator("#confirm-cancel").click();
    await expect(page.locator("#confirm-dialog")).toBeHidden();
    expect(nativeDialogOpened).toBe(false);
  } finally {
    await srv.close();
  }
});
