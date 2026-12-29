export type RowGroup = "live" | "offline" | "unknown";

/** One playable room or channel, wherever it is listed: favorites, directory or search. */
export interface SourceItem {
  id: string;
  source: string;
  name: string;
  detail: string[];
  image: string;
  tv: boolean;
  /** ISO country code of a TV channel, shown as a small tag on grid tiles. */
  region?: string;
}

export interface RowState {
  current: boolean;
  /** Playback state of the current source, otherwise empty. */
  status: string;
  group: RowGroup;
  saved: boolean;
  /** Why this TV source cannot be played, otherwise empty. */
  unavailable?: string;
  /** A television channel that has shown a picture on this device. */
  seen?: boolean;
}

export interface RowActions {
  play(item: SourceItem): void;
  toggleSaved(item: SourceItem): void;
}

export function createSourceRow(item: SourceItem, actions: RowActions): HTMLElement {
  const row = document.createElement("div");
  row.className = "source-row";
  row.dataset.sourceId = item.id;
  row.dataset.sourceName = item.name;
  row.classList.toggle("is-tv", item.tv);

  const play = document.createElement("button");
  play.type = "button";
  play.className = "row-play";
  play.addEventListener("click", () => actions.play(item));

  const face = document.createElement("span");
  face.className = "row-face";
  const fallback = document.createElement(item.tv ? "i" : "b");
  fallback.setAttribute("aria-hidden", "true");
  if (item.tv) fallback.className = "bi bi-tv";
  else fallback.textContent = [...item.name][0] ?? "";
  face.append(fallback);
  if (item.image) {
    const image = document.createElement("img");
    image.alt = "";
    image.loading = "lazy";
    image.referrerPolicy = "no-referrer";
    image.addEventListener("load", () => fallback.remove(), { once: true });
    image.addEventListener("error", () => image.remove(), { once: true });
    image.src = item.image;
    face.append(image);
  }

  const copy = document.createElement("span");
  copy.className = "row-copy";
  const name = document.createElement("span");
  name.className = "row-name";
  name.textContent = item.name;
  const detail = document.createElement("span");
  detail.className = "row-detail";
  for (const part of item.detail) {
    const span = document.createElement("span");
    span.textContent = part;
    detail.append(span);
  }
  const reason = document.createElement("span");
  reason.className = "row-reason";
  copy.append(name, detail, reason);
  if (item.region) {
    // Region code for grid tiles; screen readers already hear the full name in the detail line.
    const region = document.createElement("span");
    region.className = "row-region";
    region.setAttribute("aria-hidden", "true");
    region.textContent = item.region;
    face.append(region);
  }
  const live = document.createElement("span");
  live.className = "visually-hidden row-live";
  const status = document.createElement("span");
  status.className = "row-status";
  play.append(face, copy, live, status);

  const save = document.createElement("button");
  save.type = "button";
  save.className = "row-save";
  const mark = document.createElement("i");
  mark.setAttribute("aria-hidden", "true");
  save.append(mark);
  save.addEventListener("click", () => actions.toggleSaved(item));

  row.append(play, save);
  return row;
}

export function updateSourceRow(row: HTMLElement, state: RowState): void {
  const play = row.querySelector<HTMLElement>(".row-play")!;
  row.classList.toggle("is-current", state.current);
  row.classList.toggle("is-live", state.group === "live" && !row.classList.contains("is-tv"));
  row.classList.toggle("is-offline", state.group === "offline");
  row.classList.toggle("is-unavailable", Boolean(state.unavailable));
  setText(row.querySelector(".row-reason")!, state.unavailable ?? "");
  if (state.current) play.setAttribute("aria-current", "true");
  else play.removeAttribute("aria-current");
  setText(row.querySelector(".row-status")!, state.status);
  // A channel that is marked unplayable does not also carry the dot for "showed a picture before".
  row.classList.toggle("is-seen", Boolean(state.seen && !state.unavailable));
  setText(row.querySelector(".row-live")!, row.classList.contains("is-live") ? "已开播" : state.unavailable ? "无法播放" : state.seen ? "曾放出画面" : "");
  renderSaveButton(row.querySelector<HTMLButtonElement>(".row-save")!, state.saved, row.dataset.sourceName!);
}

export function renderSaveButton(button: HTMLButtonElement, saved: boolean, name: string): void {
  const icon = `bi ${saved ? "bi-bookmark-fill" : "bi-bookmark"}`;
  const mark = button.querySelector("i")!;
  if (mark.className !== icon) mark.className = icon;
  button.classList.toggle("is-saved", saved);
  button.setAttribute("aria-pressed", String(saved));
  button.setAttribute("aria-label", `收藏${name}`);
  button.title = saved ? "取消收藏" : "收藏";
}

function setText(node: Element, text: string): void {
  if (node.textContent !== text) node.textContent = text;
}
