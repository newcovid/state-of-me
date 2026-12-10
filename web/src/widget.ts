import { FIELD_LABELS, GROUP_LABELS, LEAF_LABELS, WEB_SLATE_TOKENS } from "./generated/contracts";
import { SsePollingClient } from "./sse";
import type {
  DeviceSnapshot,
  MusicState,
  StatusPayload,
  UsageDeviceHistory,
  WhatPulseProfile,
} from "./types";

declare const module: { exports?: unknown } | undefined;

const own = (obj: unknown, key: string): boolean =>
  Object.prototype.hasOwnProperty.call(obj || {}, key);

function duration(ms: number): string {
  if (!Number.isFinite(ms)) return "";
  const seconds = Math.floor(Math.max(0, ms) / 1000);
  return seconds >= 3600
    ? `${Math.floor(seconds / 3600)}时 ${Math.floor(seconds / 60) % 60}分`
    : `${Math.floor(seconds / 60)}分 ${seconds % 60}秒`;
}

export function formatValue(key: string, value: unknown): string {
  if (value === null || value === undefined) return "";
  if (typeof value === "boolean") return value ? "是" : "否";
  if (typeof value === "number") {
    if (!Number.isFinite(value)) return "";
    if (["sampled_at", "received_at", "first_event_at", "expires_at"].includes(key)) {
      return new Date(value * 1000).toLocaleString();
    }
    if (key.endsWith("_ms")) return duration(value);
    if (key.endsWith("_percent")) return `${value}%`;
    if (key.endsWith("_mib")) return `${value.toLocaleString()} MiB`;
    if (key.endsWith("_seconds")) return `${value} 秒`;
    if (key.endsWith("_c")) return `${value} °C`;
    if (key.endsWith("_mv")) return `${value} mV`;
    return String(value);
  }
  if (key === "profiles" && Array.isArray(value)) {
    return (
      (value as WhatPulseProfile[])
        .map((p) =>
          [
            p.name || `Profile ${p.id ?? ""}`,
            p.active === true ? "当前启用" : "",
            p.created_at ? `创建于 ${p.created_at}` : "",
            p.updated_at ? `更新于 ${p.updated_at}` : "",
          ]
            .filter(Boolean)
            .join(" · "),
        )
        .join("；") || "暂无 Profile"
    );
  }
  if (typeof value === "object") return JSON.stringify(value);
  return String(value);
}

interface WidgetGroupModel {
  key: string;
  label: string;
  fields: Array<[string, unknown]>;
}

interface WidgetDeviceRow {
  id: string;
  label: string;
  groups: WidgetGroupModel[];
  music: MusicState | null;
}

export function model(
  devices: unknown,
  history: unknown = [],
): { rows: WidgetDeviceRow[]; history: Array<UsageDeviceHistory & { label: string }> } {
  const deviceList = Array.isArray(devices) ? (devices as DeviceSnapshot[]) : [];
  const rows = deviceList
    .filter((d) => Number.isFinite(d.expires_in) && d.expires_in > 0)
    .map((d, index) => {
      const groups: WidgetGroupModel[] = [];
      for (const [key, value] of Object.entries(d)) {
        if (
          ["device", "device_label", "expires_in", "age_seconds", "until", "music"].includes(key) ||
          value === null
        ) {
          continue;
        }
        const fields: Array<[string, unknown]> =
          typeof value === "object" && !Array.isArray(value)
            ? Object.entries(value as Record<string, unknown>)
            : [[key, value]];
        if (fields.length) {
          groups.push({
            key,
            label: GROUP_LABELS[key] || FIELD_LABELS[key] || LEAF_LABELS[key] || key,
            fields,
          });
        }
      }
      const music =
        d.music?.playing === true &&
        [undefined, "unknown", "playing"].includes(d.music.playback_status)
          ? d.music
          : null;
      return {
        id: String(d.device || index),
        label: d.device_label || `设备 ${index + 1}`,
        groups,
        music,
      };
    })
    .filter((d) => d.groups.length || d.music);

  const historyList = Array.isArray(history) ? (history as UsageDeviceHistory[]) : [];
  const histories = historyList.map((d, index) => ({
    ...d,
    label:
      d.device_label ||
      `设备 ${deviceList.findIndex((x) => x.device === d.device) + 1 || index + 1}`,
  }));

  return { rows, history: histories };
}

