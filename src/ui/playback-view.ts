import { LiveMediaSession } from "../live-media-session";
import type { PlaybackPhase, PlaybackStats, PlaybackViewState } from "../playback-supervisor";
import type { NormalizedSource } from "../source-library";
import { blockedSource } from "../source-availability";
import { StreamSelect } from "../stream-select";
import { element } from "./dom";

const phaseLabels: Record<PlaybackPhase, string> = {
  idle: "待播放", resolving: "正在解析", connecting: "正在连接", playing: "正在看",
  replay: "正在看回放", recovering: "正在重连", paused: "已暂停", offline: "未开播", error: "连接失败",
};

export interface SourcePreview {
  name?: string;
  title?: string;
  image?: string;
}

interface PlaybackActions {
  setPaused(paused: boolean): Promise<void>;
  selectQuality(value: number): void;
  selectLine(index: number): void;
  inspect(active: boolean): void;
  retry(): void;
  browse(): void;
}

export function createPlaybackView(app: HTMLElement, video: HTMLVideoElement, actions: PlaybackActions) {
  const nowTitle = element<HTMLElement>("now-title");
  const currentRoomFace = element<HTMLElement>("current-room-face");
  const playToggle = element<HTMLButtonElement>("play-toggle");
  const statsToggle = element<HTMLButtonElement>("stats-toggle");
  const statsCard = element<HTMLElement>("stats-card");
  const currentRoomState = element<HTMLOutputElement>("current-room-state");
  const currentRoomTitle = element<HTMLElement>("current-room-title");
  const currentRoomAnchor = element<HTMLElement>("current-room-anchor");
  const qualitySelect = new StreamSelect(element<HTMLButtonElement>("quality-select"), { hoverOpen: true, placement: "top", minWidth: 84 });
  const lineSelect = new StreamSelect(element<HTMLButtonElement>("line-select"), { hoverOpen: true, placement: "top", minWidth: 84 });
  const streamSwitchStatus = element<HTMLOutputElement>("stream-switch-status");
  const lobby = element<HTMLElement>("lobby");
  const playbackNotice = element<HTMLElement>("playback-notice");
  const noticeFace = element<HTMLElement>("notice-face");
  const noticeTitle = element<HTMLElement>("notice-title");
  const noticeDetail = element<HTMLElement>("notice-detail");
  const noticeRetry = element<HTMLButtonElement>("notice-retry");
  const noticeOther = element<HTMLButtonElement>("notice-other");
  const recoverStrip = element<HTMLElement>("recover-strip");
  const recoverText = element<HTMLElement>("recover-text");
  const recoverRetry = element<HTMLButtonElement>("recover-retry");
  const soundUnlock = element<HTMLButtonElement>("sound-unlock");
  const streamInspector = element<HTMLElement>("stream-inspector");
  const monitorHeading = element<HTMLElement>("monitor-heading");
  const monitorStatus = element<HTMLOutputElement>("monitor-status");
  const statQuality = element<HTMLElement>("stat-quality");
  const statNominalBitrate = element<HTMLElement>("stat-nominal-bitrate");
  const statLiveBitrate = element<HTMLElement>("stat-live-bitrate");
  const statResolution = element<HTMLElement>("stat-resolution");
  const statFrameRate = element<HTMLElement>("stat-frame-rate");
  const statBuffer = element<HTMLElement>("stat-buffer");
  const statDroppedFrames = element<HTMLElement>("stat-dropped-frames");
  const statLine = element<HTMLElement>("stat-line");
  const statConnectionHealth = element<HTMLElement>("stat-connection-health");
  let currentPhase: PlaybackPhase = "idle";
  let blocked = false;
  let statsOpen = false;
  let latestPlaybackStats: PlaybackStats | null = null;
  let sourcePreview: SourcePreview | null = null;
  let currentFaceKey = "";
  let noticeFaceKey = "";
  const mediaSession = new LiveMediaSession(
    () => { void actions.setPaused(false); },
    () => { void actions.setPaused(true); },
  );
  qualitySelect.addEventListener("change", () => {
    qualitySelect.disabled = true;
    lineSelect.disabled = true;
    streamSwitchStatus.textContent = "正在切换画质…";
    actions.selectQuality(Number(qualitySelect.value));
  });
  lineSelect.addEventListener("change", () => {
    qualitySelect.disabled = true;
    lineSelect.disabled = true;
    streamSwitchStatus.textContent = "正在切换线路…";
    actions.selectLine(Number(lineSelect.value));
  });

  playToggle.addEventListener("click", () => void actions.setPaused(currentPhase !== "paused"));
  noticeRetry.addEventListener("click", () => actions.retry());
  recoverRetry.addEventListener("click", () => actions.retry());
  noticeOther.addEventListener("click", () => actions.browse());
  statsToggle.addEventListener("click", () => {
    statsOpen = !statsOpen;
    statsToggle.setAttribute("aria-expanded", String(statsOpen));
    renderStatsCard();
    actions.inspect(statsOpen);
  });

  function renderControls(): void {
    const paused = currentPhase === "paused";
    const label = paused ? "继续播放" : "暂停";
    // While buffering there is still a picture to pause; before the first frame there is not.
    playToggle.disabled = !(["playing", "replay", "paused"].includes(currentPhase)
      || currentPhase === "connecting" && video.readyState >= HTMLMediaElement.HAVE_CURRENT_DATA);
    playToggle.setAttribute("aria-label", label);
    playToggle.title = label;
    playToggle.querySelector("i")!.className = `bi ${paused ? "bi-play-fill" : "bi-pause-fill"}`;
    renderStatsCard();
  }

  function renderStatsCard(): void {
    const visible = statsOpen && currentPhase !== "idle" && currentPhase !== "offline";
    statsCard.classList.toggle("is-open", visible);
    statsCard.setAttribute("aria-hidden", String(!visible));
  }

  function syncMediaSession(): void {
    const stats = latestPlaybackStats;
    const active = stats && (stats.live || stats.replay);
    mediaSession.update(active ? stats : null,
      !active ? "none" : currentPhase === "paused" ? "paused" : "playing");
  }

  function renderPlaybackState(state: PlaybackViewState, currentSource: NormalizedSource | null): void {
    currentPhase = state.phase;
    blocked = state.blocked === true;
    updateRoomState();
    syncMediaSession();
    app.dataset.phase = state.phase;
    renderControls();
    soundUnlock.hidden = !state.mutedByPolicy;
    const isIdle = state.phase === "idle";
    lobby.hidden = !isIdle;
    lobby.inert = !isIdle;
    if (currentSource && ["resolving", "connecting", "recovering"].includes(state.phase)) {
      nowTitle.hidden = false;
      qualitySelect.disabled = true;
      lineSelect.disabled = true;
    }
    const hasPicture = video.readyState >= HTMLMediaElement.HAVE_CURRENT_DATA;
    const showStrip = state.phase === "recovering" && hasPicture;
    const showNotice = ["resolving", "connecting", "offline", "error"].includes(state.phase)
      || (state.phase === "recovering" && !hasPicture);
    recoverStrip.hidden = !showStrip;
    if (showStrip) renderSegments(recoverText, humanizeNoticeParts(splitDots(state.detail || state.headline)));
    playbackNotice.hidden = !showNotice;
    playbackNotice.dataset.phase = state.phase;
    if (showNotice) {
      // 还没有画面时整块盖住；播放中途缓冲仍透出当前画面。
      playbackNotice.classList.toggle("is-cover", !hasPicture);
      noticeTitle.textContent = state.headline;
      // 只翻译失败原因；连接中的副标题是频道名，不含中文也不是报错。
      const parts = splitDots(state.detail);
      renderNoticeDetail(noticeDetail, ["recovering", "error"].includes(state.phase) ? humanizeNoticeParts(parts) : parts);
      noticeRetry.hidden = state.blocked === true || !["error", "recovering"].includes(state.phase);
      noticeOther.hidden = !["offline", "error", "recovering"].includes(state.phase);
    }
  }

  function renderPlaybackStats(stats: PlaybackStats, currentSource: NormalizedSource | null): void {
    latestPlaybackStats = stats.active ? stats : null;
    syncMediaSession();
    streamInspector.hidden = !stats.active;
    monitorHeading.dataset.state = stats.active && (stats.live || stats.replay) ? "active" : "idle";
    monitorStatus.textContent = currentPhase === "error" ? "播放失败" : stats.connecting ? "正在切换 / 连接…" : stats.active
      ? stats.live
        ? "直播接收正常"
        : stats.replay
          ? "回放接收正常"
          : "等待开播"
      : "等待播放";
    if (!stats.active) {
      for (const field of [statQuality, statNominalBitrate, statLiveBitrate, statResolution,
        statFrameRate, statBuffer, statDroppedFrames, statLine, statConnectionHealth]) {
        field.textContent = stats.connecting ? "切换中…" : "—";
      }
      if (currentSource) renderCurrentRoomPending(currentSource);
      return;
    }

    renderCurrentRoomStats(stats);

    const playing = stats.live || stats.replay;

    statQuality.textContent =
      stats.qualityLabel || (stats.replay ? "回放" : stats.live ? "原画" : "待开播");
    statNominalBitrate.textContent = formatBitrate(stats.nominalBitrateKbps);
    statLiveBitrate.textContent = playing
      ? stats.measuredBitrateKbps === null
        ? "采集中"
        : formatBitrate(stats.measuredBitrateKbps)
      : "—";
    statResolution.textContent = stats.resolution || (playing ? "采集中" : "—");
    statFrameRate.textContent =
      stats.frameRate === null ? (playing ? "采集中" : "—") : `${stats.frameRate.toFixed(1)} fps`;
    statBuffer.textContent =
      stats.bufferedSeconds === null
        ? playing
          ? "采集中"
          : "—"
        : `${stats.bufferedSeconds.toFixed(1)} 秒`;
    if (playing) renderStatParts(statDroppedFrames, formatDroppedFrames(stats.droppedFrames, stats.totalFrames));
    else statDroppedFrames.textContent = "—";
    renderStatParts(statLine, stats.lineLabel ? splitDots(stats.lineLabel) : ["—"]);
    renderStatParts(statConnectionHealth, stats.connectionHealth ? splitDots(stats.connectionHealth) : ["—"]);
  }

  /** A newly chosen source: nothing from the previous one may stay selectable. */
  function startSource(source: NormalizedSource, preview?: SourcePreview): void {
    sourcePreview = preview ?? null;
    qualitySelect.update([], 0);
    lineSelect.update([], 0);
    renderCurrentRoomPending(source);
  }

  function renderCurrentRoomPending(source: NormalizedSource): void {
    latestPlaybackStats = null;
    nowTitle.hidden = false;
    updateRoomState();
    const tv = source.platform === "iptv";
    const name = sourcePreview?.name || (tv ? source.roomId : "");
    const title = sourcePreview?.title || name || `${source.platformLabel} 直播间 ${source.roomId}`;
    currentRoomTitle.textContent = title;
    renderSegments(currentRoomAnchor, name
      ? [name, source.platformLabel]
      : [blockedSource(source.source) ? source.platformLabel : "正在读取标题与主播信息"]);
    renderRoomFaces(sourcePreview?.image ?? "", name || title, tv);
    qualitySelect.disabled = true;
    lineSelect.disabled = true;
    streamSwitchStatus.textContent = "";
  }

  function renderCurrentRoomStats(stats: PlaybackStats): void {
    nowTitle.hidden = false;
    updateRoomState();
    const tv = stats.platform === "iptv";
    const title = stats.title || sourcePreview?.title || `${stats.platformLabel} 直播间 ${stats.roomId}`;
    const anchor = stats.anchor || sourcePreview?.name || "";
    currentRoomTitle.textContent = title;
    renderSegments(currentRoomAnchor, anchor
      ? [anchor, stats.platformLabel]
      : [stats.platformLabel, stats.roomId]);
    renderRoomFaces(stats.avatarUrl || sourcePreview?.image || "", anchor || title, tv);

    qualitySelect.update(
      stats.qualityOptions.map((option) => ({ value: option.value, ...formatQualityOption(option.label) })),
      stats.selectedQualityValue,
    );
    lineSelect.update(
      stats.lineOptions.length > 1
        ? stats.lineOptions.map((option, idx) => ({ value: option.index, ...formatLineOption(option.label, idx) }))
        : [],
      stats.selectedLineIndex,
    );
    const selectable = stats.live && !stats.replay && !stats.connecting;
    qualitySelect.disabled = !selectable || stats.qualityOptions.length <= 1;
    lineSelect.disabled = !selectable || stats.lineOptions.length <= 1;
    streamSwitchStatus.textContent = stats.connecting ? "正在连接所选画质与线路…" : selectable
      ? ""
      : stats.replay
        ? "回放使用平台提供的固定画质与线路"
        : "开播后可以切换画质和线路";
  }

  function renderRoomFaces(imageUrl: string, label: string, tv: boolean): void {
    const key = `${imageUrl}|${label}|${tv ? "1" : "0"}`;
    if (currentFaceKey !== key) {
      currentFaceKey = key;
      renderFace(currentRoomFace, imageUrl, label, tv);
    }
    if (noticeFaceKey !== key) {
      noticeFaceKey = key;
      renderFace(noticeFace, imageUrl, label, tv);
    }
  }

  function updateRoomState(): void {
    currentRoomState.dataset.state = currentPhase;
    currentRoomState.textContent = phaseLabel();
  }

  function phaseLabel(): string {
    return blocked ? "无法播放" : phaseLabels[currentPhase];
  }

  return {
    renderPlaybackState, renderPlaybackStats, startSource,
    get stats() { return latestPlaybackStats; },
    get phase() { return currentPhase; },
    get phaseLabel() { return phaseLabel(); },
    get selecting() { return qualitySelect.isOpen || lineSelect.isOpen; },
    closeSelectors() {
      qualitySelect.close(false);
      lineSelect.close(false);
    },
  };
}

