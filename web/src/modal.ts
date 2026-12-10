export interface ConfirmDialogOptions {
  title: string;
  message: string;
  confirmLabel?: string;
  cancelLabel?: string;
  destructive?: boolean;
}

type DialogElementLike = HTMLDialogElement & {
  showModal?: () => void;
  close?: () => void;
};

let activePromise: Promise<boolean> | null = null;

export function confirmDialog(options: ConfirmDialogOptions): Promise<boolean> {
  if (activePromise) {
    return activePromise;
  }

  const dialog = document.getElementById("confirm-dialog") as DialogElementLike | null;
  const titleEl = document.getElementById("confirm-title");
  const bodyEl = document.getElementById("confirm-body");
  const acceptBtn = document.getElementById("confirm-accept") as HTMLButtonElement | null;
  const cancelBtn = document.getElementById("confirm-cancel") as HTMLButtonElement | null;

  if (!dialog || !titleEl || !bodyEl || !acceptBtn || !cancelBtn) {
    return Promise.resolve(true);
  }

  const opener = document.activeElement as HTMLElement | null;
  titleEl.textContent = options.title;
  bodyEl.textContent = options.message;
  acceptBtn.textContent = options.confirmLabel ?? "确认";
  cancelBtn.textContent = options.cancelLabel ?? "取消";
  acceptBtn.classList?.toggle?.("danger", Boolean(options.destructive));

  activePromise = new Promise<boolean>((resolve) => {
    let settled = false;

    const cleanup = (result: boolean) => {
      if (settled) return;
      settled = true;
      activePromise = null;
      acceptBtn.onclick = null;
      cancelBtn.onclick = null;
      dialog.oncancel = null;
      dialog.onclick = null;
      dialog.onkeydown = null;
      dialog.hidden = true;
      dialog.open = false;
      try {
        dialog.close?.();
      } catch {
        // Ignore close errors in mock/fallback modes.
      }
      if (opener && typeof opener.focus === "function") {
        opener.focus();
      }
      resolve(result);
    };

    acceptBtn.onclick = () => cleanup(true);
    cancelBtn.onclick = () => cleanup(false);

    dialog.oncancel = (event) => {
      event?.preventDefault?.();
      cleanup(false);
    };

    dialog.onclick = (event) => {
      if (event.target === dialog) {
        cleanup(false);
      }
    };

    dialog.onkeydown = (event) => {
      if (event.key === "Escape") {
        event.preventDefault();
        cleanup(false);
      }
    };

    dialog.hidden = false;
    if (typeof dialog.showModal === "function") {
      try {
        dialog.showModal();
      } catch {
        dialog.open = true;
      }
    } else {
      dialog.open = true;
    }

    if (typeof cancelBtn.focus === "function") {
      cancelBtn.focus();
    }
  });

  return activePromise;
}
