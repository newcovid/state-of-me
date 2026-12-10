import {
  createDailyChartFromDays,
  createHourlyChart,
  createTopAppsChart,
  formatHoursMinutes,
} from "./charts";
import { context, hasActivePlayingMedia, lyric, position } from "./playback";
import type { DeviceSnapshot, StatusPayload, UsageDeviceHistory } from "./types";

export const LYRIC_STATUS_LABELS: Record<string, string> = {
  plain: "歌词无时间轴，无法定位当前句",
  ambiguous: "存在多个匹配文件",
  unmatched: "未找到精确匹配歌曲",
  permission_required: "需要重新授权音乐目录",
  unsupported: "此标签格式暂不支持",
  synced: "当前时间点暂无缓存歌词",
};

export interface DeviceCardView {
  state: DeviceSnapshot;
  anchor: number;
  expiry: number;
  card: HTMLElement;
  head: HTMLElement;
  name: HTMLElement;
  app: HTMLElement;
  context: HTMLElement;
  stateLabel: HTMLElement;
  title: HTMLElement;
  artist: HTMLElement;
  stage: HTMLElement;
  previous: HTMLElement;
  lyric: HTMLElement;
  next: HTMLElement;
  bar: HTMLProgressElement;
  clock: HTMLElement;
  more: HTMLDetailsElement;
  detailList: HTMLElement;
  age: HTMLElement;
}

function node<K extends keyof HTMLElementTagNameMap>(
  tag: K,
  textContent = "",
): HTMLElementTagNameMap[K] {
  const el = document.createElement(tag);
  if (textContent) el.textContent = textContent;
  return el;
}

export function setText(el: Element, value: string): void {
  if (el.textContent !== value) {
    el.textContent = value;
  }
}

export function formatClockMs(ms: number): string {
  const totalSec = Math.floor(Math.max(0, ms) / 1000);
  const mins = Math.floor(totalSec / 60);
  const secs = totalSec % 60;
  return `${mins}:${String(secs).padStart(2, "0")}`;
}

export function createDeviceCardView(): DeviceCardView {
  const card = node("article");
  const head = node("div");
  head.className = "device-head";
  const name = node("h2");
  const app = node("p");
  app.className = "app";
  head.append(name, app);

  const contextEl = node("p");
  contextEl.className = "device-context-summary";
  const stateLabel = node("p");
  stateLabel.className = "song-state";
  const title = node("h3");
  const artist = node("p");
  artist.className = "artist";

  const stage = node("div");
  stage.className = "lyric-stage";
  const previous = node("p");
  const lyricEl = node("blockquote");
  const next = node("p");
  previous.className = next.className = "lyric-neighbor";
  stage.append(previous, lyricEl, next);

  const bar = node("progress");
  bar.setAttribute("aria-label", "播放进度");
  const clock = node("p");
  clock.className = "clock";

  const more = node("details");
  more.className = "context-details";
  more.append(node("summary", "更多已授权状态"));
  const detailList = node("dl");
  more.append(detailList);

  const age = node("small");
  card.append(head, contextEl, stateLabel, title, artist, stage, bar, clock, more, age);

  return {
    state: { device: "", age_seconds: 0, expires_in: 0 },
    anchor: 0,
    expiry: 0,
    card,
    head,
    name,
    app,
    context: contextEl,
    stateLabel,
    title,
    artist,
    stage,
    previous,
    lyric: lyricEl,
    next,
    bar,
    clock,
    more,
    detailList,
    age,
  };
}

