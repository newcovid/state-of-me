import { CATALOG_FIELDS, FIELD_BY_KEY } from "./generated/contracts";
import type { MusicState, WhatPulseProfile } from "./types";

const LEGACY_CONTEXT_GROUPS: ReadonlyArray<
  readonly [string, ReadonlyArray<readonly [string, string]>]
> = [
  [
    "device_state",
    [
      ["battery_present", "有电池"],
      ["battery_percent", "电量 %"],
      ["charging", "充电中"],
      ["ac_connected", "外接电源"],
      ["locked", "锁屏"],
      ["screen_on", "屏幕亮起"],
      ["power_save", "节能模式"],
    ],
  ],
  [
    "network",
    [
      ["connected", "网络连接"],
      ["validated", "系统联网验证"],
      ["metered", "计费网络"],
      ["transports", "连接类型"],
    ],
  ],
  [
    "audio",
    [
      ["music_volume_percent", "音量 %"],
      ["media_muted", "媒体静音"],
      ["default_output_form", "默认输出设备形式"],
      ["active_output_sessions", "活跃输出会话"],
    ],
  ],
  [
    "resources",
    [
      ["cpu_percent", "CPU %"],
      ["available_memory_mib", "可用内存 MiB"],
      ["total_memory_mib", "总内存 MiB"],
      ["available_storage_mib", "可用系统卷 MiB"],
      ["total_storage_mib", "系统卷容量 MiB"],
    ],
  ],
  [
    "display",
    [
      ["monitor_count", "显示器数量"],
      ["remote_session", "远程会话"],
      ["fullscreen", "前台全屏"],
    ],
  ],
  [
    "usage_summary",
    [
      ["keys", "本次 Pulse 后按键"],
      ["clicks", "本次 Pulse 后点击"],
      ["scrolls", "本次 Pulse 后滚动"],
      ["download", "本次 Pulse 后下载 bytes"],
      ["upload", "本次 Pulse 后上传 bytes"],
      ["uptime", "本次 Pulse 后运行秒数"],
      ["keys_per_second", "平均按键/秒"],
      ["clicks_per_second", "平均点击/秒"],
      ["download_bytes_per_second", "平均下载 bytes/s"],
      ["upload_bytes_per_second", "平均上传 bytes/s"],
      ["sample_seconds", "速率采样窗口/秒"],
    ],
  ],
];

const LEGACY_KEYS = new Set<string>();
for (const [group, entries] of LEGACY_CONTEXT_GROUPS) {
  for (const [key] of entries) {
    LEGACY_KEYS.add(`${group}.${key}`);
  }
}

const CONTEXT_GROUPS = new Set([
  "device_state",
  "network",
  "audio",
  "resources",
  "collector_health",
  "app_details",
  "presence",
  "manual_status",
  "display",
  "usage_summary",
]);

export function hasActivePlayingMedia(music: MusicState | null | undefined): boolean {
  if (!music || music.playing !== true) return false;
  const status = music.playback_status ?? "unknown";
  return status === "playing" || status === "unknown";
}

export function position(m: MusicState, elapsed: number): number {
  const base = m.position_ms ?? 0;
  const limit = m.duration_ms || 604800000;
  const delta =
    m.playing && m.position_known !== false ? Math.max(0, elapsed) * (m.playback_rate ?? 1) : 0;
  return Math.min(limit, Math.max(0, base + delta));
}

export function lyric(m: MusicState, pos: number): string | null {
  const w = m.lyric_window;
  if (!w) return m.lyric ?? null;
  if (pos < w.start_ms || pos >= w.end_ms) return null;
  let result: string | null = null;
  for (const line of w.lines) {
    if (line.at_ms > pos) break;
    result = line.text;
  }
  return result;
}

export function formatDurationMs(ms: number): string {
  if (!Number.isFinite(ms)) return "";
  const seconds = Math.floor(Math.max(0, ms) / 1000);
  if (seconds >= 3600) {
    return `${Math.floor(seconds / 3600)}时 ${Math.floor(seconds / 60) % 60}分`;
  }
  return `${Math.floor(seconds / 60)}分 ${seconds % 60}秒`;
}

function formatProfiles(profiles: WhatPulseProfile[]): string {
  if (!profiles.length) return "暂无 Profile";
  return profiles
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
    .join("；");
}

function formatMetrics(metrics: Record<string, unknown>): string {
  const pairs = Object.entries(metrics)
    .filter(([, v]) => v !== null && v !== undefined)
    .map(([k, v]) => `${k}=${typeof v === "boolean" ? (v ? "是" : "否") : String(v)}`);
  return pairs.join(" · ");
}

export function formatCatalogValue(fullKey: string, value: unknown): string {
  if (value === null || value === undefined) return "";
  if (typeof value === "boolean") return value ? "是" : "否";
  if (Array.isArray(value)) {
    if (fullKey === "usage_summary.profiles") {
      return formatProfiles(value as WhatPulseProfile[]);
    }
    return value.join("、");
  }
  if (typeof value === "number") {
    if (!Number.isFinite(value)) return "";
    const meta = FIELD_BY_KEY[fullKey];
    if (
      meta?.format === "unix_ts" ||
      fullKey.endsWith("sampled_at") ||
      fullKey.endsWith("expires_at")
    ) {
      return new Date(value * 1000).toLocaleString();
    }
    if (meta?.format === "duration_ms" || fullKey.endsWith("_ms")) {
      return formatDurationMs(value);
    }
    if (meta?.unit) {
      return `${value} ${meta.unit}`.trim();
    }
    return String(value);
  }
  if (typeof value === "object") {
    if (fullKey === "usage_summary.metrics") {
      return formatMetrics(value as Record<string, unknown>);
    }
    return JSON.stringify(value);
  }
  return String(value);
}

function formatLegacyValue(value: unknown, unit = ""): string {
  if (typeof value === "boolean") return value ? "是" : "否";
  if (Array.isArray(value)) return value.join("、");
  return String(value) + unit;
}

export function context(state: Record<string, unknown>): Array<[string, string]> {
  const rows: Array<[string, string]> = [];

  for (const [group, entries] of LEGACY_CONTEXT_GROUPS) {
    const groupObj = state[group];
    if (!groupObj || typeof groupObj !== "object" || Array.isArray(groupObj)) continue;
    const record = groupObj as Record<string, unknown>;
    for (const [key, label] of entries) {
      const value = record[key];
      if (value !== null && value !== undefined) {
        rows.push([label, formatLegacyValue(value)]);
      }
    }
  }

  for (const field of CATALOG_FIELDS) {
    if (!field.scope_eligible || LEGACY_KEYS.has(field.key)) continue;
    const dot = field.key.indexOf(".");
    if (dot === -1) continue;
    const group = field.key.slice(0, dot);
    const leaf = field.key.slice(dot + 1);
    if (!CONTEXT_GROUPS.has(group)) continue;
    const groupObj = state[group];
    if (!groupObj || typeof groupObj !== "object" || Array.isArray(groupObj)) continue;
    const value = (groupObj as Record<string, unknown>)[leaf];
    if (value !== null && value !== undefined) {
      const formatted = formatCatalogValue(field.key, value);
      if (formatted !== "") {
        rows.push([field.label, formatted]);
      }
    }
  }

  return rows;
}
