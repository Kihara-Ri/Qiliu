import { animatePanelDetails } from "../panel-motion";
import { element, isPrimaryShortcut } from "./dom";

/** The home page, the full saved list, or the whole channel directory. */
type ListName = "home" | "favorites" | "iptv";

const PIN_STORAGE_KEY = "qiliu.panel-pinned.v1";

interface PanelActions {
  hasSource(): boolean;
  closeSelectors(): void;
  closeDanmaku(): void;
  clearSearch(): void;
  focusLobbySearch(): void;
  showChannels(): void;
  refreshFavorites(): void;
  togglePause(): void;
  chooseRegion(region: string): void;
}

export function setupWatchPanel(app: HTMLElement, coarsePointer: MediaQueryList, actions: PanelActions) {
  const listTrigger = element<HTMLButtonElement>("list-trigger");
  const settingsTrigger = element<HTMLButtonElement>("settings-trigger");
  const settingsPanel = element<HTMLElement>("settings-panel");
  const settingsBackdrop = element<HTMLElement>("settings-modal-backdrop");
  const settingsModal = element<HTMLElement>("settings-modal");
  const watchLayer = element<HTMLElement>("panel-watch");
  const closePreferences = element<HTMLButtonElement>("close-preferences");
  const search = element<HTMLInputElement>("panel-search");
  const pin = element<HTMLButtonElement>("panel-pin");
  const home = element<HTMLElement>("panel-view-home");
  const favoritesView = element<HTMLElement>("panel-view-favorites");
  const allFavorites = element<HTMLButtonElement>("favorites-all");
  const back = element<HTMLButtonElement>("favorites-back");
  const directoryView = element<HTMLElement>("panel-view-iptv");
  const allChannels = element<HTMLButtonElement>("tv-all");
  const directoryBack = element<HTMLButtonElement>("iptv-back");
  const expand = element<HTMLButtonElement>("panel-expand");
  const miniBar = element<HTMLElement>("mini-bar");
  const miniTitle = element<HTMLElement>("mini-title");
  const miniState = element<HTMLElement>("mini-state");
  const video = element<HTMLVideoElement>("live-video");
  const miniPlay = element<HTMLButtonElement>("mini-play");
  // Small screens need the picture back after choosing; elsewhere people flip through channels.
  const compact = window.matchMedia("(max-width: 760px), (max-height: 540px)");
  const pinnable = window.matchMedia("(min-width: 960px) and (min-height: 541px)");
  let open = false;
  let preferencesOpen = false;
  let activeList: ListName = "home";
  let expanded = false;
  let focusTimer: number | undefined;

  settingsPanel.inert = true;
  settingsBackdrop.inert = true;
  showList("home");
  setPinned(localStorage.getItem(PIN_STORAGE_KEY) === "true");
  animatePanelDetails(settingsModal);

  listTrigger.addEventListener("click", () => setSettingsOpen(!open));
  settingsTrigger.addEventListener("click", () => setPreferencesOpen(!preferencesOpen));
  closePreferences.addEventListener("click", () => setPreferencesOpen(false));
  settingsBackdrop.addEventListener("click", (event) => {
    if (event.target === settingsBackdrop) setPreferencesOpen(false);
  });
  pin.addEventListener("click", () => {
    const pinned = !app.classList.contains("panel-pinned");
    setPinned(pinned);
    localStorage.setItem(PIN_STORAGE_KEY, String(pinned));
  });
  allFavorites.addEventListener("click", () => {
    showList("favorites");
    back.focus({ preventScroll: true });
  });
  back.addEventListener("click", () => {
    showList("home");
    allFavorites.focus({ preventScroll: true });
  });
  /** "" lists every region. */
  function showRegion(region: string): void {
    actions.chooseRegion(region);
    showList("iptv");
    directoryBack.focus({ preventScroll: true });
  }
  allChannels.addEventListener("click", () => showRegion(""));
  for (const tag of settingsPanel.querySelectorAll<HTMLButtonElement>("[data-region]")) {
    tag.addEventListener("click", () => showRegion(tag.dataset.region!));
  }
  directoryBack.addEventListener("click", () => {
    showList("home");
    allChannels.focus({ preventScroll: true });
  });
  expand.addEventListener("click", () => setExpanded(!expanded));
  element("mini-restore").addEventListener("click", () => setExpanded(false));
  miniPlay.addEventListener("click", () => actions.togglePause());
  // The bar repeats what the title over the picture says; follow it rather than keep a second copy of the state.
  new MutationObserver(describeMini).observe(element("now-title"), { subtree: true, childList: true, characterData: true, attributes: true });
  for (const type of ["play", "pause"]) video.addEventListener(type, describeMini);
  document.addEventListener("keydown", (event) => {
    if (event.key.toLowerCase() !== "e" || event.metaKey || event.ctrlKey || event.altKey || event.repeat) return;
    if (preferencesOpen || !open || (event.target instanceof Element && event.target.closest("input, textarea, select"))) return;
    event.preventDefault();
    setExpanded(!expanded);
  });
  app.addEventListener("click", (event) => {
    if (!open || isPinned() || !(event.target instanceof Element)) return;
    if (event.target.closest(".live-video") || event.target.matches(".lobby, .playback-notice")) {
      setSettingsOpen(false);
    }
  });
  document.addEventListener("keydown", (event) => {
    // Cmd/Ctrl+L: jump to the search field, like a browser address bar.
    if (!isPrimaryShortcut(event, "l")) return;
    event.preventDefault();
    if (preferencesOpen) setPreferencesOpen(false);
    if (!actions.hasSource() && !open) {
      actions.focusLobbySearch();
      return;
    }
    setSettingsOpen(true);
    window.clearTimeout(focusTimer);
    search.focus({ preventScroll: true });
    search.select();
  });

  function setSettingsOpen(next: boolean): void {
    if (next === open) return;
    open = next;
    window.clearTimeout(focusTimer);
    // Move focus out first: an inert panel drops it to the page.
    if (!open && settingsPanel.contains(document.activeElement)) listTrigger.focus();
    settingsPanel.setAttribute("aria-hidden", String(!open));
    settingsPanel.inert = !open;
    listTrigger.setAttribute("aria-expanded", String(open));
    listTrigger.setAttribute("aria-label", open ? "关闭选台列表" : "打开选台列表");
    if (!open) {
      setExpanded(false);
      actions.closeSelectors();
    } else {
      actions.closeDanmaku();
      loadActiveList();
      if (!coarsePointer.matches && !actions.hasSource()) {
        focusTimer = window.setTimeout(() => {
          if (!settingsPanel.contains(document.activeElement)) search.focus({ preventScroll: true });
        }, 180);
      }
    }
    app.classList.toggle("settings-open", open);
  }

  function setPreferencesOpen(next: boolean): void {
    if (next === preferencesOpen) return;
    preferencesOpen = next;
    actions.closeSelectors();
    if (!preferencesOpen && settingsBackdrop.contains(document.activeElement)) settingsTrigger.focus();
    settingsBackdrop.setAttribute("aria-hidden", String(!preferencesOpen));
    settingsBackdrop.inert = !preferencesOpen;
    settingsTrigger.setAttribute("aria-expanded", String(preferencesOpen));
    settingsTrigger.setAttribute("aria-label", preferencesOpen ? "关闭设置" : "打开设置");
    app.classList.toggle("preferences-open", preferencesOpen);
    if (preferencesOpen) closePreferences.focus({ preventScroll: true });
  }

  function setPinned(pinned: boolean): void {
    app.classList.toggle("panel-pinned", pinned);
    pin.setAttribute("aria-pressed", String(pinned));
    pin.title = pinned ? "取消固定，面板浮在画面上" : "固定面板，画面让到左边";
    pin.querySelector("i")!.className = `bi ${pinned ? "bi-pin-angle-fill" : "bi-pin-angle"}`;
  }

  function isPinned(): boolean {
    return pinnable.matches && app.classList.contains("panel-pinned");
  }

  /** The panel takes the whole window and the picture shrinks into the bar above it. */
  function setExpanded(next: boolean): void {
    if (next === expanded || (next && compact.matches)) return;
    expanded = next;
    actions.closeSelectors();
    if (!expanded && miniBar.contains(document.activeElement)) expand.focus({ preventScroll: true });
    miniBar.inert = !expanded;
    expand.setAttribute("aria-pressed", String(expanded));
    expand.setAttribute("aria-label", expanded ? "收起选台页" : "展开选台页");
    expand.title = expanded ? "收起选台页 (E)" : "展开选台页 (E)";
    app.classList.toggle("panel-expanded", expanded);
    if (expanded) describeMini();
  }

  function describeMini(): void {
    const playing = actions.hasSource();
    miniTitle.textContent = playing ? element("current-room-title").textContent : "未在播放";
    miniState.textContent = playing ? element("current-room-state").textContent : "";
    miniPlay.hidden = !playing;
    miniPlay.querySelector("i")!.className = `bi ${video.paused ? "bi-play-fill" : "bi-pause-fill"}`;
  }

  function showList(list: ListName): void {
    activeList = list;
    settingsPanel.dataset.list = list;
    home.inert = list !== "home";
    favoritesView.inert = list !== "favorites";
    directoryView.inert = list !== "iptv";
    if (open) loadActiveList();
  }

  function loadActiveList(): void {
    if (activeList !== "favorites") actions.showChannels();
    actions.refreshFavorites();
  }

  function openList(list: ListName): void {
    actions.clearSearch();
    if (preferencesOpen) setPreferencesOpen(false);
    setSettingsOpen(true);
    showList(list);
  }

  return {
    listTrigger, settingsTrigger, settingsPanel, settingsModal, setSettingsOpen, setPreferencesOpen, openList,
    get open() { return open; },
    get preferencesOpen() { return preferencesOpen; },
    /** After choosing something to watch. */
    afterPlay(): void {
      setExpanded(false);
      if (compact.matches || coarsePointer.matches) setSettingsOpen(false);
    },
    /** Escape undoes one step at a time: settings, search, the full favorites list, the expanded page, the panel. */
    back(): void {
      if (preferencesOpen) setPreferencesOpen(false);
      else if (watchLayer.classList.contains("is-searching")) actions.clearSearch();
      else if (activeList !== "home") showList("home");
      else if (expanded) setExpanded(false);
      else setSettingsOpen(false);
    },
  };
}