function formatBitrate(kbps: number): string {
  if (!Number.isFinite(kbps) || kbps <= 0) return "—";
  return kbps >= 1_000 ? `${(kbps / 1_000).toFixed(kbps >= 10_000 ? 0 : 1)} Mbps` : `${Math.round(kbps)} kbps`;
}

function formatDroppedFrames(dropped: number | null, total: number | null): string[] {
  if (dropped === null || total === null) return ["采集中"];
  if (total <= 0) return [`${dropped} 帧`];
  return [`${dropped} 帧`, `${((dropped / total) * 100).toFixed(2)}%`];
}

function formatQualityOption(raw: string): { label: string } {
  const parts = splitDots(raw);
  return { label: parts[0] || raw };
}

function formatLineOption(raw: string, index: number): { label: string } {
  const parts = splitDots(raw);
  const linePart = parts.find((part) => /^线路\s*\d+$/u.test(part));
  return { label: linePart || `线路 ${index + 1}` };
}

function splitDots(text: string): string[] {
  return text.split(/\s*·\s*/u).filter(Boolean);
}

function renderSegments(container: HTMLElement, parts: string[]): void {
  if (parts.length <= 1) {
    container.textContent = parts[0] ?? "";
    return;
  }
  container.replaceChildren(...parts.map((part) => {
    const span = document.createElement("span");
    span.textContent = part;
    return span;
  }));
}

