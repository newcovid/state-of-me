export interface LyricLine {
  at_ms: number;
  text: string;
}

export interface LyricWindow {
  start_ms: number;
  end_ms: number;
  lines: LyricLine[];
}

export type PlaybackStatus =
  | "unknown"
  | "playing"
  | "paused"
  | "buffering"
  | "connecting"
  | "stopped"
  | "error";

export interface MusicState {
  media_kind?: string;
  position_known?: boolean;
  title?: string;
  artist?: string;
  album?: string;
  player?: string;
  playback_status?: PlaybackStatus;
  playing?: boolean;
  position_ms?: number;
  duration_ms?: number;
  playback_rate?: number;
  track_id?: string;
  lyric_window?: LyricWindow | null;
  lyric?: string | null;
  lyric_status?: string;
  [key: string]: unknown;
}

export interface WhatPulseProfile {
  id?: number | null;
  name?: string | null;
  active?: boolean | null;
  created_at?: string | null;
  updated_at?: string | null;
}

export interface UsageSummary {
  source?: string;
  scope?: string;
  sampled_at?: number;
  keys?: number | null;
  clicks?: number | null;
  scrolls?: number | null;
  download?: number | null;
  upload?: number | null;
  uptime?: number | null;
  keys_per_second?: number | null;
  clicks_per_second?: number | null;
  download_bytes_per_second?: number | null;
  upload_bytes_per_second?: number | null;
  sample_seconds?: number | null;
  metrics?: Record<string, string | number | boolean> | null;
  profiles?: WhatPulseProfile[] | null;
  [key: string]: unknown;
}

export interface DeviceSnapshot {
  device: string;
  device_label?: string;
  age_seconds: number;
  expires_in: number;
  app?: string | null;
  app_details?: {
    label?: string;
    active_for_ms?: number | null;
    foreground?: boolean | null;
    input_idle?: boolean | null;
    z_order?: number | null;
    always_on_top?: boolean | null;
    maximized?: boolean | null;
    fullscreen?: boolean | null;
    [key: string]: unknown;
  } | null;
  music?: MusicState | null;
  device_state?: Record<string, unknown> | null;
  network?: Record<string, unknown> | null;
  audio?: Record<string, unknown> | null;
  resources?: Record<string, unknown> | null;
  collector_health?: Record<string, unknown> | null;
  presence?: {
    state?: string;
    idle_seconds?: number | null;
    [key: string]: unknown;
  } | null;
  manual_status?: {
    text?: string;
    expires_at?: number;
    [key: string]: unknown;
  } | null;
  display?: Record<string, unknown> | null;
  usage_summary?: UsageSummary | null;
  [key: string]: unknown;
}

export interface UsageAppEntry {
  package: string;
  label: string;
  foreground_ms: number;
  sessions?: number;
  launches?: number;
  [key: string]: unknown;
}

export interface UsageDayEntry {
  date: string;
  known_ms?: number;
  screen_ms?: number;
  unlocked_ms?: number;
  unlocks?: number;
  hourly_screen_ms?: Array<number | null>;
  apps?: UsageAppEntry[];
  apps_truncated?: boolean;
  [key: string]: unknown;
}

export interface UsageDeviceHistory {
  device?: string;
  device_label?: string;
  source?: string;
  timezone?: string;
  sampled_at?: number;
  first_event_at?: number;
  received_at?: number;
  days?: UsageDayEntry[];
  [key: string]: unknown;
}

export interface StatusPayload {
  status?: string;
  devices: DeviceSnapshot[];
  history?: UsageDeviceHistory[];
  refresh_seconds?: number;
  server_time?: number;
}

export interface UsageResponse {
  status?: string;
  devices: UsageDeviceHistory[];
  requested_days?: number;
  server_time?: number;
}

export interface AccountDevice {
  id: string;
  label: string;
  platform: string;
  phase: "waiting" | "paired" | "synced" | string;
}

export interface PendingBinding {
  id: string;
  group_id: string;
  qq: string;
}

export interface ScopeCatalogApiEntry {
  key: string;
  label: string;
  group: string;
  description: string;
}

export interface AccountInfo {
  registration: boolean;
  groups: string[];
  scopes?: ScopeCatalogApiEntry[];
  native_accounts?: boolean;
  version?: string;
  sse?: boolean;
}

export interface AccountMe {
  name: string;
  devices: AccountDevice[];
  qq: string[];
  groups: string[];
  usage_groups?: string[];
  pending: PendingBinding[];
  public: boolean;
  public_fields?: string[];
  group_scopes?: Record<string, string[]>;
  scope_revision?: number;
}
