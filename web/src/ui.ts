import { hasActivePlayingMedia } from "./playback";
import {
  type DeviceCardView,
  createDeviceCardView,
  paintDeviceCardFrame,
  setText,
  updateDeviceCardView,
} from "./presentation";
import { SsePollingClient } from "./sse";
import { mountThemeToggle } from "./theme";
import type { StatusPayload } from "./types";

let views: DeviceCardView[] = [];
let rafId: number | null = null;
let expiryTimer: ReturnType<typeof setTimeout> | null = null;
let client: SsePollingClient<StatusPayload> | null = null;

const noticeEl = document.querySelector("#notice");
const cardsEl = document.querySelector("#cards");
const emptyEl = document.querySelector("#empty") as HTMLElement | null;
const emptyCopyEl = document.querySelector("#empty-copy");
const titleEl = document.querySelector("h1");
const themeMountEl = document.querySelector("#theme-toggle") as HTMLElement | null;

function cancelAnimation(): void {
  if (rafId !== null) {
    cancelAnimationFrame(rafId);
    rafId = null;
  }
}

function clearExpiryTimer(): void {
  if (expiryTimer !== null) {
    clearTimeout(expiryTimer);
    expiryTimer = null;
  }
}

function hasActiveMedia(): boolean {
  return views.some((v) => hasActivePlayingMedia(v.state.music));
}

function clearCards(): void {
  views = [];
  cancelAnimation();
  clearExpiryTimer();
  cardsEl?.replaceChildren();
  if (emptyEl) emptyEl.hidden = false;
}

function pruneExpired(now: number): boolean {
  let changed = false;
  const kept: DeviceCardView[] = [];
  for (const v of views) {
    if (now >= v.expiry) {
      v.card.remove();
      changed = true;
    } else {
      kept.push(v);
    }
  }
  if (changed) {
    views = kept;
    if (emptyEl) emptyEl.hidden = views.length > 0;
  }
  return changed;
}

function scheduleNearestExpiry(now: number): void {
  clearExpiryTimer();
  if (!views.length) return;
  let nearest = Number.POSITIVE_INFINITY;
  for (const v of views) {
    if (v.expiry < nearest) {
      nearest = v.expiry;
    }
  }
  if (Number.isFinite(nearest)) {
    const delay = Math.max(50, Math.min(120000, Math.ceil(nearest - now) + 20));
    expiryTimer = setTimeout(() => {
      expiryTimer = null;
      const t = performance.now();
      pruneExpired(t);
      syncScheduling();
    }, delay);
  }
}

function frame(): void {
  rafId = null;
  if (document.visibilityState !== "visible" || !hasActiveMedia()) {
    scheduleNearestExpiry(performance.now());
    return;
  }
  const now = performance.now();
  pruneExpired(now);
  for (const v of views) {
    paintDeviceCardFrame(v, now);
  }
  if (document.visibilityState === "visible" && hasActiveMedia()) {
    rafId = requestAnimationFrame(frame);
  } else {
    scheduleNearestExpiry(now);
  }
}

function syncScheduling(): void {
  cancelAnimation();
  clearExpiryTimer();
  if (!views.length) return;
  const now = performance.now();
  if (document.visibilityState === "visible" && hasActiveMedia()) {
    rafId = requestAnimationFrame(frame);
  } else {
    scheduleNearestExpiry(now);
  }
}

function render(data: StatusPayload): void {
  const now = performance.now();
  const previous = new Map(views.map((v) => [v.state.device, v]));
  const nextViews: DeviceCardView[] = [];

  const devices = Array.isArray(data.devices) ? data.devices : [];
  devices.forEach((state, index) => {
    const view = previous.get(state.device) ?? createDeviceCardView();
    updateDeviceCardView(view, state, index, now, false);
    paintDeviceCardFrame(view, now);
    nextViews.push(view);
  });

  views = nextViews;
  // Reuse existing nodes so updates do not interrupt lyric rendering.
  cardsEl?.replaceChildren(...views.map((v) => v.card));
  if (emptyEl) emptyEl.hidden = views.length > 0;
  syncScheduling();
}

function startStream(): void {
  mountThemeToggle(themeMountEl);
  const publicName = new URLSearchParams(location.search).get("user");
  const isPublic = Boolean(publicName);

  if (isPublic && titleEl && publicName) {
    titleEl.textContent = `${publicName} 的公开状态`;
  }

  const streamUrl = isPublic
    ? `v1/public/users/${encodeURIComponent(publicName!)}/stream`
    : "v1/accounts/stream";
  const pollUrl = isPublic
    ? `v1/public/users/${encodeURIComponent(publicName!)}`
    : "v1/accounts/status";

  clearCards();
  if (noticeEl) setText(noticeEl, "正在连接…");
  if (emptyCopyEl) {
    setText(emptyCopyEl, "等待设备分享状态；确认采集端已开启且当前内容在允许列表内。");
  }

  client?.stop();
  client = new SsePollingClient<StatusPayload>({
    streamUrl,
    pollFn: async (signal) => {
      const response = await fetch(pollUrl, {
        credentials: isPublic ? "omit" : "same-origin",
        cache: "no-store",
        signal,
      });
      if (!response.ok) {
        throw new Error(
          response.status === 401
            ? "请先登录账号"
            : response.status === 404
              ? "尚未开启公开分享"
              : "服务暂不可用",
        );
      }
      return (await response.json()) as StatusPayload;
    },
    onSnapshot: (data, transport) => {
      render(data);
      const count = Array.isArray(data.devices) ? data.devices.length : 0;
      const modeLabel = transport === "sse" ? "实时推送" : "已同步";
      if (noticeEl) {
        setText(
          noticeEl,
          count
            ? `${modeLabel} · 歌词与进度在本页连续更新`
            : "暂无可分享状态（离线、过期或已隐藏）",
        );
      }
    },
    onUnavailable: () => {
      clearCards();
      if (noticeEl) setText(noticeEl, "暂无可分享状态（尚未开启公开分享或已关闭）");
      if (emptyCopyEl) {
        setText(emptyCopyEl, "对方暂未开启公开分享，或当前没有可展示的状态。");
      }
    },
    onError: (err) => {
      clearCards();
      if (noticeEl) {
        setText(noticeEl, err.name === "AbortError" ? "连接超时，正在等待重试" : err.message);
      }
      if (emptyCopyEl) {
        setText(emptyCopyEl, "请检查网络，并确认已登录账号；连接恢复后自动更新。");
      }
    },
  });

  client.start();
}

document.addEventListener("visibilitychange", () => {
  if (document.visibilityState === "visible") {
    client?.refreshNow();
    syncScheduling();
  } else {
    cancelAnimation();
  }
});

globalThis.addEventListener?.("pagehide", () => {
  cancelAnimation();
  clearExpiryTimer();
  client?.stop();
});

startStream();
