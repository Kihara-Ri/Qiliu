import { invoke } from "@tauri-apps/api/core";
import { element } from "./dom";

const STORAGE_KEY = "qiliu.danmaku.v1";
const REFRESH_MS = 1_500;

interface DanmakuLine {
  id: number;
  text: string;
  count: number;
  ageSeconds: number;
}

interface DanmakuView {
  status: "connecting" | "connected" | "interrupted";
  lines: DanmakuLine[];
}

interface DanmakuActions {
  /** The channel panel sits in the same place, so only one of them is open. */
  closeList(): void;
}

const PLATFORMS = ["bilibili", "huya", "douyu", "twitch"];

/** The platforms whose chat the desktop app can receive. */
export function hasDanmaku(platform: string): boolean {
  return PLATFORMS.includes(platform);
}

export function minuteLabel(ageSeconds: number): string {
  const minutes = Math.floor(ageSeconds / 60);
  return minutes < 1 ? "刚刚" : `${minutes} 分钟前`;
}

export function emptyMessage(status: DanmakuView["status"]): string {
  if (status === "connecting") return "正在连接弹幕…";
  return status === "connected" ? "最近 3 分钟没有人发弹幕。" : "弹幕连接断开了，直播不受影响。正在自动重连。";
}

/** What viewers said in the last few minutes, shown only when asked for. */
export function setupDanmaku(app: HTMLElement, video: HTMLVideoElement, actions: DanmakuActions) {
  const panel = element<HTMLElement>("danmaku-panel");
  const toggle = element<HTMLButtonElement>("danmaku-toggle");
  const list = element<HTMLElement>("danmaku-list");
  const latest = element<HTMLButtonElement>("danmaku-latest");
  const closeButton = element<HTMLButtonElement>("danmaku-close");
  const enabledInput = element<HTMLInputElement>("danmaku-enabled");
  const phone = /Android|iPhone|iPad/u.test(navigator.userAgent);
  const rows = new Map<number, HTMLElement>();
  let room: string | null = null;
  let receiving: string | null = null;
  let open = false;
  let timer: number | undefined;
  let shown = "";
  let newestId = -1;
  let columnWidth = 0;
  // Window changes are applied one after another. A reloaded page starts by giving back any extra width.
  let arranging: Promise<unknown> = phone ? Promise.resolve() : setColumn(0);

  enabledInput.checked = localStorage.getItem(STORAGE_KEY) !== "false";
  element("danmaku-setting").hidden = phone;
  enabledInput.addEventListener("change", () => {
    localStorage.setItem(STORAGE_KEY, String(enabledInput.checked));
    sync();
  });
  toggle.addEventListener("click", () => setOpen(!open));
  closeButton.addEventListener("click", () => setOpen(false));
  latest.addEventListener("click", () => {
    list.scrollTop = list.scrollHeight;
    void refresh();
  });
  list.addEventListener("scroll", () => {
    if (atEnd()) latest.hidden = true;
  });
  // As in the control bar: pressing with a pointer leaves the shortcuts with the player.
  panel.addEventListener("mousedown", (event) => {
    if (event.target instanceof Element && event.target.closest("button")) event.preventDefault();
  });
  app.addEventListener("click", (event) => {
    if (open && event.target === video) setOpen(false);
  });

  function sync(): void {
    const next = enabledInput.checked && !phone ? room : null;
    toggle.hidden = !next;
    if (next === receiving) return;
    receiving = next;
    setOpen(false);
    clear();
    void (next ? invoke("start_danmaku", { source: next }) : invoke("stop_danmaku")).catch(() => undefined);
  }

  function setOpen(next: boolean): void {
    if (next === open || (next && !receiving)) return;
    open = next;
    if (open) actions.closeList();
    if (!open && panel.contains(document.activeElement)) toggle.focus();
    arranging = arranging.then(arrange);
    panel.inert = !open;
    toggle.setAttribute("aria-expanded", String(open));
    window.clearInterval(timer);
    if (!open) return;
    clear();
    void refresh();
    timer = window.setInterval(() => void refresh(), REFRESH_MS);
  }

  /** Widens the window for the column first, so the picture keeps its size where the screen has room. */
  async function arrange(): Promise<void> {
    const under = window.matchMedia("(max-width: 600px) and (orientation: portrait)").matches;
    const width = !open || under ? 0 : Math.round(Math.min(340, Math.max(260, window.innerWidth * 0.26)));
    // The page's own clamp() follows the window width, which is about to change.
    if (width) app.style.setProperty("--danmaku-width", `${width}px`);
    columnWidth = width;
    const resized = await setColumn(width);
    // A window that has already changed size needs no sliding; animating would squeeze the picture.
    app.classList.toggle("danmaku-still", resized);
    app.classList.toggle("danmaku-open", open);
    panel.classList.toggle("is-open", open);
    if (resized) requestAnimationFrame(() => requestAnimationFrame(() => app.classList.remove("danmaku-still")));
  }

  function setColumn(width: number): Promise<boolean> {
    return invoke<boolean>("set_side_column", { width }).then(Boolean, () => false);
  }

  async function refresh(): Promise<void> {
    const source = receiving;
    const view = await invoke<DanmakuView>("read_danmaku").catch(() => null);
    if (view && open && source === receiving) render(view);
  }

  function render(view: DanmakuView): void {
    // Someone is reading further up or selecting text: leave the list alone.
    if (!atEnd() || selecting()) {
      latest.hidden = !view.lines.some((line) => line.id > newestId);
      return;
    }
    latest.hidden = true;
    const next = JSON.stringify(view.lines.length
      ? view.lines.map((line) => [line.id, line.count, minuteLabel(line.ageSeconds)]) : view.status);
    if (next === shown) return;
    shown = next;
    const nodes: HTMLElement[] = [];
    const kept = new Set<number>();
    let heading = "";
    for (const line of view.lines) {
      const label = minuteLabel(line.ageSeconds);
      if (label !== heading) nodes.push(text("p", "danmaku-time", heading = label));
      nodes.push(row(line));
      kept.add(line.id);
      newestId = Math.max(newestId, line.id);
    }
    for (const id of rows.keys()) if (!kept.has(id)) rows.delete(id);
    if (!nodes.length) nodes.push(text("p", "danmaku-empty", emptyMessage(view.status)));
    list.replaceChildren(...nodes);
    list.scrollTop = list.scrollHeight;
  }

  function row(line: DanmakuLine): HTMLElement {
    let node = rows.get(line.id);
    if (!node) {
      node = document.createElement("p");
      node.className = "danmaku-line";
      node.append(text("span", "", line.text), text("b", "", ""));
      rows.set(line.id, node);
    }
    const count = node.lastElementChild as HTMLElement;
    count.hidden = line.count < 2;
    count.textContent = `×${line.count}`;
    return node;
  }

  function clear(): void {
    rows.clear();
    list.replaceChildren();
    latest.hidden = true;
    shown = "";
    newestId = -1;
  }

  function atEnd(): boolean {
    return list.scrollHeight - list.scrollTop - list.clientHeight < 24;
  }

  function selecting(): boolean {
    const selection = window.getSelection();
    return Boolean(selection && !selection.isCollapsed && list.contains(selection.anchorNode));
  }

  return {
    /** The room on screen, or null when there is nothing to listen to. */
    watch(source: string | null): void {
      room = source;
      sync();
    },
    toggle: () => setOpen(!open),
    /** After leaving fullscreen: the window can be sized for the column again. */
    fitWindow(): void {
      if (!phone) arranging = arranging.then(() => setColumn(columnWidth));
    },
    /** Returns whether there was anything to close. */
    close(): boolean {
      const wasOpen = open;
      setOpen(false);
      return wasOpen;
    },
    dispose: () => window.clearInterval(timer),
  };
}

function text(tag: string, className: string, content: string): HTMLElement {
  const node = document.createElement(tag);
  node.className = className;
  node.textContent = content;
  return node;
}
