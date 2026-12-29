import { invoke } from "@tauri-apps/api/core";
import { readText } from "@tauri-apps/plugin-clipboard-manager";
import { FavoriteLiveStatus } from "../favorite-live-status";
import { blockedSource, TvFailures } from "../source-availability";
import { IptvDirectory } from "../iptv-directory";
import { readSeenChannels, rememberSeenChannel } from "../seen-channels";
import type { PlaybackPhase, PlaybackStats, PlaybackViewState } from "../playback-supervisor";
import type { SourcePreview } from "./playback-view";
import { element, isPrimaryShortcut } from "./dom";
import { createSourceRow, renderSaveButton, updateSourceRow, type RowGroup, type SourceItem } from "./favorite-row";
import {
  activateFavorite,
  addFavoriteSource,
  deactivateFavorite,
  MAX_FAVORITES,
  normalizeLiveSource,
  readLastPlayedSource,
  readSourceLibrary,
  removeFavorite,
  restoreFavorite,
  updateActiveFavoriteMetadata,
  writeLastPlayedSource,
  writeSourceLibrary,
  type FavoriteSource,
  type NormalizedSource,
} from "../source-library";

const SEARCH_LIMIT = 60;
const LOBBY_LIMIT = 4;
const NOTICE_MS = 5_000;
const RECENT_LIMIT = 6;
const USUAL_CHANNELS = ["iptv:CCTV1.cn", "iptv:CCTV13.cn"];
const ANCHOR_SEARCH_DEBOUNCE_MS = 320;

interface AnchorSearchHit {
  id: string;
  source: string;
  name: string;
  platform: string;
  platformLabel: string;
  category: string;
  avatarUrl: string;
  live: boolean;
}

interface SourceActions {
  readonly stats: PlaybackStats | null;
  readonly phase: PlaybackPhase;
  readonly phaseLabel: string;
  /** Starts a different source, or the same one again after a failure. */
  play(source: NormalizedSource, preview?: SourcePreview): void;
  /** The row of the source that is already on screen was chosen. */
  keepWatching(): void;
  showFavorites(): void;
  showChannels(): void;
}

