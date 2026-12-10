const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");

const html = fs.readFileSync("server/web/dist/account.html", "utf8");
const elements = new Map();
let scrolls = 0;

function element(tag = "div") {
  const el = {
    tagName: tag.toUpperCase(),
    value: "",
    textContent: "",
    hidden: false,
    open: false,
    disabled: false,
    checked: false,
    dataset: {},
    attributes: {},
    children: [],
    classList: {
      toggle() {},
      add() {},
      remove() {},
    },
    append(...items) {
      this.children.push(...items);
    },
    replaceChildren(...items) {
      this.children = items;
    },
    setAttribute(name, value) {
      this.attributes[name] = String(value);
    },
    removeAttribute(name) {
      delete this.attributes[name];
    },
    scrollIntoView() {
      scrolls++;
    },
    reportValidity() {
      return true;
    },
    focus() {},
    showModal() {
      this.open = true;
    },
    close() {
      this.open = false;
    },
  };
  return el;
}

for (const match of html.matchAll(/<(\w+)[^>]*\bid="([^"]+)"/g)) {
  elements.set(match[2], element(match[1]));
}

const account = {
  name: "alice",
  devices: [{ id: "phone", label: "Phone", platform: "android", phase: "paired" }],
  groups: [],
  pending: [],
  qq: [],
  public: true,
  public_fields: ["app"],
  scope_revision: 1,
};

const calls = [];
const context = vm.createContext({
  document: {
    documentElement: element("html"),
    activeElement: null,
    getElementById: (id) => {
      assert.ok(elements.has(id), id);
      return elements.get(id);
    },
    createElement: (tag) => element(tag),
    createElementNS: (_ns, tag) => element(tag),
  },
  location: { href: "https://example.com/presence/account", search: "", pathname: "/presence/account" },
  history: { replaceState() {} },
  URL,
  URLSearchParams,
  AbortSignal,
  Blob,
  performance: { now: () => 1000 },
  setTimeout: () => 1,
  clearTimeout() {},
  localStorage: {
    store: new Map(),
    getItem(k) {
      return this.store.get(k) ?? null;
    },
    setItem(k, v) {
      this.store.set(k, String(v));
    },
  },
  matchMedia: () => ({ matches: true }),
  navigator: { clipboard: { writeText: async () => {} } },
  fetch: async (url, options) => {
    calls.push([String(url), options]);
    const path = new URL(url).pathname;
    const data = path.endsWith("/info")
      ? { registration: true, groups: ["123456"] }
      : path.endsWith("/me")
        ? account
        : path.endsWith("/status")
          ? { devices: [] }
          : path.endsWith("/public/users/alice")
            ? {
                status: "available",
                devices: [{ device: "anon", expires_in: 30, age_seconds: 2, app: "reader" }],
              }
            : path.includes("/usage")
              ? {
                  status: "available",
                  devices: [
                    {
                      device: "phone",
                      device_label: "Phone",
                      timezone: "Asia/Shanghai",
                      sampled_at: 1792800000,
                      days: [
                        {
                          date: "2026-12-09",
                          screen_ms: 3600000,
                          unlocked_ms: 1800000,
                          unlocks: 12,
                          hourly_screen_ms: Array.from({ length: 24 }, () => 150000),
                          apps: [{ package: "com.reader", label: "Reader", foreground_ms: 1800000 }],
                        },
                      ],
                    },
                  ],
                }
              : {};
    return { ok: true, status: 200, json: async () => data };
  },
});

const accountScript = fs.readFileSync("server/web/dist/account.js", "utf8");
assert.ok(!/\bconfirm\s*\(/.test(accountScript), "account.js must not call blocking window.confirm()");
vm.runInContext(accountScript, context);

const settle = () => new Promise((resolve) => setImmediate(resolve));

(async () => {
  await settle();
  await settle();

  assert.equal(elements.get("group").tagName, "INPUT");
  assert.equal(elements.get("group-suggestions").children.length, 1);

  // Notifications must not scroll, replace focus or alter the disclosure state.
  context.message("Saved");
  assert.equal(elements.get("toast").hidden, false);
  assert.equal(scrolls, 0);
  elements.get("dismiss-toast").onclick();
  assert.equal(elements.get("toast").hidden, true);

  elements.get("group-consent").checked = true;
  elements.get("group").value = "654321";
  elements.get("group").oninput();
  assert.equal(elements.get("group-consent").checked, false);
  assert.equal(scrolls, 0);

  assert.equal(elements.get("device-details").open, false);
  elements.get("refresh-status").onclick();
  await settle();
  await settle();
  assert.equal(scrolls, 0);
  assert.equal(elements.get("device-details").open, false);

  // Only the explicit navigation button moves to the destination section.
  elements.get("next-action").onclick();
  await settle();
  await settle();
  assert.equal(scrolls, 1);

  // Verify SVG charts rendered on usage refresh
  await elements.get("refresh-usage").onclick();
  await settle();
  assert.ok(elements.get("usage-results").children.length > 0);

  // Verify real visitor card preview + JSON toggle
  await elements.get("preview-public").onclick();
  await settle();
  assert.equal(elements.get("public-preview-card").hidden, false);
  assert.equal(elements.get("public-preview").hidden, true);
  elements.get("toggle-public-json").onclick();
  assert.equal(elements.get("public-preview-card").hidden, true);
  assert.equal(elements.get("public-preview").hidden, false);

  console.log("Account toast, typed group, scroll, chart, modal and card preview contracts passed");
})().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