function buildSummaryBits(state: DeviceSnapshot): string[] {
  const bits: string[] = [];
  if (state.manual_status?.text) bits.push(String(state.manual_status.text));
  if (state.presence?.state === "idle") bits.push("此设备暂时空闲");
  if (state.presence?.state === "locked") bits.push("已锁屏");
  const battery = state.device_state?.battery_percent;
  if (typeof battery === "number" && Number.isFinite(battery)) bits.push(`电量 ${battery}%`);
  if (state.device_state?.charging === true) bits.push("充电中");
  const cpu = state.resources?.cpu_percent;
  if (typeof cpu === "number" && Number.isFinite(cpu)) bits.push(`CPU ${Math.round(cpu)}%`);
  const mem = state.resources?.available_memory_mib;
  if (typeof mem === "number" && Number.isFinite(mem)) bits.push(`可用内存 ${mem} MiB`);
  if (state.network?.connected === true) bits.push("网络已连接");
  const vol = state.audio?.music_volume_percent;
  if (typeof vol === "number" && Number.isFinite(vol)) bits.push(`音量 ${vol}%`);
  const monitors = state.display?.monitor_count;
  if (typeof monitors === "number" && monitors > 0) bits.push(`${monitors} 个显示器`);
  const usage = state.usage_summary;
  if (usage) {
    if (typeof usage.keys === "number" && Number.isFinite(usage.keys)) {
      bits.push(`本次 Pulse 后按键 ${usage.keys} 次`);
    }
    if (
      typeof usage.download_bytes_per_second === "number" &&
      Number.isFinite(usage.download_bytes_per_second)
    ) {
      bits.push(`下载 ${Math.round(usage.download_bytes_per_second / 1024)} KiB/s`);
    }
  }
  return bits;
}

export function updateDeviceCardView(
  v: DeviceCardView,
  state: DeviceSnapshot,
  index: number,
  now: number,
  hideDeviceId = false,
): void {
  v.state = state;
  v.anchor = now;
  v.expiry = now + Math.max(0, state.expires_in) * 1000;
  v.name.textContent = state.device_label || (hideDeviceId ? `设备 ${index + 1}` : state.device);
  v.app.textContent = state.app ? `应用 · ${state.app_details?.label || state.app}` : "";
  v.context.textContent = buildSummaryBits(state).join(" · ");

  const contextRows = context(state as Record<string, unknown>);
  v.more.hidden = contextRows.length === 0;
  v.detailList.replaceChildren(
    ...contextRows.flatMap(([label, value]) => [node("dt", label), node("dd", value)]),
  );

  const m = state.music;
  v.title.textContent = m?.title || "";
  v.stateLabel.textContent = m ? (hasActivePlayingMedia(m) ? "正在播放" : "已暂停") : "应用状态";
  v.stage.hidden = !m;
  v.artist.textContent = m?.artist || "";
  v.bar.hidden = !m;
}

export function paintDeviceCardFrame(v: DeviceCardView, now: number): void {
  const m = v.state.music;
  if (!m) {
    setText(v.clock, "");
    setText(v.lyric, "");
    setText(v.previous, "");
    setText(v.next, "");
    setText(
      v.age,
      `${Math.floor(v.state.age_seconds + Math.max(0, now - v.anchor) / 1000)} 秒前采集`,
    );
    return;
  }

  const pos = position(m, now - v.anchor);
  setText(
    v.clock,
    m.position_known === false
      ? "播放器未提供进度"
      : formatClockMs(pos) + (m.duration_ms ? ` / ${formatClockMs(m.duration_ms)}` : ""),
  );
  v.bar.max = m.duration_ms || 1;
  v.bar.value = pos;

  const line = lyric(m, pos);
  const statusHint = m.lyric_status ? LYRIC_STATUS_LABELS[m.lyric_status] : undefined;
  setText(v.lyric, line ?? statusHint ?? "未提供同步歌词");
  v.stage.classList?.toggle?.("unavailable", !line);

  const w = m.lyric_window;
  let idx = -1;
  if (w && pos >= w.start_ms && pos < w.end_ms) {
    for (let i = w.lines.length - 1; i >= 0; i--) {
      if (w.lines[i].at_ms <= pos) {
        idx = i;
        break;
      }
    }
  }
  setText(v.previous, idx > 0 ? w!.lines[idx - 1].text : "");
  setText(v.next, w && idx >= 0 && idx + 1 < w.lines.length ? w.lines[idx + 1].text : "");
  setText(
    v.age,
    `${Math.floor(v.state.age_seconds + Math.max(0, now - v.anchor) / 1000)} 秒前采集`,
  );
}

