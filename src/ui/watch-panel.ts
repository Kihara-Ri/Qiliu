import { animatePanelDetails } from "../panel-motion";
import { element, isPrimaryShortcut } from "./dom";

type ListName = "favorites" | "iptv";

const PIN_STORAGE_KEY = "qiliu.panel-pinned.v1";

interface PanelActions {
  hasSource(): boolean;
  closeSelectors(): void;
  clearSearch(): void;
  focusLobbySearch(): void;
  showChannels(): void;
  refreshFavorites(): void;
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
  const tabs = Array.from(settingsPanel.querySelectorAll<HTMLButtonElement>("[data-panel-list]"));
  // Small screens need the picture back after choosing; elsewhere people flip through channels.
  const compact = window.matchMedia("(max-width: 760px), (max-height: 540px)");
  const pinnable = window.matchMedia("(min-width: 960px) and (min-height: 541px)");
  let open = false;
  let preferencesOpen = false;
  let activeList: ListName = "favorites";
  let focusTimer: number | undefined;

  settingsPanel.inert = true;
  settingsBackdrop.inert = true;
  showList("favorites");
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
  tabs.forEach((tab, index) => {
    tab.addEventListener("click", () => showList(listOf(tab)));
    tab.addEventListener("keydown", (event) => {
      if (!["ArrowLeft", "ArrowRight"].includes(event.key)) return;
      event.preventDefault();
      const step = event.key === "ArrowRight" ? 1 : -1;
      showList(listOf(tabs[(index + step + tabs.length) % tabs.length]), true);
    });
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
      actions.closeSelectors();
    } else {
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

  function showList(list: ListName, focusTab = false): void {
    activeList = list;
    settingsPanel.dataset.list = list;
    for (const tab of tabs) {
      const active = listOf(tab) === list;
      tab.setAttribute("aria-selected", String(active));
      tab.tabIndex = active ? 0 : -1;
      element(tab.getAttribute("aria-controls")!).inert = !active;
      if (active && focusTab) tab.focus();
    }
    if (open) loadActiveList();
  }

  function loadActiveList(): void {
    if (activeList === "iptv") actions.showChannels();
    else actions.refreshFavorites();
  }

  function listOf(tab: HTMLElement): ListName {
    return tab.dataset.panelList as ListName;
  }

  function openList(list: ListName): void {
    actions.clearSearch();
    if (preferencesOpen) setPreferencesOpen(false);
    setSettingsOpen(true);
    showList(list);
  }

  return {
    listTrigger, settingsTrigger, settingsPanel, settingsModal, setSettingsOpen, setPreferencesOpen, showList, openList,
    get open() { return open; },
    get preferencesOpen() { return preferencesOpen; },
    /** After choosing something to watch. */
    afterPlay(): void {
      if (compact.matches || coarsePointer.matches) setSettingsOpen(false);
    },
    /** Escape undoes one step at a time: settings modal, then search, then the list panel. */
    back(): void {
      if (preferencesOpen) setPreferencesOpen(false);
      else if (watchLayer.classList.contains("is-searching")) actions.clearSearch();
      else setSettingsOpen(false);
    },
  };
}
