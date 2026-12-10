import {
  createDailyChartFromDays,
  createHourlyChart,
  createTopAppsChart,
  formatHoursMinutes,
} from "./charts";
import { CATALOG_GROUPS, GROUP_LABELS, SCOPE_CATALOG } from "./generated/contracts";
import { confirmDialog } from "./modal";
import { context } from "./playback";
import { renderVisitorCardPreview } from "./presentation";
import { mountThemeToggle } from "./theme";
import type {
  AccountInfo,
  AccountMe,
  ScopeCatalogApiEntry,
  StatusPayload,
  UsageAppEntry,
  UsageResponse,
} from "./types";

interface ScopeEditorState {
  box: HTMLElement;
  selected: Set<string>;
  revision: number;
  dirty: boolean;
  inputs: Map<string, HTMLInputElement>;
  count: HTMLElement;
  groupCounts: Map<string, { el: HTMLElement; keys: string[] }>;
  update: () => void;
}

const $ = <T extends HTMLElement = HTMLElement>(id: string): T | null =>
  document.getElementById(id) as T | null;

const base = new URL("./", location.href);
let accountName = "";
let currentAccount: AccountMe | null = null;
let authMode: "login" | "register" = "login";
let registrationAllowed = false;
let toastTimer: ReturnType<typeof setTimeout> | undefined;
let scopeCatalog: ScopeCatalogApiEntry[] = [...SCOPE_CATALOG];
let showingRawJson = false;
let hasPreviewData = false;
const scopeEditors = new Map<string, ScopeEditorState>();

function dismissToast(): void {
  if (toastTimer !== undefined) {
    clearTimeout(toastTimer);
    toastTimer = undefined;
  }
  const toast = $("toast");
  if (toast) toast.hidden = true;
}

const dismissBtn = $("dismiss-toast");
if (dismissBtn) dismissBtn.onclick = dismissToast;

function scrollBehavior(): ScrollBehavior {
  return globalThis.matchMedia?.("(prefers-reduced-motion: reduce)")?.matches ? "auto" : "smooth";
}

function authView(mode: "login" | "register"): void {
  authMode = mode === "register" && registrationAllowed ? "register" : "login";
  const creating = authMode === "register";
  const authTitle = $("auth-title");
  const authDesc = $("auth-description");
  const authSubmit = $("auth-submit");
  const password = $<HTMLInputElement>("password");
  const registerBtn = $<HTMLButtonElement>("register");
  const recoveryDetails = $<HTMLDetailsElement>("recovery-details");
  const newPassword = $<HTMLInputElement>("new-password");
  const recoveryInput = $<HTMLInputElement>("recovery-input");

  if (authTitle) authTitle.textContent = creating ? "注册新账号" : "登录你的账号";
  if (authDesc) {
    authDesc.textContent = creating
      ? "创建账号后保存恢复码，再连接你的手机或电脑。"
      : "已注册的账号可直接登录，继续管理设备和分享范围。";
  }
  if (authSubmit) authSubmit.textContent = creating ? "创建账号" : "登录";
  if (password) password.autocomplete = creating ? "new-password" : "current-password";
  if (registerBtn) {
    registerBtn.textContent = creating ? "已有账号？去登录" : "没有账号？去注册";
    registerBtn.disabled = !registrationAllowed;
  }
  if (recoveryDetails) {
    recoveryDetails.hidden = creating;
    recoveryDetails.open = false;
  }
  if (newPassword) newPassword.value = "";
  if (recoveryInput) recoveryInput.value = "";
}

function reveal(id: string): void {
  const element = $(id);
  if (!element) return;
  if (element.tagName === "DETAILS") {
    (element as HTMLDetailsElement).open = true;
  }
  element.scrollIntoView({ block: "start", behavior: scrollBehavior() });
}

function nextStep(
  title: string,
  description: string,
  label: string,
  run: () => Promise<void> | void,
): void {
  const nextTitle = $("next-title");
  const nextDescription = $("next-description");
  const nextAction = $<HTMLButtonElement>("next-action");
  if (nextTitle) nextTitle.textContent = title;
  if (nextDescription) nextDescription.textContent = description;
  if (nextAction) {
    nextAction.textContent = label;
    nextAction.onclick = () => void action(nextAction, run);
  }
}