export function renderHistoryPreviewCards(history: UsageDeviceHistory[]): HTMLElement[] {
  const cards: HTMLElement[] = [];
  history.forEach((device, idx) => {
    const card = node("article");
    card.className = "preview-history-card";
    const head = node("div");
    head.className = "device-head";
    const title = node("h2", `${device.device_label || `设备 ${idx + 1}`} · 历史使用统计`);
    const meta = node(
      "p",
      `${device.timezone || "未知时区"}${
        typeof device.sampled_at === "number"
          ? ` · 截至 ${new Date(device.sampled_at * 1000).toLocaleString()}`
          : ""
      }`,
    );
    meta.className = "app";
    head.append(title, meta);
    card.append(head);

    const days = Array.isArray(device.days) ? device.days : [];
    if (days.some((d) => typeof d.screen_ms === "number")) {
      let totalScreen = 0;
      let totalUnlocked = 0;
      let totalUnlocks = 0;
      for (const day of days) {
        totalScreen += day.screen_ms ?? 0;
        totalUnlocked += day.unlocked_ms ?? 0;
        totalUnlocks += day.unlocks ?? 0;
      }
      const kpi = node(
        "p",
        `已记录 ${days.length} 天 · 屏幕 ${formatHoursMinutes(totalScreen)} · 解锁使用 ${formatHoursMinutes(totalUnlocked)} · 解锁 ${totalUnlocks} 次`,
      );
      kpi.className = "device-context-summary";
      card.append(kpi, createDailyChartFromDays(days));
    }

    const latestHourly = days.find((d) => Array.isArray(d.hourly_screen_ms))?.hourly_screen_ms;
    if (latestHourly) {
      const sub = node("p", "24 小时屏幕分布");
      sub.className = "song-state";
      card.append(sub, createHourlyChart(latestHourly));
    }

    const appTotals = new Map<string, { package: string; label: string; foreground_ms: number }>();
    for (const day of days) {
      for (const app of day.apps ?? []) {
        const cur = appTotals.get(app.package) ?? {
          package: app.package,
          label: app.label,
          foreground_ms: 0,
        };
        cur.foreground_ms += app.foreground_ms;
        appTotals.set(app.package, cur);
      }
    }
    if (appTotals.size > 0) {
      const sub = node("p", "常用应用排行");
      sub.className = "song-state";
      card.append(sub, createTopAppsChart([...appTotals.values()], 8));
    }

    const note = node(
      "small",
      "记录可能不完整；应用排行经过分享过滤，屏幕交互不等于实际注视时间。",
    );
    card.append(note);
    cards.push(card);
  });
  return cards;
}

export function renderVisitorCardPreview(container: HTMLElement, payload: StatusPayload): void {
  const now = performance.now();
  const children: HTMLElement[] = [];

  const devices = Array.isArray(payload.devices) ? payload.devices : [];
  devices.forEach((device, index) => {
    const view = createDeviceCardView();
    updateDeviceCardView(view, device, index, now, true);
    paintDeviceCardFrame(view, now);
    children.push(view.card);
  });

  const history = Array.isArray(payload.history) ? payload.history : [];
  children.push(...renderHistoryPreviewCards(history));

  if (!children.length) {
    const empty = node("div");
    empty.className = "preview-empty-card";
    empty.append(
      node("h3", "等待一个新的此刻"),
      node("p", "当前没有正在分享的活跃设备或已勾选字段的历史统计。"),
    );
    children.push(empty);
  }

  container.replaceChildren(...children);
}
