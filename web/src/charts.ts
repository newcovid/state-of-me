import type { UsageAppEntry, UsageDayEntry } from "./types";

const SVG_NS = "http://www.w3.org/2000/svg";

export interface BarItem {
  label: string;
  valueMs: number;
  secondaryMs?: number;
  tooltip: string;
}

function svgEl<K extends keyof SVGElementTagNameMap>(
  tag: K,
  attrs: Record<string, string | number>,
): SVGElementTagNameMap[K] {
  const el = document.createElementNS(SVG_NS, tag);
  for (const [key, value] of Object.entries(attrs)) {
    el.setAttribute(key, String(value));
  }
  return el;
}

export function formatHoursMinutes(ms: number): string {
  const totalMinutes = Math.floor(Math.max(0, ms) / 60000);
  const hours = Math.floor(totalMinutes / 60);
  const minutes = totalMinutes % 60;
  return `${hours} 小时 ${minutes} 分`;
}

export function createDurationBarChart(items: BarItem[], ariaLabel: string): HTMLElement {
  const wrap = document.createElement("div");
  wrap.className = "som-chart-wrap";

  if (!items.length) {
    const empty = document.createElement("p");
    empty.className = "muted";
    empty.textContent = "暂无可视化时长记录";
    wrap.append(empty);
    return wrap;
  }

  const maxVal = Math.max(1, ...items.map((item) => Math.max(item.valueMs, item.secondaryMs ?? 0)));
  const width = Math.max(360, items.length * 24 + 28);
  const height = 148;
  const chartTop = 14;
  const chartHeight = 98;
  const baseline = chartTop + chartHeight;
  const slotWidth = (width - 24) / items.length;
  const barWidth = Math.max(6, Math.min(20, slotWidth * 0.62));

  const svg = svgEl("svg", {
    class: "som-bar-chart",
    viewBox: `0 0 ${width} ${height}`,
    role: "img",
    "aria-label": ariaLabel,
  });

  // Baseline grid line
  svg.append(
    svgEl("line", {
      class: "som-chart-grid",
      x1: 12,
      y1: baseline,
      x2: width - 12,
      y2: baseline,
    }),
  );

  items.forEach((item, index) => {
    const centerX = 12 + index * slotWidth + slotWidth / 2;
    const x = centerX - barWidth / 2;
    const rawH = (Math.max(0, item.valueMs) / maxVal) * chartHeight;
    const barH = item.valueMs > 0 ? Math.max(3, rawH) : 1;
    const y = baseline - barH;

    const group = svgEl("g", { class: "som-chart-col" });
    const title = svgEl("title", {});
    title.textContent = item.tooltip;
    group.append(title);

    group.append(
      svgEl("rect", {
        class: "som-chart-bar",
        x: x.toFixed(1),
        y: y.toFixed(1),
        width: barWidth.toFixed(1),
        height: barH.toFixed(1),
        rx: 3,
      }),
    );

    if (typeof item.secondaryMs === "number" && item.secondaryMs > 0) {
      const secH = Math.max(2, (item.secondaryMs / maxVal) * chartHeight);
      group.append(
        svgEl("rect", {
          class: "som-chart-bar-secondary",
          x: (x + barWidth * 0.2).toFixed(1),
          y: (baseline - secH).toFixed(1),
          width: Math.max(2, barWidth * 0.6).toFixed(1),
          height: secH.toFixed(1),
          rx: 2,
        }),
      );
    }

    const showLabel = items.length <= 10 || index % 3 === 0 || index === items.length - 1;
    if (showLabel) {
      const label = svgEl("text", {
        class: "som-chart-label",
        x: centerX.toFixed(1),
        y: height - 10,
        "text-anchor": "middle",
      });
      label.textContent = item.label;
      group.append(label);
    }

    svg.append(group);
  });

  wrap.append(svg);
  return wrap;
}

export function createDailyChartFromDays(days: UsageDayEntry[]): HTMLElement {
  const ordered = [...days].sort((a, b) => a.date.localeCompare(b.date));
  const items: BarItem[] = ordered.map((day) => {
    const screenMs = typeof day.screen_ms === "number" ? day.screen_ms : 0;
    const unlockedMs = typeof day.unlocked_ms === "number" ? day.unlocked_ms : undefined;
    const unlocks = typeof day.unlocks === "number" ? day.unlocks : 0;
    return {
      label: day.date.slice(5),
      valueMs: screenMs,
      secondaryMs: unlockedMs,
      tooltip: `${day.date} · 屏幕 ${formatHoursMinutes(screenMs)}${
        unlockedMs !== undefined ? ` · 解锁使用 ${formatHoursMinutes(unlockedMs)}` : ""
      } · 解锁 ${unlocks} 次`,
    };
  });
  return createDurationBarChart(items, "每日屏幕使用与解锁时长柱状图");
}

export function createHourlyChart(hourly: Array<number | null>): HTMLElement {
  const items: BarItem[] = hourly.map((val, hour) => {
    const label = String(hour).padStart(2, "0");
    const ms = typeof val === "number" && Number.isFinite(val) ? Math.max(0, val) : 0;
    return {
      label,
      valueMs: ms,
      tooltip: `${label}:00 · ${typeof val === "number" && Number.isFinite(val) ? formatHoursMinutes(ms) : "未观测"}`,
    };
  });
  return createDurationBarChart(items, "24 小时屏幕使用分布图");
}

export function createTopAppsChart(apps: UsageAppEntry[], limit = 10): HTMLElement {
  const list = document.createElement("div");
  list.className = "som-top-apps";

  const ranked = [...apps]
    .filter((app) => typeof app.foreground_ms === "number" && app.foreground_ms > 0)
    .sort((a, b) => b.foreground_ms - a.foreground_ms)
    .slice(0, limit);

  if (!ranked.length) {
    const empty = document.createElement("p");
    empty.className = "muted";
    empty.textContent = "本日没有已分享的应用记录";
    list.append(empty);
    return list;
  }

  const maxMs = Math.max(1, ranked[0].foreground_ms);

  for (const app of ranked) {
    const row = document.createElement("div");
    row.className = "som-app-bar-row";

    const meta = document.createElement("div");
    meta.className = "som-app-bar-meta";

    const name = document.createElement("span");
    name.className = "som-app-bar-name";
    name.textContent = app.label || app.package;

    const value = document.createElement("span");
    value.className = "som-app-bar-value";
    value.textContent = formatHoursMinutes(app.foreground_ms);

    meta.append(name, value);

    const pct = Math.max(2, Math.round((app.foreground_ms / maxMs) * 1000) / 10);
    const barSvg = svgEl("svg", {
      class: "som-h-bar",
      viewBox: "0 0 100 8",
      preserveAspectRatio: "none",
      role: "img",
      "aria-label": `${app.label || app.package} ${formatHoursMinutes(app.foreground_ms)}`,
    });
    barSvg.append(
      svgEl("rect", {
        class: "som-h-bar-track",
        x: 0,
        y: 0,
        width: 100,
        height: 8,
        rx: 4,
      }),
    );
    barSvg.append(
      svgEl("rect", {
        class: "som-h-bar-fill",
        x: 0,
        y: 0,
        width: pct,
        height: 8,
        rx: 4,
      }),
    );

    row.append(meta, barSvg);
    list.append(row);
  }

  return list;
}
