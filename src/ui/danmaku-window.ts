/**
 * The danmaku panel as a small window over the picture: drag its title to move it, its corner to size it,
 * and set how solid it is and how large the words are. Everything is remembered on this computer.
 * It only places the panel; opening it and filling it belong to danmaku.ts.
 */
import { element } from "./dom";

const STORAGE_KEY = "qiliu.danmaku.window.v1";
const MIN_WIDTH = 220;
const MIN_HEIGHT = 140;
const EDGE = 8;

/** `right` rather than `left`: a panel put at the right stays there when the window changes size. */
export interface Box { right: number; top: number; width: number; height: number }
type Saved = { box?: Box; alpha: number; size: number };

const clamp = (value: number, min: number, max: number) => Math.min(max, Math.max(min, value));

/** Keeps the whole panel inside the player, shrinking it only when the player is smaller than it. */
export function fitBox(box: Box, areaWidth: number, areaHeight: number): Box {
  const width = clamp(box.width, MIN_WIDTH, Math.max(MIN_WIDTH, areaWidth - EDGE * 2));
  const height = clamp(box.height, MIN_HEIGHT, Math.max(MIN_HEIGHT, areaHeight - EDGE * 2));
  return {
    width,
    height,
    right: clamp(box.right, EDGE, Math.max(EDGE, areaWidth - width - EDGE)),
    top: clamp(box.top, EDGE, Math.max(EDGE, areaHeight - height - EDGE)),
  };
}

/** Until it is moved: top right, below the buttons and clear of the control bar. */
export function defaultBox(areaHeight: number, top = 72): Box {
  return { right: 16, top, width: 320, height: Math.min(420, areaHeight - top - 88) };
}

export function readSaved(raw: string | null): Saved {
  const saved: Saved = { alpha: 60, size: 16 };
  try {
    const value = JSON.parse(raw ?? "null");
    if (Number.isFinite(value?.alpha)) saved.alpha = clamp(value.alpha, 20, 95);
    if (Number.isFinite(value?.size)) saved.size = clamp(value.size, 13, 22);
    const box = value?.box;
    if (box && [box.right, box.top, box.width, box.height].every(Number.isFinite)) saved.box = box;
  } catch { /* A damaged entry only loses the layout. */ }
  return saved;
}

export function setupDanmakuWindow(app: HTMLElement, panel: HTMLElement) {
  const title = element<HTMLElement>("danmaku-title");
  const grip = element<HTMLButtonElement>("danmaku-grip");
  const tune = element<HTMLButtonElement>("danmaku-tune");
  const settings = element<HTMLElement>("danmaku-settings");
  const sliders = { alpha: element<HTMLInputElement>("danmaku-alpha"), size: element<HTMLInputElement>("danmaku-size") };
  const saved = readSaved(localStorage.getItem(STORAGE_KEY));
  const save = () => localStorage.setItem(STORAGE_KEY, JSON.stringify(saved));
  const current = () => fitBox(saved.box ?? defaultBox(app.clientHeight, buttonsEnd()), app.clientWidth, app.clientHeight);

  /** Windows keeps its buttons lower than other platforms, under the window controls. */
  function buttonsEnd(): number {
    return document.documentElement.dataset.platform === "windows" ? 108 : 72;
  }

  function place(): void {
    const box = current();
    panel.style.right = `${box.right}px`;
    panel.style.top = `${box.top}px`;
    panel.style.width = `${box.width}px`;
    panel.style.height = `${box.height}px`;
    panel.style.setProperty("--danmaku-alpha", `${saved.alpha}%`);
    panel.style.setProperty("--danmaku-size", `${saved.size}px`);
  }

  /** Moving shifts the box; resizing keeps the left edge, so the corner follows the pointer. */
  function change(from: Box, dx: number, dy: number, resize: boolean): void {
    if (resize) {
      const width = clamp(from.width + dx, MIN_WIDTH, app.clientWidth - (app.clientWidth - from.right - from.width) - EDGE);
      const height = clamp(from.height + dy, MIN_HEIGHT, app.clientHeight - from.top - EDGE);
      saved.box = { top: from.top, width, height, right: from.right + from.width - width };
    } else {
      saved.box = fitBox({ ...from, right: from.right - dx, top: from.top + dy }, app.clientWidth, app.clientHeight);
    }
    place();
  }

  const drags: [HTMLElement, boolean][] = [[title.parentElement!, false], [grip, true]];
  for (const [handle, resize] of drags) {
    let start: { id: number; x: number; y: number; box: Box } | undefined;
    handle.addEventListener("pointerdown", (event) => {
      if (event.button !== 0 || (!resize && (event.target as Element).closest("button"))) return;
      event.preventDefault();
      start = { id: event.pointerId, x: event.clientX, y: event.clientY, box: current() };
      handle.setPointerCapture(event.pointerId);
    });
    handle.addEventListener("pointermove", (event) => {
      if (start?.id === event.pointerId) change(start.box, event.clientX - start.x, event.clientY - start.y, resize);
    });
    const finish = () => { if (start) save(); start = undefined; };
    handle.addEventListener("pointerup", finish);
    handle.addEventListener("lostpointercapture", finish);
  }
  const keys: [HTMLElement, boolean][] = [[title, false], [grip, true]];
  for (const [handle, resize] of keys) {
    handle.addEventListener("keydown", (event) => {
      const arrow = ({ ArrowLeft: [-16, 0], ArrowRight: [16, 0], ArrowUp: [0, -16], ArrowDown: [0, 16] } as const)[event.key as "ArrowUp"];
      if (!arrow) return;
      // Otherwise the arrows would also change the volume.
      event.preventDefault();
      event.stopPropagation();
      change(current(), arrow[0], arrow[1], resize);
      save();
    });
  }
  tune.addEventListener("click", () => {
    settings.hidden = !settings.hidden;
    tune.setAttribute("aria-expanded", String(!settings.hidden));
  });
  for (const key of ["alpha", "size"] as const) {
    sliders[key].value = String(saved[key]);
    sliders[key].addEventListener("input", () => {
      saved[key] = Number(sliders[key].value);
      place();
      save();
    });
    sliders[key].addEventListener("keydown", (event) => { if (event.key.startsWith("Arrow")) event.stopPropagation(); });
  }
  new ResizeObserver(place).observe(app);
  place();
}