function renderNoticeDetail(container: HTMLElement, parts: string[]): void {
  if (!parts.length) {
    container.textContent = "";
    return;
  }
  container.replaceChildren(...parts.map((part) => {
    const span = document.createElement("span");
    if (/\d+\s*秒后重试|即将重试|自动重连/u.test(part)) span.className = "notice-hint";
    span.textContent = part;
    return span;
  }));
}

function humanizeNoticeParts(parts: string[]): string[] {
  const result: string[] = [];
  for (const raw of parts) {
    const text = raw.trim();
    if (!text) continue;
    const translated = humanizeTechnicalText(text);
    if (translated && !result.includes(translated)) result.push(translated);
  }
  return result;
}

function humanizeTechnicalText(text: string): string {
  if (/[\u4e00-\u9fff]/u.test(text) && !/\b(?:status\s+\d+|error|exception|failed|http|hls|flv|fetch)\b/i.test(text)) {
    return text;
  }
  if (/status\s*403|forbidden/i.test(text)) return "该频道暂时拒绝访问，可能需要地区或权限";
  if (/status\s*404|not found/i.test(text)) return "未找到可用播放流，频道可能已失效";
  if (/status\s*5\d\d|bad gateway|service unavailable/i.test(text)) return "直播源服务器暂时繁忙";
  if (/timeout|timed out/i.test(text)) return "连接超时，源站响应过慢";
  if (/network\s*error|status\s*0|failed to fetch|econn|network/i.test(text)) return "当前网络或源站暂时无法连接";
  if (/decode|codec|media\s*error|unsupported/i.test(text)) return "画面解码异常，正在尝试重新加载";
  if (!/[\u4e00-\u9fff]/u.test(text)) return "播放源暂时无法连接";
  return text;
}

function renderFace(container: HTMLElement, imageUrl: string, label: string, tv: boolean): void {
  container.classList.toggle("is-tv", tv);
  const fallback = document.createElement(tv ? "i" : "b");
  fallback.setAttribute("aria-hidden", "true");
  if (tv) fallback.className = "bi bi-tv";
  else fallback.textContent = [...label.trim()][0] ?? "";
  container.replaceChildren(fallback);
  if (!imageUrl) return;
  const img = document.createElement("img");
  img.alt = "";
  img.referrerPolicy = "no-referrer";
  img.addEventListener("load", () => fallback.remove(), { once: true });
  img.addEventListener("error", () => img.remove(), { once: true });
  img.src = imageUrl;
  container.append(img);
}

function renderStatParts(container: HTMLElement, parts: string[]): void {
  if (parts.length <= 1) {
    container.textContent = parts[0] ?? "—";
    return;
  }
  container.replaceChildren(...parts.map((part, index) => {
    const span = document.createElement("span");
    if (index > 0) span.className = "stat-sub";
    span.textContent = part;
    return span;
  }));
}