export function setupSources(actions: SourceActions) {
  const app = element<HTMLElement>("app");
  const watchLayer = element<HTMLElement>("panel-watch");
  const search = element<HTMLInputElement>("panel-search");
  const searchClear = element<HTMLButtonElement>("panel-search-clear");
  const results = element<HTMLElement>("search-results");
  const lobbySearch = element<HTMLInputElement>("lobby-search");
  const lobbySearchClear = element<HTMLButtonElement>("lobby-search-clear");
  const lobbyList = element<HTMLElement>("lobby-list");
  const favoritesList = element<HTMLElement>("favorites-list");
  const strip = element<HTMLElement>("favorite-strip");
  const commonList = element<HTMLElement>("tv-common");
  const currentSave = element<HTMLButtonElement>("current-save");
  const hud = element<HTMLElement>("hud");
  const notice = element<HTMLElement>("panel-notice");
  const noticeText = element<HTMLElement>("panel-notice-text");
  const noticeUndo = element<HTMLButtonElement>("panel-notice-undo");
  const favoriteRows = new Map<string, { key: string; row: HTMLElement }>();
  // The strip and the grid show the same rooms as the full list, so they need nodes of their own.
  const stripRows = new Map<string, { key: string; row: HTMLElement }>();
  const commonTiles = new Map<string, { key: string; row: HTMLElement }>();
  let seenChannels = readSeenChannels(window.localStorage);
  let library = readSourceLibrary(window.localStorage);
  let currentSource: NormalizedSource | null = null;
  let clipboardFailure = "";
  let lobbyClipboardFailure = "";
  let noticeTimer: number | undefined;
  let undo: (() => void) | undefined;
  let anchorSearchQuery = "";
  let anchorSearchHits: AnchorSearchHit[] = [];
  let anchorSearchPending = false;
  let anchorSearchTimer: number | undefined;
  let anchorSearchSeq = 0;

  const tvFailures = new TvFailures(window.localStorage);

  const favoriteLiveStatus = new FavoriteLiveStatus(
    source => invoke<boolean>("get_live_status", { source }),
    renderFavorites,
  );
  function refreshVisibleFavorites(): void {
    if (document.hidden) return;
    // Television channels have no live check; playing one is the only real answer.
    void favoriteLiveStatus.refresh(library.favorites.filter(favorite => !["iptv", "cctv"].includes(favorite.platform)));
  }
  const favoriteStatusTimer = window.setInterval(refreshVisibleFavorites, 10_000);
  document.addEventListener("visibilitychange", refreshVisibleFavorites);

  // A mouse wheel only scrolls vertically; let it move the strip too.
  strip.addEventListener("wheel", event => {
    if (strip.scrollWidth <= strip.clientWidth || Math.abs(event.deltaX) > Math.abs(event.deltaY)) return;
    const before = strip.scrollLeft;
    strip.scrollLeft += event.deltaY;
    if (strip.scrollLeft !== before) event.preventDefault();
  }, { passive: false });

  const directory = new IptvDirectory(element("panel-view-iptv"), {
    row: sourceRow,
    changed: () => {
      renderCommon();
      if (search.value.trim()) renderSearch();
      if (!currentSource) renderLobby();
    },
  });

  bindSearchField(search, searchClear, results, () => clipboardFailure, v => { clipboardFailure = v; }, renderSearch);
  bindSearchField(lobbySearch, lobbySearchClear, lobbyList, () => lobbyClipboardFailure, v => { lobbyClipboardFailure = v; }, renderLobby);
  currentSave.addEventListener("click", () => {
    if (currentSource) toggleSaved(currentItem(currentSource));
  });
  noticeUndo.addEventListener("click", () => {
    undo?.();
    hideNotice();
  });

  function bindSearchField(
    input: HTMLInputElement, clear: HTMLButtonElement, container: HTMLElement,
    _getFail: () => string, setFail: (v: string) => void, rerender: () => void,
  ): void {
    input.addEventListener("input", () => {
      setFail("");
      rerender();
    });
    input.addEventListener("paste", (event) => {
      const text = event.clipboardData?.getData("text");
      if (!text) return;
      event.preventDefault();
      insertPastedInto(input, text, setFail, rerender);
    });
    input.addEventListener("keydown", (event) => {
      if (isPrimaryShortcut(event, "v")) {
        event.preventDefault();
        void pasteInto(input, setFail, rerender);
      } else if (event.key === "Enter" && !event.isComposing) {
        event.preventDefault();
        container.querySelector<HTMLButtonElement>(".link-play, .row-play")?.click();
      }
    });
    clear.addEventListener("click", () => {
      input.value = "";
      setFail("");
      rerender();
      input.focus();
    });
  }

  /* ---------- Rows ---------- */

  function sourceRow(item: SourceItem): HTMLElement {
    const row = createSourceRow(item, { play: playItem, toggleSaved });
    updateRow(row);
    return row;
  }

  function updateRow(row: HTMLElement): void {
    const id = row.dataset.sourceId!;
    const current = id === currentSource?.id;
    updateSourceRow(row, {
      current,
      status: current ? actions.phaseLabel : "",
      group: groupOf(id),
      saved: isSaved(id),
      unavailable: unavailable(id),
      seen: seenChannels.has(id),
    });
  }

  function unavailable(id: string): string {
    return blockedSource(id)?.label ?? tvFailures.label(id);
  }

  /** Remember how television channels went, so the lists can say which ones do not play. */
  function notePlayback(state: PlaybackViewState): void {
    if (currentSource?.platform === "iptv") {
      if (state.phase === "playing") tvFailures.played(currentSource.id);
      else if (state.phase === "error") tvFailures.failed(currentSource.id, state.headline, state.detail);
    }
    renderFavorites();
  }

  /** Records that the current channel has put a picture on screen. */
  function notePicture(video: HTMLVideoElement): void {
    const id = currentSource?.id;
    if (!id?.startsWith("iptv:") || !video.videoWidth || Array.from(seenChannels)[seenChannels.size - 1] === id) return;
    seenChannels = rememberSeenChannel(window.localStorage, seenChannels, id);
    renderCommon();
    refreshRows();
  }

  function groupOf(id: string): RowGroup {
    if (id === currentSource?.id) {
      if (actions.phase === "offline") return "offline";
      if (["playing", "paused", "recovering"].includes(actions.phase)) return "live";
    }
    if (unavailable(id)) return "offline";
    return id.startsWith("iptv:") ? "live" : favoriteLiveStatus.state(id);
  }

  function refreshRows(): void {
    watchLayer.querySelectorAll<HTMLElement>(".source-row").forEach(updateRow);
    lobbyList.querySelectorAll<HTMLElement>(".source-row").forEach(updateRow);
    if (currentSource) {
      renderSaveButton(currentSave, isSaved(currentSource.id), "当前直播");
    }
  }

  function renderFavorites(): void {
    const seen = new Set<string>();
    const groups: Record<RowGroup, HTMLElement[]> = { live: [], unknown: [], offline: [] };
    for (const favorite of library.favorites) {
      const item = favoriteItem(favorite);
      const key = JSON.stringify(item);
      let cached = favoriteRows.get(favorite.id);
      if (cached?.key !== key) {
        cached = { key, row: sourceRow(item) };
        favoriteRows.set(favorite.id, cached);
      }
      seen.add(favorite.id);
      groups[groupOf(favorite.id)].push(cached.row);
    }
    for (const id of favoriteRows.keys()) if (!seen.has(id)) favoriteRows.delete(id);

    // Without a single answer the split would only be a guess, so show one plain list.
    const rooms = library.favorites.filter(favorite => favorite.platform !== "iptv");
    const known = rooms.some(favorite => groupOf(favorite.id) !== "unknown")
      || library.favorites.some(favorite => unavailable(favorite.id));
    const nodes = !library.favorites.length ? [emptyFavorites()]
      : !known ? [...library.favorites.map(favorite => favoriteRows.get(favorite.id)!.row)]
        : [
          ...section("现在能看", groups.live),
          ...section("暂时查不到状态", groups.unknown),
          ...section(library.favorites.some(favorite => unavailable(favorite.id)) ? "未开播或无法播放" : "未开播", groups.offline),
        ];
    replaceNodes(favoritesList, nodes);
    renderStrip();
    renderCommon();
    refreshRows();
    if (!currentSource) renderLobby();
  }

  /** Saved rooms as one line of faces: live first, then unknown, then offline. */
  function renderStrip(): void {
    const rooms = library.favorites.filter(favorite => favorite.platform !== "iptv");
    const order: RowGroup[] = ["live", "unknown", "offline"];
    const rows = order.flatMap(group => rooms.filter(favorite => groupOf(favorite.id) === group))
      .map(favorite => cachedRow(stripRows, favorite));
    const empty = strip.querySelector<HTMLElement>(".strip-empty") ?? message("收藏主播后，会在这里看到谁开播了。");
    empty.classList.add("strip-empty");
    replaceNodes(strip, rows.length ? rows : [empty]);
  }

  /** Saved channels, then the ones watched lately, then the usual defaults; same order as the phone. */
  function renderCommon(): void {
    const saved = library.favorites.filter(favorite => favorite.platform === "iptv").map(favoriteItem);
    const listed = new Set(saved.map(item => item.id));
    const unlisted = (item: SourceItem) => !listed.has(item.id) && Boolean(listed.add(item.id));
    const recent = directory.find([...seenChannels].reverse()).filter(unlisted).slice(0, RECENT_LIMIT);
    const usual = directory.find(USUAL_CHANNELS).filter(unlisted);
    const rows = [...saved, ...recent, ...usual].map(item => {
      const key = JSON.stringify(item);
      let cached = commonTiles.get(item.id);
      if (cached?.key !== key) {
        cached = { key, row: sourceRow(item) };
        commonTiles.set(item.id, cached);
      }
      return cached.row;
    });
    const empty = commonList.querySelector<HTMLElement>(".list-empty") ?? message(directory.notice || "看过或收藏的频道会出现在这里。");
    empty.textContent = directory.notice || "看过或收藏的频道会出现在这里。";
    empty.classList.add("list-empty");
    replaceNodes(commonList, rows.length ? rows : [empty]);
  }

  function cachedRow(cache: Map<string, { key: string; row: HTMLElement }>, favorite: FavoriteSource): HTMLElement {
    const item = favoriteItem(favorite);
    const key = JSON.stringify(item);
    let cached = cache.get(favorite.id);
    if (cached?.key !== key) {
      cached = { key, row: sourceRow(item) };
      cache.set(favorite.id, cached);
    }
    return cached.row;
  }

  function emptyFavorites(): HTMLElement {
    const existing = favoritesList.querySelector<HTMLElement>(".list-empty");
    if (existing) return existing;
    const empty = document.createElement("div");
    empty.className = "list-empty";
    empty.textContent = "收藏还是空的。粘贴直播间链接后可以直接收藏，也可以在电视里挑频道。";
    const browse = document.createElement("button");
    browse.type = "button";
    browse.className = "panel-button";
    browse.textContent = "看看电视频道";
    browse.addEventListener("click", () => actions.showChannels());
    empty.append(browse);
    return empty;
  }

  /* ---------- Search, links and lobby ---------- */

  function renderSearch(): void {
    const query = search.value.trim();
    const searching = Boolean(query || clipboardFailure);
    const started = searching && !watchLayer.classList.contains("is-searching");
    watchLayer.classList.toggle("is-searching", searching);
    results.inert = !searching;
    searchClear.hidden = !search.value;
    if (!searching) {
      results.replaceChildren();
      return;
    }
    if (started) results.scrollTop = 0;
    results.replaceChildren(...searchNodes(query, clipboardFailure, SEARCH_LIMIT, clearSearch, results));
  }

  function renderLobby(): void {
    const query = lobbySearch.value.trim();
    lobbySearchClear.hidden = !lobbySearch.value;
    if (query || lobbyClipboardFailure) {
      lobbyList.replaceChildren(...searchNodes(query, lobbyClipboardFailure, LOBBY_LIMIT, clearLobbySearch, lobbyList));
      return;
    }
    const watchable = library.favorites.filter(favorite => groupOf(favorite.id) !== "offline");
    if (watchable.length) {
      const rows = watchable.slice(0, LOBBY_LIMIT).map(favorite => sourceRow(favoriteItem(favorite)));
      lobbyList.replaceChildren(lobbyHeading("收藏里现在能看的", "全部收藏", () => actions.showFavorites()), ...rows);
      return;
    }
    directory.show();
    const channels = directory.search("").slice(0, LOBBY_LIMIT).map(sourceRow);
    const body = channels.length ? channels : directory.notice ? [message(directory.notice)] : [];
    lobbyList.replaceChildren(lobbyHeading("或者先看看电视", "全部频道", () => actions.showChannels()), ...body);
  }

  function lobbyHeading(title: string, actionLabel: string, onAction: () => void): HTMLElement {
    const head = document.createElement("div");
    head.className = "lobby-head";
    const span = document.createElement("span");
    span.textContent = title;
    const button = document.createElement("button");
    button.type = "button";
    button.textContent = actionLabel;
    button.addEventListener("click", onAction);
    head.append(span, button);
    return head;
  }

  function scheduleAnchorSearch(raw: string): void {
    const query = raw.trim();
    const isUrl = !query || normalizeLiveSource(query).ok || /:\/\/|[\w-]\.(?:com|cn|tv|net)\b/i.test(query);
    if (isUrl) {
      window.clearTimeout(anchorSearchTimer);
      anchorSearchTimer = undefined;
      anchorSearchQuery = "";
      anchorSearchHits = [];
      anchorSearchPending = false;
      return;
    }
    if (query === anchorSearchQuery && (anchorSearchPending || anchorSearchHits.length > 0)) return;
    anchorSearchQuery = query;
    anchorSearchHits = [];
    anchorSearchPending = true;
    window.clearTimeout(anchorSearchTimer);
    const seq = ++anchorSearchSeq;
    anchorSearchTimer = window.setTimeout(() => {
      anchorSearchTimer = undefined;
      void invoke<AnchorSearchHit[]>("search_anchors", { query })
        .then((hits) => {
          if (seq !== anchorSearchSeq) return;
          anchorSearchHits = Array.isArray(hits) ? hits : [];
          anchorSearchPending = false;
          if (search.value.trim() === query) renderSearch();
          if (!currentSource && lobbySearch.value.trim() === query) renderLobby();
        })
        .catch(() => {
          if (seq !== anchorSearchSeq) return;
          anchorSearchHits = [];
          anchorSearchPending = false;
          if (search.value.trim() === query) renderSearch();
          if (!currentSource && lobbySearch.value.trim() === query) renderLobby();
        });
    }, ANCHOR_SEARCH_DEBOUNCE_MS);
  }

  function searchNodes(
    query: string, failure: string, limit: number, onPlayClear: () => void, container: HTMLElement,
  ): HTMLElement[] {
    if (failure) return [message(failure)];
    const link = normalizeLiveSource(query);
    if (link.ok) {
      scheduleAnchorSearch("");
      return [linkCard(link, onPlayClear, container)];
    }
    if (/:\/\/|[\w-]\.(?:com|cn|tv|net)\b/i.test(query)) {
      scheduleAnchorSearch("");
      return [message(link.message)];
    }

    scheduleAnchorSearch(query);
    directory.show();
    const needle = query.toLocaleLowerCase();
    const favorites = library.favorites
      .filter(favorite => [favorite.anchor, favorite.title, favorite.platformLabel, favorite.roomId]
        .some(value => value.toLocaleLowerCase().includes(needle)))
      .slice(0, limit)
      .map(favoriteItem);
    const anchors = anchorSearchQuery === query
      ? anchorSearchHits
        .filter(hit => !isSaved(hit.id))
        .slice(0, limit === LOBBY_LIMIT ? 6 : 24)
        .map(anchorHitRow)
      : [];
    const channels = directory.search(query).filter(item => !isSaved(item.id));
    const nodes = [
      ...section("主播（虎牙 / Bilibili / 斗鱼）", anchors),
      ...(anchorSearchPending && anchorSearchQuery === query ? [message("正在搜索主播…")] : []),
      ...section("收藏", favorites.map(sourceRow)),
      ...section("电视", channels.slice(0, limit).map(sourceRow)),
    ];
    if (limit === SEARCH_LIMIT && channels.length > limit) {
      nodes.push(message(`还有 ${channels.length - limit} 个频道，多输入几个字可以缩小范围。`));
    }
    if (directory.notice) nodes.push(message(directory.notice));
    else if (!nodes.length) nodes.push(message(`没有找到“${query}”。换个名字试试，或直接粘贴直播间链接。`));
    return nodes;
  }

  function anchorHitRow(hit: AnchorSearchHit): HTMLElement {
    const item: SourceItem = {
      id: hit.id,
      source: hit.source,
      name: hit.name,
      tv: false,
      image: hit.avatarUrl,
      detail: [hit.platformLabel, hit.live ? "直播中" : "未开播", hit.category].filter(Boolean),
    };
    const row = createSourceRow(item, { play: playItem, toggleSaved });
    updateSourceRow(row, {
      current: hit.id === currentSource?.id,
      status: hit.id === currentSource?.id ? actions.phaseLabel : hit.live ? "直播中" : "",
      group: hit.live ? "live" : "offline",
      saved: isSaved(hit.id),
    });
    return row;
  }

  function linkCard(link: NormalizedSource, onPlayClear: () => void, container: HTMLElement): HTMLElement {
    const item = linkItem(link);
    const card = document.createElement("div");
    card.className = "link-card";
    const title = document.createElement("b");
    title.textContent = item.name;
    const play = document.createElement("button");
    play.type = "button";
    play.className = "panel-button is-primary link-play";
    play.textContent = "播放";
    play.addEventListener("click", () => {
      onPlayClear();
      playSource(link);
    });
    const save = document.createElement("button");
    save.type = "button";
    save.className = "panel-button link-save";
    const saved = isSaved(link.id);
    save.setAttribute("aria-pressed", String(saved));
    save.textContent = saved ? "已收藏" : "收藏";
    save.addEventListener("click", () => {
      toggleSaved(item);
      container.querySelector<HTMLButtonElement>(".link-save")?.focus();
    });
    card.append(title, play, save);
    return card;
  }

  function clearSearch(): void {
    search.value = "";
    clipboardFailure = "";
    renderSearch();
  }

  function clearLobbySearch(): boolean {
    if (!lobbySearch.value && !lobbyClipboardFailure) return false;
    lobbySearch.value = "";
    lobbyClipboardFailure = "";
    renderLobby();
    return true;
  }

  function insertPastedInto(
    input: HTMLInputElement, text: string, setFail: (v: string) => void, rerender: () => void,
  ): void {
    const link = normalizeLiveSource(text);
    setFail("");
    if (link.ok) input.value = link.source;
    else input.setRangeText(text.trim(), input.selectionStart ?? 0, input.selectionEnd ?? 0, "end");
    rerender();
  }

  async function pasteInto(
    input: HTMLInputElement, setFail: (v: string) => void, rerender: () => void,
  ): Promise<void> {
    try {
      insertPastedInto(input, await readText(), setFail, rerender);
    } catch {
      setFail("无法读取剪贴板，请检查系统权限后重试。");
      rerender();
    }
  }

  /* ---------- Playback ---------- */

  function playItem(item: SourceItem): void {
    const idle = ["idle", "offline", "error", "recovering"].includes(actions.phase);
    if (item.id === currentSource?.id && !idle) {
      actions.keepWatching();
      return;
    }
    const source = normalizeLiveSource(item.source);
    if (source.ok) playSource(source, false, { name: item.name, image: item.image });
  }

  function playSource(source: NormalizedSource, restoring = false, preview?: SourcePreview): void {
    currentSource = source;
    const saved = library.favorites.find(favorite => favorite.id === source.id);
    const resolvedPreview: SourcePreview | undefined = preview ?? (saved
      ? { name: saved.anchor, title: saved.title, image: saved.avatarUrl }
      : undefined);
    library = saved ? activateFavorite(library, source.id) : deactivateFavorite(library);
    persistLibrary();
    if (!restoring) writeLastPlayedSource(window.localStorage, source.source);
    actions.play(source, resolvedPreview);
    renderFavorites();
  }

  function updateMetadata(stats: PlaybackStats): void {
    const nextLibrary = updateActiveFavoriteMetadata(library, stats);
    if (nextLibrary === library) return;
    library = nextLibrary;
    persistLibrary();
    renderFavorites();
  }

  /* ---------- Favorites ---------- */

  function isSaved(id: string): boolean {
    return library.favorites.some(favorite => favorite.id === id);
  }

  function toggleSaved(item: SourceItem): void {
    const index = library.favorites.findIndex(favorite => favorite.id === item.id);
    if (index >= 0) {
      const removed = library.favorites[index];
      const next = nextFavoriteAfter(item.id);
      library = removeFavorite(library, item.id);
      commit();
      if (next !== undefined) focusFavorite(next);
      showNotice(`已取消收藏“${item.name}”`, () => {
        library = restoreFavorite(library, removed, index);
        if (currentSource?.id === removed.id) library = activateFavorite(library, removed.id, removed.lastPlayedAt);
        commit();
        focusFavorite(removed.id);
      });
      return;
    }

    const source = normalizeLiveSource(item.source);
    if (!source.ok) return;
    library = addFavoriteSource(library, source);
    if (!isSaved(source.id)) {
      showNotice(`收藏最多 ${MAX_FAVORITES} 个，先取消一些再收藏。`);
      return;
    }
    if (item.name && (item.tv || item.image)) {
      library = { ...library, favorites: library.favorites.map(favorite => favorite.id === source.id
        ? { ...favorite, anchor: item.name, title: favorite.title || item.name, avatarUrl: item.image || favorite.avatarUrl } : favorite) };
    }
    if (currentSource?.id === source.id) {
      library = activateFavorite(library, source.id);
      if (actions.stats?.active) library = updateActiveFavoriteMetadata(library, actions.stats);
    }
    commit();
    refreshVisibleFavorites();
    showNotice(`已收藏“${item.name}”`);
  }

  function commit(): void {
    persistLibrary();
    renderFavorites();
    if (search.value.trim()) {
      // Rows keep their place while searching; only the link card has its own label.
      const link = normalizeLiveSource(search.value);
      if (link.ok) results.replaceChildren(linkCard(link, clearSearch, results));
    }
    if (!currentSource && lobbySearch.value.trim()) {
      const link = normalizeLiveSource(lobbySearch.value);
      if (link.ok) lobbyList.replaceChildren(linkCard(link, clearLobbySearch, lobbyList));
    }
  }

  /** Only relevant when the bookmark was pressed inside the favorites list itself. */
  function nextFavoriteAfter(id: string): string | undefined {
    const row = favoriteRows.get(id)?.row;
    if (!row?.contains(document.activeElement)) return undefined;
    const rows = [...favoritesList.querySelectorAll<HTMLElement>(".source-row")];
    const position = rows.indexOf(row);
    return (rows[position + 1] ?? rows[position - 1])?.dataset.sourceId ?? "";
  }

  function focusFavorite(id: string): void {
    if (watchLayer.classList.contains("is-searching") || favoritesList.inert) return;
    const target = favoriteRows.get(id)?.row.querySelector<HTMLElement>(".row-save")
      ?? favoritesList.querySelector<HTMLElement>("button");
    target?.focus({ preventScroll: true });
  }

  function persistLibrary(): void {
    writeSourceLibrary(window.localStorage, library);
  }

  function showNotice(text: string, onUndo?: () => void): void {
    window.clearTimeout(noticeTimer);
    undo = onUndo;
    noticeText.textContent = text;
    // Saving from the title or lobby must be confirmed where it happened.
    const home = !watchLayer.closest("[inert]") ? watchLayer : actions.phase === "idle" ? app : hud;
    if (notice.parentElement !== home) home.append(notice);
    noticeUndo.hidden = !onUndo;
    notice.inert = false;
    notice.classList.add("is-visible");
    const expire = (): void => {
      // Never pull the button away from someone who is about to press it.
      if (notice.matches(":hover") || notice.contains(document.activeElement)) {
        noticeTimer = window.setTimeout(expire, 1_000);
      } else hideNotice();
    };
    noticeTimer = window.setTimeout(expire, NOTICE_MS);
  }

  function hideNotice(): void {
    window.clearTimeout(noticeTimer);
    undo = undefined;
    notice.classList.remove("is-visible");
    notice.inert = true;
  }

  function currentItem(source: NormalizedSource): SourceItem {
    const stats = actions.stats;
    const item = linkItem(source);
    return stats?.active && stats.anchor ? { ...item, name: stats.anchor, image: stats.avatarUrl } : item;
  }

  function restore(): boolean {
    const saved = readLastPlayedSource(window.localStorage, library);
    if (saved) playSource(saved, true);
    else {
      persistLibrary();
      renderFavorites();
    }
    refreshVisibleFavorites();
    return Boolean(saved);
  }

  return {
    restore, updateMetadata, notePicture, notePlayback, clearSearch, clearLobbySearch,
    focusLobbySearch() { lobbySearch.focus({ preventScroll: true }); lobbySearch.select(); },
    get current() { return currentSource; },
    get hasFavorites() { return library.favorites.length > 0; },
    showChannels: () => directory.show(),
    chooseRegion: (region: string) => directory.choose(region),
    refreshFavorites: refreshVisibleFavorites,
    dispose() {
      document.removeEventListener("visibilitychange", refreshVisibleFavorites);
      window.clearInterval(favoriteStatusTimer);
      window.clearTimeout(noticeTimer);
      window.clearTimeout(anchorSearchTimer);
    },
  };
}