export function playback(
  m: MusicState,
  elapsed: number,
): { position: number | null; duration: number | null; line: string; next: string } {
  const known =
    typeof m.position_ms === "number" &&
    Number.isFinite(m.position_ms) &&
    m.position_known !== false;
  const limit =
    typeof m.duration_ms === "number" && Number.isFinite(m.duration_ms) && m.duration_ms > 0
      ? m.duration_ms
      : null;
  const rate =
    typeof m.playback_rate === "number" && Number.isFinite(m.playback_rate)
      ? Math.max(0, m.playback_rate)
      : 1;
  const position = known
    ? Math.min(
        limit ?? Number.POSITIVE_INFINITY,
        Math.max(0, (m.position_ms ?? 0) + elapsed * rate),
      )
    : null;
  let line = typeof m.lyric === "string" ? m.lyric : "";
  let next = "";
  const w = m.lyric_window;
  if (known && position !== null && w && Array.isArray(w.lines)) {
    line = "";
    if (position >= w.start_ms && position < w.end_ms) {
      for (let i = 0; i < w.lines.length; i++) {
        if (w.lines[i].at_ms <= position) {
          line = w.lines[i].text || "";
          next = w.lines[i + 1]?.text || "";
        } else {
          break;
        }
      }
    }
  }
  return { position, duration: limit, line, next };
}

interface WidgetPlayerItem {
  m: MusicState;
  line: HTMLElement;
  next: HTMLElement;
  bar: HTMLProgressElement;
  time: HTMLElement;
}

type WidgetEntry = DeviceSnapshot & { until: number };

