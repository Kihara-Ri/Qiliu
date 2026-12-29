import { getCurrentWindow } from "@tauri-apps/api/window";
import { writeText } from "@tauri-apps/plugin-clipboard-manager";
import { element, isPrimaryShortcut } from "./dom";

const ON_TOP_STORAGE_KEY = "qiliu.always-on-top.v1";

interface WindowActions {
  readonly open: boolean;
  readonly preferencesOpen: boolean;
  restoreWindowedRatio(): void;
  setSettingsOpen(open: boolean): void;
  setPreferencesOpen(open: boolean): void;
  closeSelectors(): void;
  back(): void;
  toggleDanmaku(): void;
  closeDanmaku(): boolean;
  clearLobby(): boolean;
  togglePause(): Promise<void>;
  toggleMute(): Promise<void>;
  nudgeVolume(delta: number): Promise<void>;
}

export function setupWindowControls(app: HTMLElement, coarsePointer: MediaQueryList, actions: WindowActions): void {
  const windowDragRegion = element<HTMLElement>("window-drag-region");
  const windowMinimize = element<HTMLButtonElement>("window-minimize");
  const windowMaximize = element<HTMLButtonElement>("window-maximize");
  const windowClose = element<HTMLButtonElement>("window-close");
  const fullscreenToggle = element<HTMLButtonElement>("fullscreen-toggle");
  const onTopToggle = element<HTMLButtonElement>("on-top-toggle");
  const appWindow = getCurrentWindow();
  const windowsPlatform = /Windows/u.test(navigator.userAgent);

  document.documentElement.dataset.input = coarsePointer.matches ? "touch" : "pointer";
  const phone = /Android|iPhone|iPad/u.test(navigator.userAgent) || navigator.maxTouchPoints > 1 && /Mac/u.test(navigator.userAgent);
  document.documentElement.dataset.platform = windowsPlatform ? "windows"
    : /Mac/u.test(navigator.userAgent) && !phone ? "macos" : "default";
  // Phones already give the app the whole screen.
  fullscreenToggle.hidden = phone;
  onTopToggle.hidden = phone;
  let onTop = false;
  onTopToggle.addEventListener("click", () => void setOnTop(!onTop));
  if (!phone && localStorage.getItem(ON_TOP_STORAGE_KEY) === "true") void setOnTop(true);
  const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)");
  let fullscreenSyncTimer: number | null = null;
  let fullscreenTransitionTimer: number | null = null;
  let fullscreenTransitioning = false;
  let fullscreenGuardUntil = 0;
  let previousFullscreen = false;
  fullscreenToggle.addEventListener("click", () => void toggleFullscreen());
  window.addEventListener("resize", () => {
    if (fullscreenTransitioning) {
      scheduleFinishFullscreenTransition(140);
      return;
    }
    scheduleFullscreenSync();
  });
  windowMinimize.addEventListener("click", () => void appWindow.minimize());
  windowMaximize.addEventListener("click", () => void appWindow.toggleMaximize());
  windowClose.addEventListener("click", () => void appWindow.close());
  windowDragRegion.addEventListener("mousedown", (event) => {
    if (coarsePointer.matches) return;
    if (event.button !== 0) return;
    void appWindow.isFullscreen().then((fullscreen) => {
      if (!fullscreen) void appWindow.startDragging();
    });
  });
  windowDragRegion.addEventListener("dblclick", (event) => {
    if (!windowsPlatform) return;
    event.preventDefault();
    event.stopPropagation();
    void appWindow.toggleMaximize();
  });

  app.addEventListener("dblclick", (event) => {
    if (coarsePointer.matches) return;
    const target = event.target;
    if (!(target instanceof Element)) return;
    if (target.closest("button, input, select, .settings-panel, .settings-modal-backdrop, .control-bar, .now-title, .panel-notice, .lobby, .playback-notice, .recover-strip, .window-drag-region, .window-controls, .danmaku-panel")) return;
    event.preventDefault();
    event.stopPropagation();
    void toggleFullscreen();
  }, { capture: true });

  document.addEventListener("keydown", (event) => {
    const target = document.activeElement ?? event.target;
    if (isPrimaryShortcut(event, "c")) {
      const selected = selectedText(target);
      if (selected) {
        event.preventDefault();
        void writeText(selected);
        return;
      }
    }
    const isInteractive =
      target instanceof HTMLInputElement ||
      target instanceof HTMLTextAreaElement ||
      target instanceof HTMLButtonElement ||
      target instanceof HTMLSelectElement ||
      (target instanceof HTMLElement && (target.isContentEditable || !!target.closest("summary")));
    if (event.key === "Escape" && (actions.preferencesOpen || actions.open)) {
      actions.back();
      return;
    }
    if (event.key === "Escape" && !actions.open && (actions.closeDanmaku() || actions.clearLobby())) {
      return;
    }
    if (isInteractive || actions.preferencesOpen) return;
    if (event.code === "Space") {
      event.preventDefault();
      void actions.togglePause();
    }
    if (event.ctrlKey || event.metaKey || event.altKey) return;
    const key = event.key.toLowerCase();
    if (key === "f") {
      event.preventDefault();
      void toggleFullscreen();
    } else if (key === "m") {
      event.preventDefault();
      void actions.toggleMute();
    } else if (key === "c") {
      event.preventDefault();
      actions.toggleDanmaku();
    } else if (key === "t" && !phone) {
      event.preventDefault();
      if (!event.repeat) void setOnTop(!onTop);
    } else if (key === "i") {
      event.preventDefault();
      actions.setSettingsOpen(!actions.open);
    } else if (key === ",") {
      event.preventDefault();
      actions.setPreferencesOpen(!actions.preferencesOpen);
    } else if (event.key === "ArrowUp" || event.key === "ArrowDown") {
      event.preventDefault();
      void actions.nudgeVolume(event.key === "ArrowUp" ? 0.05 : -0.05);
    } else if (event.key === "Escape" && !actions.open) {
      void appWindow.isFullscreen().then((fullscreen) => {
        if (fullscreen) void transitionFullscreen(false);
      });
    }
  });
  /** Keeps the window above every other app until it is switched off again, also after a restart. */
  async function setOnTop(next: boolean): Promise<void> {
    try {
      await appWindow.setAlwaysOnTop(next);
    } catch {
      return;
    }
    onTop = next;
    localStorage.setItem(ON_TOP_STORAGE_KEY, String(next));
    onTopToggle.setAttribute("aria-pressed", String(next));
    onTopToggle.title = next ? "取消置顶 (T)" : "窗口置顶 (T)";
    onTopToggle.querySelector("i")!.className = `bi ${next ? "bi-pin-fill" : "bi-pin"}`;
  }

  function applyFullscreenState(fullscreen: boolean): void {
    const label = fullscreen ? "退出全屏" : "全屏";
    fullscreenToggle.dataset.fullscreen = String(fullscreen);
    fullscreenToggle.setAttribute("aria-label", label);
    fullscreenToggle.title = label;
  }

  function scheduleFinishFullscreenTransition(delay: number): void {
    if (fullscreenTransitionTimer !== null) window.clearTimeout(fullscreenTransitionTimer);
    fullscreenTransitionTimer = window.setTimeout(() => {
      fullscreenTransitionTimer = null;
      fullscreenTransitioning = false;
      void renderFullscreen().finally(() => {
        app.classList.remove("is-fullscreen-transitioning");
      });
    }, delay);
  }

  function scheduleFullscreenSync(delay = 140): void {
    if (fullscreenSyncTimer !== null) window.clearTimeout(fullscreenSyncTimer);
    fullscreenSyncTimer = window.setTimeout(() => {
      fullscreenSyncTimer = null;
      if (performance.now() < fullscreenGuardUntil) {
        scheduleFullscreenSync(Math.max(80, fullscreenGuardUntil - performance.now() + 40));
        return;
      }
      void renderFullscreen();
    }, delay);
  }

  async function transitionFullscreen(next: boolean): Promise<void> {
    if (fullscreenTransitioning) return;
    actions.closeSelectors();
    fullscreenTransitioning = true;
    fullscreenGuardUntil = performance.now() + 950;
    const hideDelay = reducedMotion.matches ? 0 : 115;
    if (hideDelay > 0) {
      app.classList.add("is-fullscreen-transitioning");
      await new Promise<void>((resolve) => window.setTimeout(resolve, hideDelay));
    }
    applyFullscreenState(next);
    try {
      await appWindow.setFullscreen(next);
      if (next) previousFullscreen = true;
    } catch {
      applyFullscreenState(!next);
    }
    scheduleFinishFullscreenTransition(reducedMotion.matches ? 60 : 720);
  }

  async function toggleFullscreen(): Promise<void> {
    const current = Boolean(await appWindow.isFullscreen());
    await transitionFullscreen(!current);
  }

  async function renderFullscreen(): Promise<void> {
    const fullscreen = Boolean(await appWindow.isFullscreen());
    applyFullscreenState(fullscreen);
    if (previousFullscreen && !fullscreen) actions.restoreWindowedRatio();
    previousFullscreen = fullscreen;
    // macOS drops the window back to the normal level when it enters fullscreen.
    if (onTop && !fullscreen) await appWindow.setAlwaysOnTop(true).catch(() => undefined);
  }

  function selectedText(target: EventTarget | null): string {
    if (target instanceof HTMLInputElement || target instanceof HTMLTextAreaElement) {
      const start = target.selectionStart ?? 0;
      const end = target.selectionEnd ?? start;
      return target.value.slice(start, end);
    }
    return window.getSelection()?.toString() ?? "";
  }
}