function favoriteItem(favorite: FavoriteSource): SourceItem {
  const tv = favorite.platform === "iptv";
  const name = favorite.anchor || `${favorite.platformLabel} ${favorite.roomId}`;
  const title = favorite.title === name ? "" : favorite.title;
  return {
    id: favorite.id, source: favorite.source, name, tv, image: favorite.avatarUrl,
    detail: [tv ? "电视频道" : favorite.platformLabel, title].filter(Boolean),
  };
}

function linkItem(link: NormalizedSource): SourceItem {
  const tv = link.platform === "iptv";
  return {
    id: link.id, source: link.source, tv, image: "", detail: [],
    name: tv ? link.roomId : `${link.platformLabel} ${link.roomId}`,
  };
}

function section(title: string, rows: HTMLElement[]): HTMLElement[] {
  if (!rows.length) return [];
  const heading = document.createElement("h3");
  heading.className = "list-heading";
  heading.textContent = title;
  return [heading, ...rows];
}

function message(text: string): HTMLElement {
  const node = document.createElement("p");
  node.className = "list-message";
  node.textContent = text;
  return node;
}

/** Swaps list contents only when they differ, so focus and scrolling survive status updates. */
function replaceNodes(list: HTMLElement, nodes: HTMLElement[]): void {
  const same = (a: Element | undefined, b: HTMLElement) => a === b
    || (a?.className === "list-heading" && b.className === "list-heading" && a.textContent === b.textContent);
  if (list.children.length === nodes.length && nodes.every((node, i) => same(list.children[i], node))) return;
  const focused = list.contains(document.activeElement) ? document.activeElement as HTMLElement : null;
  const top = list.scrollTop;
  list.replaceChildren(...nodes);
  list.scrollTop = top;
  if (focused?.isConnected) focused.focus({ preventScroll: true });
}