const WIDGET_STYLES = `
:host{
  --som-fallback-bg:${WEB_SLATE_TOKENS.light.surface};
  --som-fallback-fg:${WEB_SLATE_TOKENS.light.fg};
  --som-fallback-border:${WEB_SLATE_TOKENS.light.border};
  --som-fallback-primary:${WEB_SLATE_TOKENS.light.primary};
  --som-fallback-muted:${WEB_SLATE_TOKENS.light.fg_muted};
  position:fixed;right:22px;bottom:22px;z-index:1000;display:block;
  width:min(332px,calc(100vw - 28px));
  color:var(--som-fg,var(--som-fallback-fg));
  font:14px/1.55 "Segoe UI","PingFang SC","Microsoft YaHei",system-ui,sans-serif;
  contain:layout style;
  transition:width .22s ease;
}
@media (prefers-color-scheme: dark){
  :host{
    --som-fallback-bg:${WEB_SLATE_TOKENS.dark.surface};
    --som-fallback-fg:${WEB_SLATE_TOKENS.dark.fg};
    --som-fallback-border:${WEB_SLATE_TOKENS.dark.border};
    --som-fallback-primary:${WEB_SLATE_TOKENS.dark.primary};
    --som-fallback-muted:${WEB_SLATE_TOKENS.dark.fg_muted};
  }
}
*{box-sizing:border-box}
section{
  background:var(--som-bg,var(--som-fallback-bg));
  border:1px solid var(--som-border,var(--som-fallback-border));
  border-radius:18px;
  box-shadow:0 12px 40px rgba(15,24,34,.22);
  overflow:hidden;
}
header{
  display:flex;align-items:center;gap:8px;padding:10px 12px;
  border-bottom:1px solid var(--som-border,var(--som-fallback-border));
  transition:border-color .22s ease;
}
.grip{flex:1;cursor:grab;touch-action:none;text-align:left;font-size:12px;color:inherit}
.dot{display:inline-block;width:6px;height:6px;background:var(--som-primary,var(--som-fallback-primary));border-radius:50%;margin-right:8px}
button{font:inherit;color:inherit;background:none;border:0;border-radius:8px;cursor:pointer;min-height:36px;min-width:36px;padding:5px 9px}
button:hover{background:#8882}
button:focus-visible{outline:2px solid var(--som-primary,var(--som-fallback-primary));outline-offset:-2px}
.body-collapse{
  display:grid;
  grid-template-rows:1fr;
  opacity:1;
  transition:grid-template-rows .24s cubic-bezier(.22,1,.36,1),opacity .2s ease;
}
.body-inner{overflow:hidden;min-height:0}
.body{padding:18px;max-height:min(640px,70vh);overflow-y:auto;overscroll-behavior:contain}
.summary:empty{display:none}
.device{padding:0 0 14px}
.device+.device{padding-top:10px;border-top:1px solid #8883}
details{margin:8px 0}
summary{cursor:pointer;padding:7px 0;font-weight:600}
dl{margin:4px 0 12px}
dt{font-size:11px;opacity:.7;margin-top:7px}
dd{margin:1px 0 0;overflow-wrap:anywhere;font-size:12px}
.media-card{padding:10px 0;border-top:1px solid #8883}
.media-card .lyrics{padding:10px 0}
.updated{font-size:10px;opacity:.65;margin:12px 0 0}
.empty-note{margin:4px 0 10px;opacity:.72;font-size:13px}
.state{display:inline-block;max-width:180px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;vertical-align:middle}
:host([collapsed]) .state{max-width:100px}
.track{display:flex;gap:14px;align-items:center}
.disc{flex-shrink:0;width:52px;height:52px;border-radius:50%;background:repeating-radial-gradient(circle,#242424 0 3px,#383838 4px 5px);display:grid;place-items:center;border:1px solid #7776}
.disc:after{content:'♪';display:grid;place-items:center;border-radius:50%;width:22px;height:22px;background:#b9b4a7;color:#242424;font-size:13px}
.meta{min-width:0}
.title{font-weight:650;font-size:15px;overflow-wrap:anywhere}
.artist{font-size:12px;opacity:.7;margin-top:3px;overflow-wrap:anywhere}
.album{font-size:11px;opacity:.6;margin-top:5px;overflow-wrap:anywhere}
.lyrics{padding:20px 0 12px;text-align:center}
.line{font-family:inherit;font-size:16px;line-height:1.8;overflow-wrap:anywhere;min-height:52px;display:grid;align-items:center;margin:0}
.next{font-size:12px;opacity:.55;overflow-wrap:anywhere;margin:8px 0 0;min-height:19px}
progress{width:100%;height:3px;display:block;border:0;accent-color:var(--som-primary,var(--som-fallback-primary));background:#8883}
progress::-webkit-progress-bar{background:#8883}
progress::-webkit-progress-value{background:var(--som-primary,var(--som-fallback-primary))}
.time{font-size:11px;opacity:.65;font-variant-numeric:tabular-nums;text-align:right;margin:7px 0}
.actions{display:flex;justify-content:space-between;align-items:center;gap:8px;margin-top:7px}
.hint{font-size:10px;opacity:.6}
.actions button{font-size:11px}
[hidden]{display:none!important}
:host([collapsed]){width:220px}
:host([collapsed]) .body-collapse{grid-template-rows:0fr;opacity:0;pointer-events:none}
:host([collapsed]) header{border-bottom-color:transparent}
@media(max-width:480px){:host{right:14px;bottom:14px;width:min(290px,calc(100vw - 28px))}}
@media(prefers-reduced-motion:reduce){:host,header,.body-collapse,*{transition:none!important;animation:none!important}}
`;