function guide(): void {
  if (!currentAccount) return;
  const me = currentAccount;
  const hasDevices = me.devices.length > 0;
  const pageTitle = $("page-title");
  const pageDescription = $("page-description");
  const deviceState = $("device-state");
  const qqState = $("qq-state");
  const publicState = $("public-state");

  if (pageTitle) pageTitle.textContent = "你的状态，由你分享";
  if (pageDescription) {
    pageDescription.textContent = "账号已就绪。设备、群查询和公开范围都在这里管理。";
  }
  if (deviceState) {
    deviceState.textContent = hasDevices
      ? `✓ 已添加 ${me.devices.length} 台设备`
      : "下一步 · 连接手机或电脑";
  }
  if (qqState) {
    qqState.textContent = me.pending.length
      ? "待确认 · 请核对 QQ 与群号"
      : me.groups.length
        ? `✓ 已关联 ${me.groups.length} 个群`
        : "可选 · 尚未授权群";
  }
  if (publicState) {
    publicState.textContent = me.public
      ? `✓ 已公开 ${(me.public_fields || []).length} 项`
      : "可选 · 公开分享已关闭";
  }

  if (me.pending.length) {
    nextStep(
      "还有一步：确认你的 QQ",
      "群里已经提交了绑定命令。请核对下方实际 QQ 和群号，只有正确时才确认。",
      "核对 QQ 身份",
      () => reveal("qq-details"),
    );
    return;
  }
  if (!hasDevices) {
    nextStep(
      "连接你的第一台设备",
      "在手机或电脑客户端打开“账号”，填写服务地址并登录，本机会自动登记。",
      "查看连接步骤",
      () => {
        reveal("device-details");
        const addDevice = $<HTMLDetailsElement>("add-device");
        if (addDevice) addDevice.open = true;
      },
    );
    return;
  }
  if (me.devices.every((d) => d.phase === "paired")) {
    nextStep(
      "设备已登记，开始分享吧",
      "在客户端选择应用或播放器，再开启分享。这里尚未收到设备状态。",
      "我已开始，检查状态",
      async () => {
        await refreshStatus();
        reveal("status-section");
      },
    );
    return;
  }
  nextStep(
    "设备已连接",
    "可以检查当前同步内容。下方的 QQ 群查询和博客公开分享可按需分别开启。",
    "查看当前状态",
    async () => {
      await refreshStatus();
      reveal("status-section");
    },
  );
}

