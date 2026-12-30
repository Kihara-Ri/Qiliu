import { invoke } from "@tauri-apps/api/core";
import { setupDanmakuWindow } from "./danmaku-window";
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
  /** Picture address for each emote code, such as "[dog]". */
  emotes?: Record<string, string>;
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

/** Said by this many at once, a line is what the room is talking about. */
const HOT_COUNT = 3;

/** The line cut into words and the codes that have a picture. */
export function segments(content: string, emotes: Record<string, string> = {}): { text: string; image?: string }[] {
  const parts: { text: string; image?: string }[] = [];
  for (const piece of content.split(/(\[[^[\]]+\])/u)) {
    if (!piece) continue;
    const image = Object.prototype.hasOwnProperty.call(emotes, piece) ? emotes[piece] : undefined;
    const last = parts[parts.length - 1];
    if (!image && last && !last.image) last.text += piece;
    else parts.push({ text: piece, image });
  }
  return parts;
}

/** Short reactions and much repeated lines get their own look, so the list is not all one tone. */
export function lineTone(text: string, count: number): "hot" | "shout" | "" {
  if (count >= HOT_COUNT) return "hot";
  return [...text].length <= 4 ? "shout" : "";
}

/** What viewers said in the last few minutes, shown only when asked for. */
export function setupDanmaku(app: HTMLElement, actions: DanmakuActions) {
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
  /** Whether the list stays with the newest line; scrolling up stops that. */
  let following = true;
  let view: DanmakuView | null = null;
  /** New lines come in one at a time rather than a whole read at once; ids above this still wait. */
  let revealed = -1;
  let dripTimer: number | undefined;
  const calm = window.matchMedia("(prefers-reduced-motion: reduce)");
  setupDanmakuWindow(app, panel);

  enabledInput.checked = localStorage.getItem(STORAGE_KEY) !== "false";
  element("danmaku-setting").hidden = phone;
  enabledInput.addEventListener("change", () => {
    localStorage.setItem(STORAGE_KEY, String(enabledInput.checked));
    sync();
  });
  toggle.addEventListener("click", () => setOpen(!open));
  closeButton.addEventListener("click", () => setOpen(false));
  latest.addEventListener("click", () => {
    toEnd();
    void refresh();
  });
  list.addEventListener("scroll", () => {
    following = atEnd();
    if (following) latest.hidden = true;
  });
  // Resizing the window or the words is not scrolling away.
  const stay = () => { if (following) toEnd(); };
  new ResizeObserver(stay).observe(list);
  panel.addEventListener("input", stay);
  // As in the control bar: pressing with a pointer leaves the shortcuts with the player.
  panel.addEventListener("mousedown", (event) => {
    if (event.target instanceof Element && event.target.closest("button")) event.preventDefault();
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
    panel.classList.toggle("is-open", open);
    panel.inert = !open;
    toggle.setAttribute("aria-expanded", String(open));
    window.clearInterval(timer);
    window.clearTimeout(dripTimer);
    if (!open) return;
    clear();
    void refresh();
    timer = window.setInterval(() => void refresh(), REFRESH_MS);
  }

  async function refresh(): Promise<void> {
    const source = receiving;
    const next = await invoke<DanmakuView>("read_danmaku").catch(() => null);
    if (next && open && source === receiving) render(next);
  }

  function render(next: DanmakuView): void {
    view = next;
    // What is already there when the panel opens appears together.
    if (revealed < 0) revealed = next.lines.reduce((max, line) => Math.max(max, line.id), -1);
    drip();
  }

  function drip(): void {
    window.clearTimeout(dripTimer);
    const waiting = view!.lines.filter((line) => line.id > revealed);
    if (waiting.length) revealed = waiting[0].id;
    draw(view!);
    if (waiting.length > 1) dripTimer = window.setTimeout(drip, Math.min(600, REFRESH_MS / waiting.length));
  }

  function draw(current: DanmakuView): void {
    // Where each line is seen now, part way through an earlier slide or not.
    const before = new Map([...rows].map(([id, node]) => [id, node.getBoundingClientRect().top]));
    // A sliding line would count towards the scroll height.
    for (const animation of list.getAnimations?.({ subtree: true }) ?? []) animation.finish();
    // Someone is reading further up or selecting text: leave the list alone.
    if (!following || selecting()) {
      latest.hidden = !current.lines.some((line) => line.id > newestId);
      return;
    }
    latest.hidden = true;
    const lines = current.lines.filter((line) => line.id <= revealed);
    const next = JSON.stringify(lines.length
      ? lines.map((line) => [line.id, line.count, minuteLabel(line.ageSeconds)]) : current.status);
    if (next === shown) return;
    const first = shown === "";
    shown = next;
    const nodes: HTMLElement[] = [];
    const kept = new Set<number>();
    let heading = "";
    for (const line of lines) {
      const label = minuteLabel(line.ageSeconds);
      if (label !== heading) nodes.push(text("p", "danmaku-time", heading = label));
      nodes.push(row(line, current.emotes));
      kept.add(line.id);
      newestId = Math.max(newestId, line.id);
    }
    for (const id of rows.keys()) if (!kept.has(id)) rows.delete(id);
    if (!nodes.length) nodes.push(text("p", "danmaku-empty", emptyMessage(current.status)));
    list.replaceChildren(...nodes);
    toEnd();
    if (!first && !calm.matches) slide(before);
  }

  /** Old lines glide up to their new place while new ones rise in under them. */
  function slide(before: Map<number, number>): void {
    const timing = { duration: 360, easing: "cubic-bezier(.2,.8,.2,1)" };
    const moves: [HTMLElement, number | null][] = [...rows].map(([id, node]) => {
      const was = before.get(id);
      return [node, was === undefined ? null : was - node.getBoundingClientRect().top];
    });
    for (const [node, offset] of moves) {
      if (offset === null) {
        node.animate?.([{ opacity: 0, transform: "translateY(18px)" }, { opacity: 1, transform: "none" }], timing);
        node.firstElementChild!.animate?.([{ boxShadow: "inset 3px 0 0 var(--accent)" }, { boxShadow: "inset 3px 0 0 transparent" }], { duration: 2400 });
      } else if (offset) node.animate?.([{ transform: `translateY(${offset}px)` }, { transform: "none" }], timing);
    }
  }

  function row(line: DanmakuLine, emotes?: Record<string, string>): HTMLElement {
    let node = rows.get(line.id);
    if (!node) {
      node = document.createElement("p");
      node.className = "danmaku-line";
      const words = document.createElement("span");
      words.append(...segments(line.text, emotes).map((part) => part.image ? picture(part.image, part.text) : part.text));
      node.append(words, text("b", "", ""));
      rows.set(line.id, node);
    }
    const count = node.lastElementChild as HTMLElement;
    count.hidden = line.count < 2;
    count.textContent = `×${line.count}`;
    node.dataset.tone = lineTone(line.text, line.count);
    return node;
  }

  function clear(): void {
    rows.clear();
    list.replaceChildren();
    latest.hidden = true;
    shown = "";
    newestId = -1;
    revealed = -1;
    view = null;
    following = true;
  }

  function picture(source: string, code: string): HTMLImageElement {
    const image = document.createElement("img");
    image.className = "danmaku-emote";
    image.referrerPolicy = "no-referrer";
    image.alt = code;
    image.title = code;
    image.addEventListener("load", stay);
    // Without its picture the code is still readable.
    image.addEventListener("error", () => image.replaceWith(code));
    image.src = source;
    return image;
  }

  function toEnd(): void {
    following = true;
    list.scrollTop = list.scrollHeight;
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
    /** Returns whether there was anything to close. */
    close(): boolean {
      const wasOpen = open;
      setOpen(false);
      return wasOpen;
    },
    dispose: () => {
      window.clearInterval(timer);
      window.clearTimeout(dripTimer);
    },
  };
}

function text(tag: string, className: string, content: string): HTMLElement {
  const node = document.createElement(tag);
  node.className = className;
  node.textContent = content;
  return node;
}