function registerWidget(): void {
  if (typeof customElements === "undefined" || customElements.get("state-of-me-status")) {
    return;
  }

  class Presence extends HTMLElement {
    root?: ShadowRoot;
    nodes!: Record<string, HTMLElement>;
    bar!: HTMLProgressElement;
    bodyCollapse?: HTMLElement;
    sections: Record<string, boolean> = {};
    entries: WidgetEntry[] = [];
    history: UsageDeviceHistory[] = [];
    players: WidgetPlayerItem[] = [];
    anchor = 0;
    fetchedWall = 0;
    busy = false;
    animation: number | null = null;
    expiryTimer: ReturnType<typeof setTimeout> | null = null;
    themeFrame: number | null = null;
    drag: { x: number; y: number; left: number; top: number } | null = null;
    sseClient: SsePollingClient<StatusPayload> | null = null;
    abort?: AbortController;
    observer?: MutationObserver;
    colorPreference?: MediaQueryList;
    onResize?: () => void;
    onVisibilityChange?: () => void;
    scheduleTheme?: () => void;
    theme?: () => void;

    connectedCallback(): void {
      if (this.sseClient) return;
      if (!this.root) {
        this.root = this.attachShadow({ mode: "open" });
        this.root.innerHTML = `<style>${WIDGET_STYLES}</style><section aria-label="公开近况"><header><button class="grip" aria-label="拖动状态卡片，或使用方向键移动"><span class="dot"></span><span class="state">正在更新</span></button><button class="reset" title="恢复默认位置" aria-label="恢复默认位置">⌖</button><button class="collapse" aria-label="收起状态卡片" aria-expanded="true" aria-controls="som-widget-body">−</button></header><div class="body-collapse" id="som-widget-body"><div class="body-inner"><div class="body"><div class="summary"></div><p class="empty-note">暂时没有可展示的近况</p><div class="music" hidden><div class="track"><div class="disc" aria-hidden="true"></div><div class="meta"><div class="title">暂无公开音乐</div><div class="artist"></div><div class="album"></div></div></div><div class="lyrics"><p class="line">音乐响起时，在这里见。</p><p class="next"></p></div><progress aria-label="歌曲进度" max="1" value="0"></progress><p class="time">—</p><div class="actions"><span class="hint">来自设备分享</span><button class="toggle">收起歌词</button></div></div><p class="updated"></p></div></div></div></section>`;

        this.nodes = {};
        for (const name of [
          "grip",
          "state",
          "reset",
          "collapse",
          "title",
          "artist",
          "album",
          "lyrics",
          "line",
          "next",
          "time",
          "toggle",
          "summary",
          "music",
          "empty-note",
          "updated",
          "hint",
        ]) {
          this.nodes[name] = this.root.querySelector(`.${name}`) as HTMLElement;
        }
        this.bar = this.root.querySelector("progress") as HTMLProgressElement;
        this.bodyCollapse = this.root.querySelector(".body-collapse") as HTMLElement;

        this.nodes.collapse.onclick = () => {
          const collapsed = this.toggleAttribute("collapsed");
          this.syncCollapseState(collapsed);
          this.clamp();
          this.savePreferences();
        };

        this.root.addEventListener("keydown", (event: Event) => {
          const ke = event as KeyboardEvent;
          if (ke.key === "Escape" && !this.hasAttribute("collapsed")) {
            ke.preventDefault();
            this.setAttribute("collapsed", "");
            this.syncCollapseState(true);
            this.savePreferences();
            this.nodes.collapse.focus();
          }
        });

        this.nodes.toggle.onclick = () => {
          this.nodes.lyrics.hidden = !this.nodes.lyrics.hidden;
          this.nodes.toggle.textContent = this.nodes.lyrics.hidden ? "展开歌词" : "收起歌词";
          this.clamp();
          this.savePreferences();
        };

        this.nodes.reset.onclick = () => {
          this.style.left = "";
          this.style.top = "";
          this.style.right = "";
          this.style.bottom = "";
          this.savePreferences();
        };

        this.nodes.grip.onpointerdown = (e: PointerEvent) => {
          if (e.button !== 0) return;
          const rect = this.getBoundingClientRect();
          this.drag = { x: e.clientX, y: e.clientY, left: rect.left, top: rect.top };
          this.nodes.grip.setPointerCapture(e.pointerId);
        };

        this.nodes.grip.onpointermove = (e: PointerEvent) => {
          if (this.drag) {
            this.move(
              this.drag.left + e.clientX - this.drag.x,
              this.drag.top + e.clientY - this.drag.y,
            );
          }
        };

        this.nodes.grip.onpointerup = this.nodes.grip.onpointercancel = () => {
          this.drag = null;
          this.savePreferences();
        };

        this.nodes.grip.onkeydown = (e: KeyboardEvent) => {
          const delta: Record<string, [number, number]> = {
            ArrowLeft: [-16, 0],
            ArrowRight: [16, 0],
            ArrowUp: [0, -16],
            ArrowDown: [0, 16],
          };
          const moveBy = delta[e.key];
          if (moveBy) {
            e.preventDefault();
            const r = this.getBoundingClientRect();
            this.move(r.left + moveBy[0], r.top + moveBy[1]);
            this.savePreferences();
          }
        };
      }

      this.sections = {};
      try {
        this.sections =
          JSON.parse(localStorage.getItem("state-of-me:widget-sections:v1") || "null") || {};
      } catch {
        // Ignore storage parse failure.
      }
      this.restorePreferences();

      this.onResize = () => this.clamp();
      globalThis.addEventListener?.("resize", this.onResize);

      this.onVisibilityChange = () => {
        if (typeof document !== "undefined" && document.visibilityState === "visible") {
          this.sseClient?.refreshNow();
        }
        this.syncAnimation();
      };
      if (typeof document !== "undefined" && typeof document.addEventListener === "function") {
        document.addEventListener("visibilitychange", this.onVisibilityChange);
      }

      this.theme = () => {
        if (typeof getComputedStyle !== "function" || typeof document === "undefined") return;
        const body = document.body ? getComputedStyle(document.body) : null;
        const html = getComputedStyle(document.documentElement);
        const dark = Boolean(this.colorPreference?.matches);
        const tokens = dark ? WEB_SLATE_TOKENS.dark : WEB_SLATE_TOKENS.light;

        const hostBg =
          body?.backgroundColor &&
          body.backgroundColor !== "rgba(0, 0, 0, 0)" &&
          body.backgroundColor !== "transparent"
            ? body.backgroundColor
            : html.backgroundColor &&
                html.backgroundColor !== "rgba(0, 0, 0, 0)" &&
                html.backgroundColor !== "transparent"
              ? html.backgroundColor
              : tokens.surface;
        const hostFg = body?.color || tokens.fg;

        this.style.setProperty("--som-fg", hostFg);
        this.style.setProperty("--som-bg", hostBg);
        this.style.setProperty("--som-border", tokens.border);
        this.style.setProperty("--som-primary", tokens.primary);
      };

      this.scheduleTheme = () => {
        if (this.themeFrame !== null) cancelAnimationFrame(this.themeFrame);
        if (typeof requestAnimationFrame === "function") {
          this.themeFrame = requestAnimationFrame(() => {
            this.themeFrame = null;
            this.theme?.();
          });
        } else {
          this.theme?.();
        }
      };

      if (typeof MutationObserver !== "undefined" && typeof document !== "undefined") {
        this.observer = new MutationObserver(this.scheduleTheme);
        this.observer.observe(document.documentElement, { attributes: true });
        if (document.body) {
          this.observer.observe(document.body, { attributes: true });
        }
      }
      if (typeof matchMedia === "function") {
        this.colorPreference = matchMedia("(prefers-color-scheme: dark)");
        this.colorPreference.addEventListener?.("change", this.scheduleTheme);
      }
      if (typeof document !== "undefined" && document.body) {
        document.body.addEventListener("transitionend", this.scheduleTheme);
      }

      this.theme();
      this.startTransport();
    }

    syncCollapseState(collapsed: boolean): void {
      if (!this.nodes?.collapse) return;
      this.nodes.collapse.textContent = collapsed ? "+" : "−";
      this.nodes.collapse.setAttribute("aria-label", collapsed ? "展开状态卡片" : "收起状态卡片");
      this.nodes.collapse.setAttribute("aria-expanded", String(!collapsed));
      if (this.bodyCollapse) {
        this.bodyCollapse.setAttribute("aria-hidden", String(collapsed));
        if ("inert" in this.bodyCollapse) {
          (this.bodyCollapse as HTMLElement & { inert: boolean }).inert = collapsed;
        }
      }
    }

    restorePreferences(): void {
      let prefs: {
        collapsed?: boolean;
        lyricsHidden?: boolean;
        position?: { x: number; y: number };
      } = {};
      try {
        const value = JSON.parse(localStorage.getItem("state-of-me:widget-ui:v1") || "null");
        if (value && typeof value === "object") prefs = value;
      } catch {
        // Ignore storage error.
      }
      const collapsed = typeof prefs.collapsed === "boolean" ? prefs.collapsed : true;
      this.toggleAttribute("collapsed", collapsed);
      this.syncCollapseState(collapsed);
      this.nodes.lyrics.hidden = prefs.lyricsHidden === true;
      this.nodes.toggle.textContent = this.nodes.lyrics.hidden ? "展开歌词" : "收起歌词";
      if (
        prefs.position &&
        Number.isFinite(prefs.position.x) &&
        Number.isFinite(prefs.position.y)
      ) {
        this.move(prefs.position.x, prefs.position.y);
      }
    }

    savePreferences(): void {
      const position = this.style.left
        ? { x: Number.parseFloat(this.style.left), y: Number.parseFloat(this.style.top) }
        : null;
      try {
        localStorage.setItem(
          "state-of-me:widget-ui:v1",
          JSON.stringify({
            collapsed: this.hasAttribute("collapsed"),
            lyricsHidden: this.nodes.lyrics.hidden,
            position,
          }),
        );
      } catch {
        // Ignore storage errors.
      }
    }

    move(x: number, y: number): void {
      this.style.right = "auto";
      this.style.bottom = "auto";
      this.style.left = `${Math.max(8, Math.min(x, innerWidth - this.offsetWidth - 8))}px`;
      this.style.top = `${Math.max(8, Math.min(y, innerHeight - this.offsetHeight - 8))}px`;
    }

    clamp(): void {
      const r = this.getBoundingClientRect();
      if (this.style.left || r.right > innerWidth || r.bottom > innerHeight) {
        this.move(r.left, r.top);
      }
    }

    disconnectedCallback(): void {
      this.sseClient?.stop();
      this.sseClient = null;
      this.cancelAnimation();
      this.clearExpiryTimer();
      this.abort?.abort();
      this.observer?.disconnect();
      if (this.themeFrame !== null && typeof cancelAnimationFrame === "function") {
        cancelAnimationFrame(this.themeFrame);
        this.themeFrame = null;
      }
      this.colorPreference?.removeEventListener?.("change", this.scheduleTheme!);
      if (typeof document !== "undefined") {
        document.body?.removeEventListener("transitionend", this.scheduleTheme!);
        if (this.onVisibilityChange) {
          document.removeEventListener?.("visibilitychange", this.onVisibilityChange);
        }
      }
      if (this.onResize) {
        globalThis.removeEventListener?.("resize", this.onResize);
      }
      this.entries = [];
      this.history = [];
      this.players = [];
    }

    private cancelAnimation(): void {
      if (this.animation !== null && typeof cancelAnimationFrame === "function") {
        cancelAnimationFrame(this.animation);
      }
      this.animation = null;
    }

    private clearExpiryTimer(): void {
      if (this.expiryTimer !== null) {
        clearTimeout(this.expiryTimer);
        this.expiryTimer = null;
      }
    }

    private hasActiveMedia(): boolean {
      return this.players.length > 0;
    }

    private scheduleNearestExpiry(now: number): void {
      this.clearExpiryTimer();
      if (!this.entries.length || typeof setTimeout !== "function") return;
      let nearest = Number.POSITIVE_INFINITY;
      for (const entry of this.entries) {
        if (entry.until < nearest) nearest = entry.until;
      }
      if (Number.isFinite(nearest)) {
        const delay = Math.max(50, Math.min(120000, Math.ceil(nearest - now) + 20));
        this.expiryTimer = setTimeout(() => {
          this.expiryTimer = null;
          this.render();
        }, delay);
      }
    }

    private syncAnimation(): void {
      this.cancelAnimation();
      this.clearExpiryTimer();
      if (!this.isConnected) return;
      const visible = typeof document === "undefined" || document.visibilityState === "visible";
      if (visible && this.hasActiveMedia() && typeof requestAnimationFrame === "function") {
        this.animation = requestAnimationFrame(() => this.frame());
      } else if (this.entries.length > 0) {
        this.scheduleNearestExpiry(performance.now());
      }
    }

    text(node: HTMLElement, value: string): void {
      if (node.textContent !== value) node.textContent = value;
    }

    section(parent: HTMLElement, key: string, title: string, open = false): HTMLDetailsElement {
      const box = document.createElement("details");
      const caption = document.createElement("summary");
      caption.textContent = title;
      box.append(caption);
      box.open = own(this.sections, key) ? this.sections[key] === true : open;
      box.ontoggle = () => {
        this.sections[key] = box.open;
        try {
          localStorage.setItem("state-of-me:widget-sections:v1", JSON.stringify(this.sections));
        } catch {
          // Ignore storage error.
        }
        this.clamp();
      };
      parent.append(box);
      return box;
    }

    fields(parent: HTMLElement, entries: Array<[string, unknown]>): void {
      const dl = document.createElement("dl");
      for (const [key, value] of entries) {
        if (value === null || value === undefined) continue;
        const dt = document.createElement("dt");
        const dd = document.createElement("dd");
        dt.textContent = LEAF_LABELS[key] || FIELD_LABELS[key] || key;
        dd.textContent = formatValue(key, value);
        dl.append(dt, dd);
      }
      parent.append(dl);
    }

    media(parent: HTMLElement, m: MusicState, key: string): void {
      const box = document.createElement("div");
      box.className = "media-card";
      parent.append(box);
      for (const [field, cls] of [
        ["title", "title"],
        ["artist", "artist"],
        ["album", "album"],
      ] as const) {
        if (own(m, field)) {
          const el = document.createElement("div");
          el.className = cls;
          el.textContent = String(m[field] ?? "");
          box.append(el);
        }
      }
      const lyrics = this.section(box, `${key}:lyrics`, "歌词", !this.nodes.lyrics.hidden);
      lyrics.hidden = !own(m, "lyric") && !own(m, "lyric_window");
      const line = document.createElement("p");
      const next = document.createElement("p");
      line.className = "line";
      next.className = "next";
      lyrics.append(line, next);
      const bar = document.createElement("progress");
      const time = document.createElement("p");
      bar.setAttribute("aria-label", "歌曲进度");
      time.className = "time";
      box.append(bar, time);

      const extras = Object.entries(m).filter(
        ([k]) =>
          ![
            "title",
            "artist",
            "album",
            "lyric",
            "lyric_window",
            "position_ms",
            "duration_ms",
            "position_known",
            "playing",
            "playback_status",
          ].includes(k),
      );
      if (extras.length) {
        this.fields(this.section(box, `${key}:media-info`, "媒体详情"), extras);
      }
      this.players.push({ m, line, next, bar, time });
    }

    render(): void {
      const now = performance.now();
      this.entries = (this.entries || []).filter((d) => d.until > now);
      const view = model(
        this.entries.map((d) => ({ ...d, expires_in: (d.until - now) / 1000 })),
        this.history,
      );
      this.players = [];
      this.nodes.music.hidden = true;
      this.nodes["empty-note"].hidden = Boolean(view.rows.length || view.history.length);
      this.nodes.summary.replaceChildren();

      for (const row of view.rows) {
        const device = this.section(this.nodes.summary, `device:${row.id}`, row.label, true);
        if (row.music) this.media(device, row.music, `device:${row.id}`);
        for (const group of row.groups) {
          this.fields(
            this.section(device, `device:${row.id}:${group.key}`, group.label),
            group.fields,
          );
        }
      }

      for (const [index, entry] of view.history.entries()) {
        const key = `history:${String(entry.device || index)}`;
        const box = this.section(this.nodes.summary, key, `${entry.label} · 历史统计`);
        const stamp = document.createElement("p");
        stamp.className = "updated";
        stamp.textContent = `统计截至 ${
          own(entry, "sampled_at") ? formatValue("sampled_at", entry.sampled_at) : "时间未提供"
        }${Number.isFinite(entry.sampled_at) ? "（浏览器本地时间）" : ""}`;
        box.append(stamp);

        for (const day of Array.isArray(entry.days) ? entry.days : []) {
          const part = this.section(box, `${key}:${day.date}`, String(day.date || "日期未提供"));
          this.fields(
            part,
            Object.entries(day).filter(([k]) => !["date", "apps", "hourly_screen_ms"].includes(k)),
          );
          if (Array.isArray(day.apps)) {
            const apps = this.section(part, `${key}:${day.date}:apps`, "应用排行");
            for (const app of day.apps) this.fields(apps, Object.entries(app));
            if (!day.apps.length) {
              const emptyText = document.createElement("p");
              emptyText.textContent = "本日没有已分享的应用记录";
              apps.append(emptyText);
            }
          }
          if (Array.isArray(day.hourly_screen_ms)) {
            const hours = this.section(part, `${key}:${day.date}:hours`, "每小时屏幕使用");
            this.fields(
              hours,
              day.hourly_screen_ms.map((v, i) => [
                `${String(i).padStart(2, "0")}:00`,
                typeof v === "number" && Number.isFinite(v) ? duration(v) : "未观测",
              ]),
            );
          }
        }
      }

      this.text(
        this.nodes.state,
        this.players.length
          ? `正在播放 · ${this.players.length} 台`
          : view.rows.length
            ? `设备近况 · ${view.rows.length} 台`
            : view.history.length
              ? "公开历史统计"
              : "暂无动态",
      );
      const ages = this.entries.map((d) => d.age_seconds).filter(Number.isFinite);
      this.text(
        this.nodes.updated,
        this.entries.length
          ? `实时状态同步于 ${new Date(
              this.fetchedWall - Math.max(0, ...ages) * 1000,
            ).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", second: "2-digit" })}`
          : "",
      );

      this.tick();
      this.clamp();
      this.syncAnimation();
    }

    empty(): void {
      this.entries = [];
      this.history = [];
      this.players = [];
      this.render();
    }

    tick(): void {
      for (const p of this.players || []) {
        const state = playback(p.m, performance.now() - this.anchor);
        this.text(p.line, state.line);
        this.text(p.next, state.next);
        p.bar.hidden = state.position === null || state.duration === null;
        p.time.hidden = state.position === null && state.duration === null;
        if (!p.bar.hidden && state.duration !== null && state.position !== null) {
          p.bar.max = state.duration;
          p.bar.value = state.position;
        }
        this.text(
          p.time,
          (state.position !== null ? duration(state.position) : "") +
            (state.duration !== null
              ? (state.position !== null ? " / " : "时长 ") + duration(state.duration)
              : ""),
        );
      }
    }

    frame(): void {
      this.animation = null;
      if (!this.isConnected) return;
      const now = performance.now();
      if (this.entries?.some((d) => d.until <= now)) {
        this.render();
        return;
      }
      this.tick();
      if (
        (typeof document === "undefined" || document.visibilityState === "visible") &&
        this.hasActiveMedia() &&
        typeof requestAnimationFrame === "function"
      ) {
        this.animation = requestAnimationFrame(() => this.frame());
      } else if (this.entries.length > 0) {
        this.scheduleNearestExpiry(now);
      }
    }

    private validatedEndpoint(): { fetchUrl: string; streamUrl: string } {
      const endpoint = this.getAttribute("endpoint");
      if (!endpoint) throw new Error("endpoint required");
      const url = new URL(endpoint, location.href);
      if (url.origin !== location.origin) throw new Error("same-origin required");
      const streamUrl = `${url.origin}${url.pathname.replace(/\/$/, "")}/stream${url.search}`;
      return { fetchUrl: url.href, streamUrl };
    }

    private applyPayload(d: StatusPayload): void {
      if (!this.isConnected) return;
      this.anchor = performance.now();
      this.fetchedWall = Date.now();
      this.history = Array.isArray(d.history) ? d.history : [];
      this.entries = (Array.isArray(d.devices) ? d.devices : [])
        .filter((x) => Number.isFinite(x.expires_in) && x.expires_in > 0)
        .map((x) => ({ ...x, until: this.anchor + x.expires_in * 1000 }));
      this.render();
    }

    private startTransport(): void {
      let urls: { fetchUrl: string; streamUrl: string };
      try {
        urls = this.validatedEndpoint();
      } catch {
        this.empty();
        return;
      }

      this.sseClient = new SsePollingClient<StatusPayload>({
        streamUrl: urls.streamUrl,
        pollFn: async (signal) => {
          const r = await fetch(urls.fetchUrl, {
            credentials: "omit",
            cache: "no-store",
            signal,
          });
          if (!r.ok) throw new Error("unavailable");
          return (await r.json()) as StatusPayload;
        },
        onSnapshot: (data) => {
          this.applyPayload(data);
        },
        onUnavailable: () => {
          this.empty();
        },
        onError: () => {
          this.empty();
        },
      });
      this.sseClient.start();
    }

    async update(): Promise<void> {
      if (this.busy) return;
      this.busy = true;
      const controller = new AbortController();
      this.abort = controller;
      const timeout = setTimeout(() => controller.abort(), 8000);
      try {
        const { fetchUrl } = this.validatedEndpoint();
        const r = await fetch(fetchUrl, {
          credentials: "omit",
          cache: "no-store",
          signal: controller.signal,
        });
        if (!r.ok) throw new Error("unavailable");
        const d = (await r.json()) as StatusPayload;
        this.applyPayload(d);
      } catch {
        this.empty();
      } finally {
        clearTimeout(timeout);
        this.busy = false;
      }
    }
  }

  customElements.define("state-of-me-status", Presence);
}

if (typeof module === "undefined" || !module.exports) {
  registerWidget();
}
