export type ThemeMode = "system" | "light" | "dark";

export const THEME_STORAGE_KEY = "state-of-me:web-theme";

const MODES: readonly { id: ThemeMode; label: string }[] = [
  { id: "system", label: "跟随系统" },
  { id: "light", label: "浅色" },
  { id: "dark", label: "深色" },
];

export function normalizeThemeMode(value: unknown): ThemeMode {
  return value === "light" || value === "dark" || value === "system" ? value : "system";
}

export function readStoredTheme(): ThemeMode {
  try {
    return normalizeThemeMode(globalThis.localStorage?.getItem(THEME_STORAGE_KEY));
  } catch {
    return "system";
  }
}

export function applyTheme(mode: ThemeMode): void {
  const root = globalThis.document?.documentElement;
  if (!root) return;
  if (mode === "light" || mode === "dark") {
    root.setAttribute?.("data-theme", mode);
  } else {
    root.removeAttribute?.("data-theme");
  }
}

export function saveTheme(mode: ThemeMode): void {
  try {
    globalThis.localStorage?.setItem(THEME_STORAGE_KEY, mode);
  } catch {
    // Ignore storage failures in restricted contexts.
  }
}

export function mountThemeToggle(container: HTMLElement | null): ThemeMode {
  const current = readStoredTheme();
  applyTheme(current);
  if (!container || typeof globalThis.document?.createElement !== "function") {
    return current;
  }

  const group = document.createElement("div");
  group.className = "theme-switcher";
  group.setAttribute("role", "group");
  group.setAttribute("aria-label", "界面主题");

  const buttons = new Map<ThemeMode, HTMLButtonElement>();
  const syncButtons = (active: ThemeMode) => {
    for (const [mode, btn] of buttons) {
      const pressed = mode === active;
      btn.setAttribute("aria-pressed", String(pressed));
      btn.classList?.toggle?.("is-active", pressed);
    }
  };

  for (const item of MODES) {
    const btn = document.createElement("button");
    btn.type = "button";
    btn.className = "theme-btn";
    btn.textContent = item.label;
    btn.dataset.themeOption = item.id;
    btn.onclick = () => {
      saveTheme(item.id);
      applyTheme(item.id);
      syncButtons(item.id);
    };
    buttons.set(item.id, btn);
    group.append(btn);
  }

  syncButtons(current);
  container.replaceChildren(group);
  return current;
}