async function api<T = Record<string, unknown>>(path: string, body?: unknown): Promise<T> {
  const response = await fetch(new URL(path, base), {
    method: body === undefined ? "GET" : "POST",
    credentials: "same-origin",
    headers:
      body === undefined
        ? {}
        : {
            "Content-Type": "application/json",
            "X-SOM-CSRF": "1",
            ...(accountName ? { "X-SOM-Account": accountName } : {}),
          },
    signal: AbortSignal.timeout(15000),
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const data = (await response.json()) as { detail?: unknown } & T;
  if (!response.ok) {
    const error = new Error(
      typeof data.detail === "string" ? data.detail : "填写的信息不符合要求，请检查后重试",
    ) as Error & { status?: number };
    error.status = response.status;
    throw error;
  }
  return data;
}

function message(text: string): void {
  if (toastTimer !== undefined) {
    clearTimeout(toastTimer);
  }
  const msgEl = $("message");
  const toastEl = $("toast");
  if (msgEl) msgEl.textContent = text;
  if (toastEl) toastEl.hidden = false;
  toastTimer = setTimeout(dismissToast, 8000);
}

(globalThis as Record<string, unknown>).message = message;

function syncPublicPreviewToggle(): void {
  const cardEl = $("public-preview-card");
  const jsonEl = $("public-preview");
  const toggleBtn = $<HTMLButtonElement>("toggle-public-json");
  if (toggleBtn) {
    toggleBtn.hidden = !hasPreviewData;
    toggleBtn.textContent = showingRawJson ? "返回卡片预览" : "查看原始 JSON";
  }
  if (cardEl && jsonEl) {
    cardEl.hidden = !hasPreviewData || showingRawJson;
    jsonEl.hidden = !hasPreviewData || !showingRawJson;
  }
}

function resetIdentity(): void {
  scopeEditors.clear();
  $("public-scopes")?.replaceChildren();
  const preview = $("public-preview");
  if (preview) preview.textContent = "";
  $("public-preview-card")?.replaceChildren();
  hasPreviewData = false;
  showingRawJson = false;
  syncPublicPreviewToggle();

  accountName = "";
  currentAccount = null;
  const recoveryVal = $<HTMLTextAreaElement>("recovery-value");
  if (recoveryVal) recoveryVal.value = "";
  const recoveryPanel = $("recovery-panel");
  if (recoveryPanel) recoveryPanel.hidden = true;
  const groupConsent = $<HTMLInputElement>("group-consent");
  if (groupConsent) groupConsent.checked = false;

  for (const id of [
    "bind-command",
    "own-status",
    "pending-bindings",
    "grants",
    "devices",
    "usage-results",
  ]) {
    $(id)?.replaceChildren();
  }
  for (const id of ["device-details", "add-device", "qq-details", "public-details"]) {
    const el = $<HTMLDetailsElement>(id);
    if (el) el.open = false;
  }
  const copyBind = $("copy-bind");
  if (copyBind) copyBind.hidden = true;
  const pageTitle = $("page-title");
  const pageDescription = $("page-description");
  if (pageTitle) pageTitle.textContent = "你的设备，随时可见";
  if (pageDescription) {
    pageDescription.textContent = "登录后连接设备，再决定把状态分享给谁。";
  }
}

async function action(
  buttonEl: HTMLButtonElement | null,
  work: () => Promise<void> | void,
): Promise<void> {
  if (buttonEl) buttonEl.disabled = true;
  try {
    await work();
  } catch (err) {
    const e = err as Error & { status?: number };
    if (e.status === 409 && e.message.includes("账号已变化")) {
      resetIdentity();
      try {
        await load();
      } catch {
        // Ignore follow-up load failure.
      }
    }
    message(e.message || "操作失败");
  } finally {
    if (buttonEl) buttonEl.disabled = false;
  }
}

function credentials(): { name: string; password: string } {
  const form = $<HTMLFormElement>("login-form");
  if (form && !form.reportValidity()) {
    throw new Error("请检查账号与密码");
  }
  const username = $<HTMLInputElement>("username");
  const password = $<HTMLInputElement>("password");
  return {
    name: username?.value.trim() ?? "",
    password: password?.value ?? "",
  };
}

function showRecovery(value: string): void {
  const recoveryValue = $<HTMLTextAreaElement>("recovery-value");
  const recoveryPanel = $("recovery-panel");
  if (recoveryValue) recoveryValue.value = value;
  if (recoveryPanel) recoveryPanel.hidden = false;
}

function button(text: string, fn: () => Promise<void> | void): HTMLButtonElement {
  const b = document.createElement("button");
  b.type = "button";
  b.className = "secondary";
  b.textContent = text;
  b.onclick = () => void action(b, fn);
  return b;
}

function row(parent: HTMLElement | null, text: string, control?: HTMLElement): void {
  if (!parent) return;
  const p = document.createElement("p");
  p.textContent = text;
  if (control) p.append(" ", control);
  parent.append(p);
}

function resolveGroupMeta(groupIdOrLabel: string): { id: string; label: string; order: number } {
  const byId = CATALOG_GROUPS.find((g) => g.id === groupIdOrLabel);
  if (byId) return byId;
  const byLabel = CATALOG_GROUPS.find((g) => g.label === groupIdOrLabel);
  if (byLabel) return byLabel;
  const label = GROUP_LABELS[groupIdOrLabel] || groupIdOrLabel;
  return { id: groupIdOrLabel, label, order: 999 };
}

function renderScopeEditor(
  parent: HTMLElement | null,
  target: string,
  fields: string[],
  revision: number,
): void {
  if (!parent) return;
  const key = `${accountName}:${target}`;
  let state = scopeEditors.get(key);

  if (!state) {
    const box = document.createElement("div");
    box.className = "scope-editor";
    const count = document.createElement("p");
    count.className = "scope-summary-count";
    const help = document.createElement("p");
    help.className = "muted";
    help.textContent = "账号级设置，影响全部已连接及以后连接的设备。只显示设备实际上传的字段。";
    const actions = document.createElement("div");
    actions.className = "actions";
    box.append(count, help, actions);

    const groupCounts = new Map<string, { el: HTMLElement; keys: string[] }>();
    const inputs = new Map<string, HTMLInputElement>();
    const selected = new Set(fields);

    const update = () => {
      count.textContent = `已选 ${state!.selected.size} 项${state!.dirty ? " · 未保存" : ""}`;
      for (const [k, input] of inputs) {
        input.checked = state!.selected.has(k);
      }
      for (const [, info] of groupCounts) {
        const picked = info.keys.filter((k) => state!.selected.has(k)).length;
        info.el.textContent = `${picked}/${info.keys.length}`;
      }
    };

    state = { box, selected, revision, dirty: false, inputs, count, groupCounts, update };
    scopeEditors.set(key, state);

    actions.append(
      button("选择全部现有字段", async () => {
        if (target === "public") {
          const ok = await confirmDialog({
            title: "公开全部现有字段？",
            message: "公开全部现有字段，包括使用历史、设备名称和采集诊断？任何访客都可以查看。",
            confirmLabel: "确认全选",
            destructive: true,
          });
          if (!ok) return;
        }
        state!.selected = new Set(scopeCatalog.map((x) => x.key));
        state!.dirty = true;
        update();
      }),
      button("清空选择", () => {
        state!.selected.clear();
        state!.dirty = true;
        update();
      }),
    );

    const grouped = new Map<
      string,
      { label: string; order: number; items: ScopeCatalogApiEntry[] }
    >();
    for (const field of scopeCatalog) {
      const meta = resolveGroupMeta(field.group);
      let bucket = grouped.get(meta.id);
      if (!bucket) {
        bucket = { label: meta.label, order: meta.order, items: [] };
        grouped.set(meta.id, bucket);
      }
      bucket.items.push(field);
    }

    const sortedGroups = [...grouped.entries()].sort((a, b) => a[1].order - b[1].order);
    for (const [groupId, group] of sortedGroups) {
      const details = document.createElement("details");
      const summary = document.createElement("summary");
      summary.className = "scope-group-summary";
      const titleSpan = document.createElement("span");
      titleSpan.textContent = group.label;
      const badge = document.createElement("span");
      badge.className = "scope-group-count";
      summary.append(titleSpan, badge);
      details.append(summary);
      box.append(details);

      const groupKeys: string[] = [];
      for (const field of group.items) {
        groupKeys.push(field.key);
        const label = document.createElement("label");
        label.className = "scope-option";
        const input = document.createElement("input");
        input.type = "checkbox";
        input.checked = state.selected.has(field.key);
        input.onchange = () => {
          if (input.checked) state!.selected.add(field.key);
          else state!.selected.delete(field.key);
          state!.dirty = true;
          update();
        };
        inputs.set(field.key, input);

        const text = document.createElement("span");
        text.textContent = field.label;
        const hint = document.createElement("small");
        hint.textContent = field.description;
        label.append(input, text, hint);
        details.append(label);
      }
      groupCounts.set(groupId, { el: badge, keys: groupKeys });
    }

    const footerActions = document.createElement("div");
    footerActions.className = "actions";
    footerActions.append(
      button(target === "public" ? "保存公开范围" : "保存本群范围", async () => {
        const chosen = [...state!.selected];
        if (target === "public" && chosen.length > 0) {
          const ok = await confirmDialog({
            title: "保存公开分享范围？",
            message: `将勾选的 ${chosen.length} 项公开给所有访客？请确认已检查历史和诊断类字段。`,
            confirmLabel: "确认保存",
          });
          if (!ok) return;
        }
        const body: Record<string, unknown> = {
          fields: chosen,
          expected_revision: state!.revision,
        };
        if (target !== "public") body.group_id = target;
        await api(target === "public" ? "v1/accounts/public" : "v1/accounts/groups/scope", body);
        state!.dirty = false;
        await load();
        message("分享范围已保存");
      }),
      button("放弃草稿并读取最新设置", async () => {
        if (state!.dirty) {
          const ok = await confirmDialog({
            title: "放弃未保存草稿？",
            message: "放弃此范围尚未保存的选择并读取最新设置？",
            confirmLabel: "放弃并刷新",
            destructive: true,
          });
          if (!ok) return;
        }
        state!.dirty = false;
        await load();
        message("已读取最新分享范围");
      }),
    );
    box.append(footerActions);
  }

  if (!state.dirty) {
    state.selected = new Set(fields);
    state.revision = revision;
  }
  state.update();
  if (target === "public") {
    parent.replaceChildren(state.box);
  } else {
    parent.append(state.box);
  }
}

async function load(): Promise<void> {
  try {
    const me = await api<AccountMe>("v1/accounts/me");
    if (accountName && accountName !== me.name) resetIdentity();
    accountName = me.name;
    const identity = $("identity");
    const loginPanel = $("login-panel");
    const accountPanel = $("account-panel");
    const publicLink = $("public-link");
    const devicesEl = $("devices");
    const pendingEl = $("pending-bindings");
    const grantsEl = $("grants");
    const unbindEl = $("unbind");

    if (identity) identity.textContent = `已登录 ${me.name}`;
    if (loginPanel) loginPanel.hidden = true;
    if (accountPanel) accountPanel.hidden = false;
    if (publicLink) {
      publicLink.replaceChildren();
      if (me.public) {
        const a = document.createElement("a");
        a.href = String(new URL(`./?user=${encodeURIComponent(me.name)}`, base));
        a.textContent = "查看我的公开页面";
        publicLink.append(a);
      }
    }

    if (devicesEl) {
      devicesEl.replaceChildren();
      if (!me.devices.length) {
        row(devicesEl, "还没有设备。在客户端注册或登录此账号即可添加。");
      }
      for (const d of me.devices) {
        const phaseText =
          d.phase === "waiting"
            ? "等待客户端接收"
            : d.phase === "paired"
              ? "已登记，尚未收到状态"
              : "已接收过状态";
        row(
          devicesEl,
          `${d.label}（${d.platform}） · ${phaseText}`,
          button("移除此设备", async () => {
            const ok = await confirmDialog({
              title: "移除此设备？",
              message: "移除后设备立即停止被读取，需要重新登记才能恢复。继续？",
              confirmLabel: "确认移除",
              destructive: true,
            });
            if (!ok) return;
            await api("v1/accounts/devices/revoke", { id: d.id });
            await load();
            message("设备已移除");
          }),
        );
      }
    }

    if (pendingEl) {
      pendingEl.replaceChildren();
      for (const p of me.pending) {
        row(
          pendingEl,
          `待确认：QQ ${p.qq}，群 ${p.group_id}`,
          button("这是我的 QQ，确认身份", async () => {
            await api("v1/accounts/bind-confirm", { id: p.id });
            const bindCommand = $("bind-command");
            if (bindCommand) bindCommand.textContent = "";
            await load();
            message("QQ 身份已绑定。请在本群分享范围中勾选内容并保存，随后即可询问状态。");
          }),
        );
      }
    }

    if (grantsEl) {
      grantsEl.replaceChildren();
      for (const g of me.groups) {
        const fields = me.group_scopes?.[g] ?? [];
        row(
          grantsEl,
          `群 ${g} · ${fields.length ? `已分享 ${fields.length} 项` : "已验证身份，尚未选择分享内容"}`,
          button("撤回群关联与授权", async () => {
            await api("v1/accounts/groups/revoke", { id: g });
            scopeEditors.delete(`${accountName}:${g}`);
            await load();
            message("群关联与授权已撤回");
          }),
        );
        renderScopeEditor(grantsEl, g, fields, me.scope_revision ?? 0);
      }
      if (me.qq.length) {
        row(grantsEl, `已绑定 QQ：${me.qq.join("、")}`);
      }
    }

    renderScopeEditor($("public-scopes"), "public", me.public_fields ?? [], me.scope_revision ?? 0);
    if (unbindEl) unbindEl.hidden = !me.qq.length;
    currentAccount = me;
    guide();
  } catch (err) {
    const e = err as Error & { status?: number };
    if (e.status !== 401) throw err;
    resetIdentity();
    const accountPanel = $("account-panel");
    const loginPanel = $("login-panel");
    const identity = $("identity");
    if (accountPanel) accountPanel.hidden = true;
    if (loginPanel) loginPanel.hidden = false;
    if (identity) identity.textContent = "尚未登录";
  }
}

async function refreshStatus(): Promise<void> {
  const d = await api<StatusPayload>("v1/accounts/status");
  const ownStatus = $("own-status");
  if (ownStatus) {
    ownStatus.replaceChildren();
    if (!d.devices.length) {
      row(
        ownStatus,
        "暂无新鲜状态。请确认客户端已开始分享且网络可用；暂停或设备离线后，刷新将不再显示旧状态。",
      );
    }
    for (const device of d.devices) {
      row(ownStatus, device.device_label || device.device);
      if (device.app) row(ownStatus, `应用：${device.app_details?.label || device.app}`);
      if (device.music) {
        row(
          ownStatus,
          `正在播放：${device.music.title ?? ""}${device.music.artist ? ` · ${device.music.artist}` : ""}`,
        );
      }
      if (device.manual_status?.text) row(ownStatus, `手动状态：${device.manual_status.text}`);
      for (const [label, value] of context(device as Record<string, unknown>)) {
        row(ownStatus, `${label}：${value}`);
      }
      row(ownStatus, `${device.age_seconds} 秒前同步`);
    }
  }
  await load();
}

async function refreshUsage(): Promise<void> {
  const daysSelect = $<HTMLSelectElement>("usage-days");
  const d = await api<UsageResponse>(`v1/accounts/usage?days=${daysSelect?.value ?? "7"}`);
  const resultsEl = $("usage-results");
  if (!resultsEl) return;
  resultsEl.replaceChildren();

  if (!d.devices.length) {
    row(resultsEl, "尚无使用统计。在 Android 的统计页开启同步，并开始分享后再刷新。");
    return;
  }

  for (const device of d.devices) {
    const card = document.createElement("div");
    card.className = "usage-device-card";

    const header = document.createElement("p");
    header.className = "usage-device-meta";
    header.textContent = `${device.device_label ?? "设备"} · ${device.timezone ?? "未知时区"} · 截至 ${
      typeof device.sampled_at === "number"
        ? new Date(device.sampled_at * 1000).toLocaleString()
        : "未知时间"
    }`;
    card.append(header);

    const days = Array.isArray(device.days) ? device.days : [];
    let screen = 0;
    let unlocked = 0;
    let unlocks = 0;
    const apps = new Map<string, UsageAppEntry>();

    for (const day of days) {
      screen += day.screen_ms ?? 0;
      unlocked += day.unlocked_ms ?? 0;
      unlocks += day.unlocks ?? 0;
      for (const app of day.apps ?? []) {
        const prior = apps.get(app.package) ?? {
          package: app.package,
          label: app.label,
          foreground_ms: 0,
        };
        prior.foreground_ms += app.foreground_ms;
        apps.set(app.package, prior);
      }
    }

    const summary = document.createElement("p");
    summary.className = "usage-kpi-line";
    summary.textContent = `已记录 ${days.length} 天：屏幕 ${formatHoursMinutes(screen)}，解锁使用 ${formatHoursMinutes(unlocked)}，解锁 ${unlocks} 次`;
    card.append(summary);

    const dailyTitle = document.createElement("h3");
    dailyTitle.className = "usage-subhead";
    dailyTitle.textContent = "每日屏幕与解锁时长";
    card.append(dailyTitle, createDailyChartFromDays(days));

    const latestHourly = days.find((day) => Array.isArray(day.hourly_screen_ms))?.hourly_screen_ms;
    if (latestHourly) {
      const hourlyTitle = document.createElement("h3");
      hourlyTitle.className = "usage-subhead";
      hourlyTitle.textContent = "最近日 24 小时分布";
      card.append(hourlyTitle, createHourlyChart(latestHourly));
    }

    const appsTitle = document.createElement("h3");
    appsTitle.className = "usage-subhead";
    appsTitle.textContent = "常用应用排行（Top 10）";
    card.append(appsTitle, createTopAppsChart([...apps.values()], 10));

    const disclaimer = document.createElement("p");
    disclaimer.className = "muted";
    disclaimer.textContent = "记录可能不完整；应用排行经过分享过滤，屏幕交互不等于实际注视时间。";
    card.append(disclaimer);

    resultsEl.append(card);
  }
}

const loginForm = $<HTMLFormElement>("login-form");
if (loginForm) {
  loginForm.onsubmit = (e) => {
    e.preventDefault();
    const creating = authMode === "register";
    const submitter = (e as SubmitEvent).submitter as HTMLButtonElement | null;
    void action(submitter, async () => {
      if (creating && !registrationAllowed) {
        throw new Error("此服务暂未开放注册，请联系服务维护者");
      }
      const c = credentials();
      const registerBtn = $<HTMLButtonElement>("register");
      if (registerBtn) registerBtn.disabled = true;
      try {
        resetIdentity();
        const d = await api<{ recovery?: string }>(
          `v1/accounts/${creating ? "register" : "login"}`,
          c,
        );
        const passwordEl = $<HTMLInputElement>("password");
        if (passwordEl) passwordEl.value = "";
        if (creating && d.recovery) showRecovery(d.recovery);
        await load();
        message(creating ? "注册成功。请先保存恢复码。" : "登录成功");
      } finally {
        if (registerBtn) registerBtn.disabled = !registrationAllowed;
      }
    });
  };
}

const registerBtn = $<HTMLButtonElement>("register");
if (registerBtn) {
  registerBtn.onclick = () => {
    const passwordEl = $<HTMLInputElement>("password");
    if (passwordEl) passwordEl.value = "";
    authView(authMode === "login" ? "register" : "login");
  };
}

const recoverBtn = $<HTMLButtonElement>("recover");
if (recoverBtn) {
  recoverBtn.onclick = () =>
    void action(recoverBtn, async () => {
      const d = await api<{ recovery: string; detail: string }>("v1/accounts/recover", {
        name: $<HTMLInputElement>("username")?.value.trim() ?? "",
        password: $<HTMLInputElement>("new-password")?.value ?? "",
        recovery: $<HTMLInputElement>("recovery-input")?.value.trim() ?? "",
      });
      for (const id of ["password", "new-password", "recovery-input"]) {
        const el = $<HTMLInputElement>(id);
        if (el) el.value = "";
      }
      showRecovery(d.recovery);
      message(d.detail);
    });
}

const downloadRecoveryBtn = $<HTMLButtonElement>("download-recovery");
if (downloadRecoveryBtn) {
  downloadRecoveryBtn.onclick = () => {
    const recoveryValue = $<HTMLTextAreaElement>("recovery-value")?.value ?? "";
    const usernameValue = $<HTMLInputElement>("username")?.value ?? "";
    const blob = new Blob(
      [
        `State of Me\n账号：${accountName || usernameValue}\n服务：${base.href}\n恢复码：${recoveryValue}\n请私密保存。`,
      ],
      { type: "text/plain;charset=utf-8" },
    );
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a");
    a.href = url;
    a.download = "state-of-me-recovery.txt";
    a.click();
    setTimeout(() => URL.revokeObjectURL(url), 1000);
  };
}

const dismissRecoveryBtn = $<HTMLButtonElement>("dismiss-recovery");
if (dismissRecoveryBtn) {
  dismissRecoveryBtn.onclick = () => {
    const recoveryValue = $<HTMLTextAreaElement>("recovery-value");
    const recoveryPanel = $("recovery-panel");
    if (recoveryValue) recoveryValue.value = "";
    if (recoveryPanel) recoveryPanel.hidden = true;
  };
}

const bindingForm = $<HTMLFormElement>("binding-form");
if (bindingForm) {
  bindingForm.onsubmit = (e) => {
    e.preventDefault();
    const submitter = (e as SubmitEvent).submitter as HTMLButtonElement | null;
    void action(submitter, async () => {
      const d = await api<{ code: string }>("v1/accounts/bind-code", {
        group_id: $<HTMLInputElement>("group")?.value.trim() ?? "",
        consent: $<HTMLInputElement>("group-consent")?.checked ?? false,
      });
      const bindCommand = $("bind-command");
      const copyBind = $("copy-bind");
      if (bindCommand) bindCommand.textContent = `/状态绑定 ${d.code}`;
      if (copyBind) copyBind.hidden = false;
      message("绑定码 10 分钟内有效。在填写的群直接发送命令后，回此页刷新核对 QQ。");
      await load();
    });
  };
}

const refreshBtn = $<HTMLButtonElement>("refresh");
if (refreshBtn) {
  refreshBtn.onclick = () =>
    void action(refreshBtn, async () => {
      await load();
      message("已刷新。若 QQ 不正确，请重新生成绑定码，不要确认。");
    });
}

const unbindBtn = $<HTMLButtonElement>("unbind");
if (unbindBtn) {
  unbindBtn.onclick = () =>
    void action(unbindBtn, async () => {
      const ok = await confirmDialog({
        title: "解除 QQ 绑定？",
        message: "解除 QQ 及全部群授权？",
        confirmLabel: "确认解除",
        destructive: true,
      });
      if (!ok) return;
      await api("v1/accounts/qq/unbind", {});
      await load();
    });
}

const refreshStatusBtn = $<HTMLButtonElement>("refresh-status");
if (refreshStatusBtn) {
  refreshStatusBtn.onclick = () => void action(refreshStatusBtn, refreshStatus);
}

const groupInput = $<HTMLInputElement>("group");
if (groupInput) {
  groupInput.oninput = () => {
    const consent = $<HTMLInputElement>("group-consent");
    const bindCommand = $("bind-command");
    const copyBind = $("copy-bind");
    if (consent) consent.checked = false;
    if (bindCommand) bindCommand.textContent = "";
    if (copyBind) copyBind.hidden = true;
  };
}

const copyBindBtn = $<HTMLButtonElement>("copy-bind");
if (copyBindBtn) {
  copyBindBtn.onclick = () =>
    void action(copyBindBtn, async () => {
      await navigator.clipboard.writeText($("bind-command")?.textContent ?? "");
      message("绑定命令已复制，请发送到填写的群。");
    });
}

const logoutBtn = $<HTMLButtonElement>("logout");
if (logoutBtn) {
  logoutBtn.onclick = () =>
    void action(logoutBtn, async () => {
      await api("v1/accounts/logout", {});
      resetIdentity();
      const ownStatus = $("own-status");
      if (ownStatus) ownStatus.textContent = "";
      await load();
      message("网页已退出登录，设备分享未改变。");
    });
}

const refreshUsageBtn = $<HTMLButtonElement>("refresh-usage");
if (refreshUsageBtn) {
  refreshUsageBtn.onclick = () => void action(refreshUsageBtn, refreshUsage);
}

const previewPublicBtn = $<HTMLButtonElement>("preview-public");
if (previewPublicBtn) {
  previewPublicBtn.onclick = () =>
    void action(previewPublicBtn, async () => {
      const response = await fetch(
        new URL(`v1/public/users/${encodeURIComponent(accountName)}`, base),
        {
          credentials: "omit",
          cache: "no-store",
          signal: AbortSignal.timeout(15000),
        },
      );
      const previewPre = $("public-preview");
      const previewCard = $("public-preview-card");

      if (response.status === 404) {
        hasPreviewData = false;
        showingRawJson = false;
        syncPublicPreviewToggle();
        if (previewPre) {
          previewPre.hidden = false;
          previewPre.textContent = "公开分享已关闭，访客无法读取。";
        }
        return;
      }
      if (!response.ok) throw new Error("公开预览暂时不可用");

      const payload = (await response.json()) as StatusPayload;
      hasPreviewData = true;
      if (previewPre) previewPre.textContent = JSON.stringify(payload, null, 2);
      if (previewCard) renderVisitorCardPreview(previewCard, payload);
      syncPublicPreviewToggle();
    });
}

const toggleJsonBtn = $<HTMLButtonElement>("toggle-public-json");
if (toggleJsonBtn) {
  toggleJsonBtn.onclick = () => {
    showingRawJson = !showingRawJson;
    syncPublicPreviewToggle();
  };
}

const serviceAddrEl = $("service-address");
if (serviceAddrEl) serviceAddrEl.textContent = base.href.replace(/\/$/, "");

mountThemeToggle($("theme-toggle"));

(async () => {
  try {
    const info = await api<AccountInfo>("v1/accounts/info");
    registrationAllowed = Boolean(info.registration);
    if (Array.isArray(info.scopes) && info.scopes.length > 0) {
      scopeCatalog = info.scopes;
    }
    authView(authMode);

    const regNotice = $("registration-notice");
    if (regNotice) {
      regNotice.textContent = registrationAllowed
        ? ""
        : "此服务暂未开放注册。已有账号可登录；需要新账号请联系服务维护者。";
      regNotice.hidden = registrationAllowed;
    }

    const suggestions = $("group-suggestions");
    if (suggestions) {
      for (const g of info.groups) {
        const option = document.createElement("option");
        option.value = option.textContent = g;
        suggestions.append(option);
      }
    }
    const bindingHelp = $("binding-help");
    if (bindingHelp && !info.groups.length) {
      bindingHelp.textContent = "此服务暂未配置接入群，请联系维护者添加你的群。";
    }
    await load();
  } catch (err) {
    message(err instanceof Error ? err.message : "初始化失败");
  }
})();
