import "./styles.css";
import "./iptv.css";
import "./watch-panel.css";
import "./picker.css";
import "./hud.css";
import "./danmaku.css";
import { disposeAppUpdates, initAppUpdates } from "./app-updates";
import { setupFloatingControls } from "./floating-controls";
import { PlaybackSupervisor } from "./playback-supervisor";
import type { NormalizedSource } from "./source-library";
import { setupBilibiliAccount } from "./ui/bilibili-account";
import { hasDanmaku, setupDanmaku } from "./ui/danmaku";
import { element } from "./ui/dom";
import { setupHud } from "./ui/hud";
import { createPlaybackView, type SourcePreview } from "./ui/playback-view";
import { setupPreferences } from "./ui/preferences";
import { setupSources } from "./ui/sources";
import { setupVolume } from "./ui/volume";
import { setupWatchPanel } from "./ui/watch-panel";
import { setupWindowControls } from "./ui/window-controls";
import { setupPlayerWindowRatio } from "./ui/player-window-ratio";

const app = element<HTMLElement>("app");
const video = element<HTMLVideoElement>("live-video");
const coarsePointer = window.matchMedia("(pointer: coarse)");

const view = createPlaybackView(app, video, {
  setPaused: paused => supervisor.setPaused(paused),
  selectQuality: quality => supervisor.selectQuality(quality),
  selectLine: index => supervisor.selectLine(index),
  inspect: active => supervisor.setStatsInspectionActive(active),
  retry: () => { if (sources.current) supervisor.start(sources.current.source); },
  browse: () => panel.openList("favorites"),
});
const sources = setupSources({
  get stats() { return view.stats; },
  get phase() { return view.phase; },
  get phaseLabel() { return view.phaseLabel; },
  play: playSource,
  keepWatching() {
    if (view.phase === "paused") void supervisor.setPaused(false);
    panel.afterPlay();
  },
  showFavorites: () => panel.openList("favorites"),
  showChannels: () => panel.openList("iptv"),
});
const account = setupBilibiliAccount({
  activeRoom: () => sources.current?.platform === "bilibili" ? sources.current.source : null,
  restart: source => supervisor.start(source),
});

const supervisor = new PlaybackSupervisor(video, state => {
  view.renderPlaybackState(state, sources.current);
  if (state.phase === "playing") {
    sources.notePicture(video);
    danmaku.watch(sources.current && hasDanmaku(sources.current.platform) ? sources.current.source : null);
  } else if (state.phase === "offline") danmaku.watch(null);
  sources.notePlayback(state);
}, stats => {
  view.renderPlaybackStats(stats, sources.current);
  if (!stats.active) return;
  if (stats.platform === "bilibili") account.onQuality(stats.qualityLabel);
  sources.updateMetadata(stats);
});

const danmaku = setupDanmaku(app, video, { closeList: () => panel.setSettingsOpen(false) });
const volume = setupVolume(app, video, supervisor, () => controls.wake());
// "playing" can arrive before the first frame has a size.
video.addEventListener("resize", () => sources.notePicture(video));
const panel = setupWatchPanel(app, coarsePointer, {
  hasSource: () => Boolean(sources.current),
  closeSelectors: view.closeSelectors,
  closeDanmaku: danmaku.close,
  clearSearch: sources.clearSearch,
  focusLobbySearch: sources.focusLobbySearch,
  showChannels: sources.showChannels,
  chooseRegion: sources.chooseRegion,
  refreshFavorites: sources.refreshFavorites,
  togglePause: () => { void supervisor.togglePause(); },
});
const playerRatio = setupPlayerWindowRatio(video, /Macintosh/u.test(navigator.userAgent) && !coarsePointer.matches && navigator.maxTouchPoints <= 1);
setupWindowControls(app, coarsePointer, {
  restoreWindowedRatio: () => {
    playerRatio.restoreWindowedRatio();
    danmaku.fitWindow();
  },
  get open() { return panel.open; },
  get preferencesOpen() { return panel.preferencesOpen; },
  setSettingsOpen: panel.setSettingsOpen,
  setPreferencesOpen: panel.setPreferencesOpen,
  closeSelectors: view.closeSelectors,
  back: panel.back,
  toggleDanmaku: danmaku.toggle,
  closeDanmaku: danmaku.close,
  clearLobby: sources.clearLobbySearch,
  togglePause: () => supervisor.togglePause(),
  toggleMute: volume.toggleMute,
  nudgeVolume: volume.nudgeVolume,
});
setupPreferences(app, panel.settingsPanel, panel.settingsModal);
const hud = setupHud(app, video, {
  get panelOpen() { return panel.open; },
  get watching() { return view.phase === "playing" || view.phase === "replay"; },
  get selecting() { return view.selecting; },
  sleep: () => controls.sleep(),
});
const controls = setupFloatingControls(app, panel.settingsTrigger, () => panel.setPreferencesOpen(false), hud.held);
initAppUpdates();

function playSource(source: NormalizedSource, preview?: SourcePreview): void {
  account.onSourceChange();
  danmaku.watch(null);
  view.startSource(source, preview);
  panel.afterPlay();
  supervisor.start(source.source);
}

void account.refresh();
if (!sources.restore()) {
  view.renderPlaybackState({
    phase: "idle",
    headline: "等待直播源",
    detail: "粘贴直播间链接，或浏览电视频道",
    mutedByPolicy: false,
  }, null);
  if (!coarsePointer.matches) window.setTimeout(() => sources.focusLobbySearch(), 180);
}

window.addEventListener("beforeunload", () => {
  playerRatio.dispose();
  sources.dispose();
  account.dispose();
  danmaku.dispose();
  disposeAppUpdates();
  supervisor.destroy();
});
