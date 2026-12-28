import { mediaErrorMessage, waitForMediaMetadata, withTimeout } from "./playback/media";
import { normalizeLiveSource } from "./source-library";
import { FlvSession } from "./playback/flv-session";
import { HlsDecodeError, HlsSession } from "./playback/hls-session";
import { diag, resolveLiveStream } from "./playback/backend";
import { bufferedAhead, bufferedRanges, bufferedResumePosition } from "./playback/buffer";
import { blockedSource } from "./source-availability";
import type { LiveStream, PlaybackPhase, PlaybackStats, PlaybackViewState } from "./playback/types";
import {
  BILIBILI_BUFFER_WINDOW_MS,
  decideRecoveryLine,
  recordBilibiliBufferEvent,
  shouldPreferStableBilibiliQuality,
} from "./playback-recovery-policy";

export type {
  PlaybackPhase, PlaybackStats, PlaybackViewState, StreamLineOption, StreamQualityOption,
} from "./playback/types";

type StateListener = (state: PlaybackViewState) => void;
type StatsListener = (stats: PlaybackStats) => void;

const SOURCE_QUALITY_BITRATE_KBPS = 0;
const FALLBACK_BITRATE_KBPS = 4_000;
const SOFT_STALL_LIMIT_MS = 12_000;
const STALL_LIMIT_MS = 30_000;
const SOFT_RECOVERY_GRACE_MS = 15_000;
const CONNECT_TIMEOUT_MS = 20_000;
const LIVE_FLV_RESUME_BUFFER_SECONDS = 4;
const LIVE_FLV_REFILL_TIMEOUT_MS = 12_000;
const OFFLINE_RECHECK_MS = 30_000;
const STABLE_RESET_MS = 60_000;
const RECONNECT_DELAYS_MS = [0, 1_000, 2_000, 4_000, 8_000, 15_000] as const;

export class PlaybackSupervisor {
  private source = "";
  private generation = 0;
  private attempt = 0;
  private hasPlayed = false;
  private lastPhase: PlaybackViewState["phase"] = "idle";
  private lineCursor = 0;
  private requestedQualityValue = 0;
  private connecting = false;
  private decodeBlocked = false;
  private userPaused = false;
  private mutedByPolicy = false;
  private suppressMediaEventsUntil = 0;
  private lastMediaTime = 0;
  private lastAdvanceAt = Date.now();
  private lastFrameAdvanceAt = Date.now();
  private softRecoveryAt = 0;
  private reconnectTimer: number | undefined;
  private stableTimer: number | undefined;
  private readonly watchdogTimer: number;
  private readonly statsTimer: number;
  private currentStream: LiveStream | undefined;
  private session?: HlsSession | FlvSession;
  private startup?: AbortController;

  private lastDiagAt = 0;
  private lastFrameCount: number | undefined;
  private lastStatsAt = performance.now();
  private failuresOnCurrentLine = 0;
  private lastFailureAt = 0;
  private reconnectCount = 0;
  private lineSwitchCount = 0;
  private lastRecoveryReason = "";
  private lastRecoveryAction = "";
  private continuationCount = 0;
  private preferStableBilibiliQuality = false;
  private recentBilibiliBufferEvents: number[] = [];
  private lastBilibiliBufferEventAt = 0;
  private bilibiliBufferEventCount = 0;
  private bilibiliQualityFallbackCount = 0;
  private bufferRefillTimer: number | undefined;

  constructor(
    private readonly video: HTMLVideoElement,
    private readonly onState: StateListener,
    private readonly onStats: StatsListener,
  ) {
    this.video.autoplay = false;
    this.bindVideo();
    window.addEventListener("online", this.handleOnline);
    window.addEventListener("offline", this.handleOffline);
    document.addEventListener("visibilitychange", this.handleVisibilityChange);
    this.watchdogTimer = window.setInterval(this.watchPlayback, 3_000);
    this.statsTimer = window.setInterval(this.collectStats, 1_000);
    this.emitEmptyStats();
  }

  private get hls(): HlsSession | undefined {
    return this.session?.kind === "hls" ? this.session : undefined;
  }

  private bindVideo(): void {
    this.video.addEventListener("playing", this.handlePlaying);
    this.video.addEventListener("timeupdate", this.handleProgress);
    this.video.addEventListener("waiting", this.handleWaiting);
    this.video.addEventListener("stalled", this.handleWaiting);
    this.video.addEventListener("error", this.handleMediaFailure);
    this.video.addEventListener("ended", this.handleMediaFailure);
  }

  private unbindVideo(): void {
    this.video.removeEventListener("playing", this.handlePlaying);
    this.video.removeEventListener("timeupdate", this.handleProgress);
    this.video.removeEventListener("waiting", this.handleWaiting);
    this.video.removeEventListener("stalled", this.handleWaiting);
    this.video.removeEventListener("error", this.handleMediaFailure);
    this.video.removeEventListener("ended", this.handleMediaFailure);
  }

  setStatsInspectionActive(active: boolean): void {
    if (active) this.collectStats();
  }

  start(source: string): void {
    const blocked = blockedSource(source);
    if (blocked) {
      this.stop();
      this.onState({
        phase: "error", headline: "此频道无法播放", detail: blocked.detail, mutedByPolicy: false, blocked: true,
      });
      return;
    }
    this.source = source;
    this.lineCursor = 0;
    this.requestedQualityValue = 0;
    this.restartCurrentSource();
  }

  stop(): void {
    this.generation += 1;
    this.startup?.abort();
    this.source = "";
    this.decodeBlocked = false;
    this.connecting = false;
    this.currentStream = undefined;
    this.resetRecoveryHistory();
    this.clearTimers();
    this.resetMedia();
    this.emit("idle", "等待直播源", "使用右上角的设置按钮粘贴直播间链接");
  }

  selectQuality(value: number): void {
    const stream = this.currentStream;
    if (!stream || !Number.isInteger(value) || value < 0) return;
    if (!stream.qualityOptions.some((option) => option.value === value)) return;
    if (this.requestedQualityValue === value) return;
    this.requestedQualityValue = value;
    this.lineCursor = 0;
    this.restartCurrentSource();
  }

  selectLine(index: number): void {
    const stream = this.currentStream;
    if (!stream || !Number.isInteger(index) || index < 0) return;
    if (!stream.lineOptions.some((option) => option.index === index)) return;
    if (stream.lineIndex === index) return;
    this.lineCursor = index;
    this.restartCurrentSource();
  }

  async setPaused(paused: boolean): Promise<void> {
    if (this.decodeBlocked || !this.source) return;
    if (paused) {
      if (this.userPaused) return;
      this.userPaused = true;
      this.clearBufferRefill();
      this.video.pause();
      this.emit("paused", "已暂停", "按空格继续播放");
    } else if (this.userPaused || this.video.paused) {
      this.userPaused = false;
      if (this.video.ended && this.currentStream?.platform === "huya" && this.currentStream.isLive) {
        this.scheduleRecovery("直播媒体时间轴已结束");
      } else {
        const generation = this.generation;
        try {
          await this.video.play();
          if (generation === this.generation) this.handlePlaying();
        } catch (error) {
          if (generation === this.generation) this.scheduleRecovery(errorMessage(error));
        }
      }
    }
  }

  async togglePause(): Promise<void> {
    await this.setPaused(this.bufferRefillTimer !== undefined || !this.video.paused);
  }

  async unlockSound(): Promise<void> {
    await this.setMuted(false);
  }

  async setMuted(muted: boolean): Promise<void> {
    const generation = this.generation;
    const wasMutedByPolicy = this.mutedByPolicy;
    this.video.muted = muted;
    this.mutedByPolicy = false;

    if (muted) return;

    try {
      if (this.video.src && !this.userPaused && this.bufferRefillTimer === undefined) {
        await this.video.play();
      }
      if (generation === this.generation && wasMutedByPolicy && this.currentStream) {
        this.emitPlayingState();
      }
    } catch {
      if (generation !== this.generation) return;
      this.video.muted = true;
      this.mutedByPolicy = true;
      this.emitPlayingState();
    }
  }

  destroy(): void {
    this.stop();
    window.clearInterval(this.watchdogTimer);
    window.clearInterval(this.statsTimer);
    this.unbindVideo();
    window.removeEventListener("online", this.handleOnline);
    window.removeEventListener("offline", this.handleOffline);
    document.removeEventListener("visibilitychange", this.handleVisibilityChange);
  }

  private async connect(generation: number): Promise<void> {
    if (generation !== this.generation || !this.source || this.connecting) return;
    if (!navigator.onLine) {
      this.handleOffline();
      return;
    }

    // The same source may start a second connection after a network change.
    this.startup?.abort();
    const startup = new AbortController();
    this.startup = startup;
    const { signal } = startup;
    this.connecting = true;
    const platformLabel = platformLabelForSource(this.source);
    const automaticFallback = platformLabel === "Bilibili"
      ? 400
      : platformLabel === "虎牙" ? FALLBACK_BITRATE_KBPS : 0;
    const bitrate = this.requestedQualityValue > 0
      ? this.requestedQualityValue
      : this.preferStableBilibiliQuality || this.attempt >= 3
        ? automaticFallback
        : SOURCE_QUALITY_BITRATE_KBPS;
    // Huya live FLV renews connections inside one continuous media timeline.
    // Keep renewable HLS out of the default path until native long-play validation.
    // IPTV 逐条试线路时保留同一条提示，直到出画面或全部失败，避免反复闪动。
    const keepNotice = this.source.startsWith("iptv:") && this.lastPhase === "recovering";
    if (!keepNotice) this.emit("resolving", "正在取得直播信号", `${platformLabel} · H.264 · 最高可用画质`);

    try {
      const stream = await resolveLiveStream(this.source, this.lineCursor, bitrate);
      if (signal.aborted) return;
      this.currentStream = stream;
      this.collectStats();
      if (signal.aborted) return;

      const url = stream.url;
      if (!url) {
        this.connecting = false;
        this.emit(
          "offline",
          stream.isReplay ? stream.title || "回放暂不可用" : stream.title || "直播暂未开始",
          stream.isReplay
            ? "暂未取得回放地址，应用会自动重试"
            : "应用会保持等待，开播后自动连接",
        );
        this.reconnectTimer = window.setTimeout(
          () => {
            this.reconnectTimer = undefined;
            void this.connect(generation);
          },
          OFFLINE_RECHECK_MS,
        );
        return;
      }

      if (!keepNotice) this.emit(
        "connecting",
        stream.isReplay ? "正在载入回放" : "正在建立播放",
        stream.title ||
          (stream.isReplay
            ? `${stream.anchor || stream.platformLabel} · 录像回放`
            : `${stream.anchor || stream.platformLabel} · 线路 ${stream.lineIndex + 1}`),
      );
      if (signal.aborted) return;
      // HLS can fail asynchronously at any point up to the first play.
      await new Promise<void>((resolve, reject) => {
        this.playUrl(stream, url, bitrate, signal, reject).then(resolve, reject);
      });
      if (signal.aborted) return;
      this.connecting = false;
      this.handlePlaying();
    } catch (error) {
      if (signal.aborted) return;
      this.connecting = false;
      const failure = this.hls ? this.hls.startupError(error) : error;
      if (failure instanceof HlsDecodeError) {
        this.decodeBlocked = true;
        this.resetMedia();
        this.emit("error", "当前直播流无法解码", `${failure.message} · 请切换画质或直播源`);
        this.collectStats();
        return;
      }
      if (this.hls) this.destroyPlayers();
      if (isUnsupportedMedia(failure)) {
        this.emit("error", "当前系统不支持直播解码", "此系统不支持所需的 MSE / H.264 播放能力");
        return;
      }
      this.scheduleRecovery(errorMessage(failure));
    } finally {
      startup.abort();
      if (this.startup === startup) this.startup = undefined;
    }
  }

  private async playUrl(
    stream: LiveStream, url: string, bitrate: number, signal: AbortSignal,
    onStartupFailure: (error: Error) => void,
  ): Promise<void> {
    this.resetMedia(500);
    const startPositionSeconds = stream.isReplay ? stream.startPositionSeconds : 0;
    const wait = (task: Promise<void>) => withTimeout(task, CONNECT_TIMEOUT_MS, signal);

    try {
      if (stream.format === "flv") {
        this.session = new FlvSession(this.video, {
          onContinuation: () => {
            this.continuationCount += 1;
            this.lastRecoveryAction = "流级续接";
            this.collectStats();
          },
          onFailure: reason => {
            if (!this.connecting) this.scheduleRecovery(reason);
          },
        });
        await wait(this.session.attach(stream, url, bitrate));
      } else if (HlsSession.isSupported()) {
        this.session = new HlsSession(this.video, {
          onStartupFailure,
          isConnecting: () => this.connecting,
          onWaiting: this.handleWaiting,
          onRepair: reason => {
            this.lastRecoveryReason = compactReason(reason);
            this.lastRecoveryAction = "原地修复播放器";
            this.suppressMediaEventsUntil = Date.now() + 1_000;
          },
          onFailure: reason => this.scheduleRecovery(reason),
        });
        await wait(this.session.attach(stream, url, bitrate, CONNECT_TIMEOUT_MS));
      } else if (stream.platform === "iptv") {
        throw new DOMException("IPTV requires MSE HLS support", "NotSupportedError");
      } else {
        this.video.src = url;
        this.video.load();
      }
      if (signal.aborted) return;
      if (startPositionSeconds > 0) {
        await wait(waitForMediaMetadata(this.video, signal));
        if (signal.aborted) return;
        const maximum = Number.isFinite(this.video.duration)
          ? Math.max(0, this.video.duration - 0.5)
          : startPositionSeconds;
        this.video.currentTime = Math.min(startPositionSeconds, maximum);
      }
      if (!this.userPaused) await wait(this.video.play());
    } catch (error) {
      if (signal.aborted || this.userPaused) return;
      if (!isAutoplayBlocked(error)) throw error;
      this.video.muted = true;
      this.mutedByPolicy = true;
      if (!this.userPaused) await wait(this.video.play());
    }
  }

  private readonly handlePlaying = (): void => {
    if (this.decodeBlocked || !this.source || this.userPaused) return;
    if (this.bufferRefillTimer !== undefined) {
      this.video.pause();
      return;
    }
    this.connecting = false;
    this.hasPlayed = true;
    this.lastMediaTime = this.video.currentTime;
    this.lastAdvanceAt = Date.now();
    this.lastFrameAdvanceAt = Date.now();
    this.softRecoveryAt = 0;
    window.clearTimeout(this.stableTimer);
    this.stableTimer = window.setTimeout(() => {
      this.attempt = 0;
    }, STABLE_RESET_MS);
    this.emitPlayingState();
    this.collectStats();
  };

  private emitPlayingState(): void {
    const stream = this.currentStream;
    const headline = stream?.title || (stream?.isReplay ? "正在回放" : "正在直播");
    const pieces = (stream?.isReplay
      ? [stream.anchor, "录像回放"]
      : [
          stream?.anchor,
          stream?.qualityLabel,
          stream?.lineName ? `${stream.lineName} 线路` : "",
        ])
      .filter(Boolean)
      .join(" · ");
    const detail = this.mutedByPolicy ? "画面已播放，点一下恢复声音" : pieces;
    this.emit(stream?.isReplay ? "replay" : "playing", headline, detail, this.mutedByPolicy);
  }

  private readonly handleProgress = (): void => {
    const current = this.video.currentTime;
    // Replaying old live footage is not new progress. Retain the high-water
    // mark until playback advances beyond it; replay seeks may reset normally.
    const replaySeek = !this.currentStream?.isLive && current < this.lastMediaTime;
    if (replaySeek || current - this.lastMediaTime >= 0.05) {
      this.lastMediaTime = current;
      this.lastAdvanceAt = Date.now();
      this.softRecoveryAt = 0;
    }
  };

  private readonly handleWaiting = (): void => {
    if (this.decodeBlocked || this.connecting || this.userPaused || this.bufferRefillTimer !== undefined
      || Date.now() < this.suppressMediaEventsUntil) return;
    const stream = this.currentStream;
    const ahead = bufferedAhead(this.video);
    // A network stalled event does not mean playback has exhausted its buffer.
    if (ahead !== null && ahead > 0.5) return;
    this.recordBilibiliUnderflow();
    diag(`waiting platform=${stream?.platform} t=${this.video.currentTime.toFixed(2)} buf=${bufferedRanges(this.video)}`);
    if ((stream?.platform === "bilibili" || stream?.platform === "huya")
      && stream.isLive && stream.format === "flv" && ahead !== null) {
      this.refillLiveFlvBuffer();
      return;
    }
    this.emit(
      "connecting",
      "正在缓冲",
      stream?.lineCount ? `当前线路 ${stream.lineIndex + 1}/${stream.lineCount}` : "正在等待新画面",
    );
  };

  private refillLiveFlvBuffer(): void {
    const generation = this.generation;
    const started = Date.now();
    diag(`refill-start platform=${this.currentStream?.platform} t=${this.video.currentTime.toFixed(2)}`);
    // Pause consumption only; lazyLoad:false keeps the FLV download and MSE
    // appends running so short CDN gaps do not cause repeated tiny restarts.
    this.video.pause();
    this.emit("connecting", "正在补足缓冲", "积累约 4 秒画面后继续播放");
    this.bufferRefillTimer = window.setInterval(() => {
      if (generation !== this.generation || this.userPaused) {
        this.clearBufferRefill();
        return;
      }
      const expired = Date.now() - started >= LIVE_FLV_REFILL_TIMEOUT_MS;
      const resumeAt = bufferedResumePosition(
        this.video,
        expired ? 0.51 : LIVE_FLV_RESUME_BUFFER_SECONDS,
      );
      if (resumeAt === null && !expired) return;
      this.clearBufferRefill();
      if (resumeAt === null) {
        this.scheduleRecovery("缓冲期间未收到足够的直播数据");
        return;
      }
      // FLV timestamps can leave holes between appended ranges. Waiting at
      // the old range's end never consumes the frames already beyond the hole.
      if (resumeAt > this.video.currentTime) {
        this.video.currentTime = resumeAt;
      }
      diag(`refill-resume platform=${this.currentStream?.platform} expired=${expired} buf=${bufferedRanges(this.video)}`);
      this.lastAdvanceAt = Date.now();
      this.lastFrameAdvanceAt = Date.now();
      this.softRecoveryAt = 0;
      void this.video.play().catch((error: unknown) => {
        if (generation === this.generation) this.scheduleRecovery(errorMessage(error));
      });
    }, 250);
  }

  private clearBufferRefill(): void {
    window.clearInterval(this.bufferRefillTimer);
    this.bufferRefillTimer = undefined;
  }

  private recordBilibiliUnderflow(): void {
    const stream = this.currentStream;
    const buffered = bufferedAhead(this.video);
    if (
      stream?.platform !== "bilibili"
      || !stream.isLive
      || this.preferStableBilibiliQuality
      || buffered === null
      || buffered > 0.5
    ) {
      return;
    }
    const recorded = recordBilibiliBufferEvent(
      this.recentBilibiliBufferEvents,
      this.lastBilibiliBufferEventAt,
      Date.now(),
    );
    this.recentBilibiliBufferEvents = recorded.recentEvents;
    this.lastBilibiliBufferEventAt = recorded.lastEventAt;
    if (recorded.accepted) this.bilibiliBufferEventCount += 1;
  }

  private readonly handleMediaFailure = (): void => {
    if (
      !this.source ||
      this.connecting ||
      this.userPaused ||
      Date.now() < this.suppressMediaEventsUntil
    ) {
      return;
    }
    if (this.currentStream?.platform === "huya" && this.currentStream.isLive && this.video.ended) {
      this.scheduleRecovery("直播媒体时间轴已结束");
      return;
    }
    this.scheduleRecovery(mediaErrorMessage(this.video.error));
  };

  private readonly watchPlayback = (): void => {
    if (this.decodeBlocked || !this.source || !this.currentStream?.url || this.connecting || this.userPaused
      || this.bufferRefillTimer !== undefined) return;
    this.handleProgress();
    const now = Date.now();
    if (now - this.lastDiagAt >= 5_000) {
      this.lastDiagAt = now;
      const q = this.video.getVideoPlaybackQuality?.();
      diag(`hb t=${this.video.currentTime.toFixed(2)} buf=${bufferedRanges(this.video)} rs=${this.video.readyState}`
        + ` paused=${this.video.paused} rate=${this.video.playbackRate} frames=${q?.totalVideoFrames}`
        + ` drop=${q?.droppedVideoFrames} lat=${this.hls?.latency?.toFixed(2)} live=${this.hls?.liveSyncPosition?.toFixed(2)}`
        + ` bw=${Math.round((this.hls?.bandwidthEstimate ?? 0) / 1000)}k`);
    }
    const mediaStalledFor = now - this.lastAdvanceAt;
    const frameStalledFor = this.lastFrameCount === undefined
      ? mediaStalledFor
      : now - this.lastFrameAdvanceAt;
    // WKWebView's decoded-frame counter can update late or pause while media
    // time is still advancing. A hard reconnect requires both clocks to stop;
    // otherwise a stale diagnostics counter can create a false periodic stall.
    const stalledFor = Math.min(mediaStalledFor, frameStalledFor);

    if (stalledFor >= SOFT_STALL_LIMIT_MS && this.softRecoveryAt === 0) {
      this.softRecoveryAt = now;
      diag(`soft-stall media=${mediaStalledFor} frame=${frameStalledFor} t=${this.video.currentTime.toFixed(2)} buf=${bufferedRanges(this.video)}`);
      if (this.tryCatchUpToLiveEdge()) return;
    }

    const softRecoveryExpired =
      this.softRecoveryAt > 0 && now - this.softRecoveryAt >= SOFT_RECOVERY_GRACE_MS;
    if (stalledFor >= STALL_LIMIT_MS || softRecoveryExpired) {
      this.scheduleRecovery("画面长时间没有前进");
    }
  };

  private tryCatchUpToLiveEdge(): boolean {
    if (!this.currentStream?.isLive) return false;
    if (this.hls) {
      // Stuck HLS playback is usually a buffer gap or a skipped segment; jump to
      // the live sync point and resume loading in the same MediaSource.
      const target = this.hls.liveSyncPosition;
      // A failed playlist refresh leaves this value behind the exhausted
      // buffer. Seeking there loops old footage and postpones real recovery.
      if (target === null || !Number.isFinite(target)
        || target - this.video.currentTime < 1.25) return false;
      this.emit("connecting", "正在追赶直播", "播放器正在回到最新画面");
      this.hls.startLoad(target);
      this.video.currentTime = target;
      void this.video.play().catch(() => undefined);
      return true;
    }
    if (this.currentStream.format !== "flv") return false;

    try {
      // MSE seekable may span holes (or an infinite live timeline); only
      // buffered describes frames that can actually be played after the seek.
      const ranges = this.video.buffered;
      if (ranges.length === 0) return false;
      const liveEdge = ranges.end(ranges.length - 1);
      const reserve = this.currentStream.platform === "bilibili"
        ? LIVE_FLV_RESUME_BUFFER_SECONDS : 0.8;
      const rangeStart = ranges.start(ranges.length - 1);
      if (liveEdge - rangeStart <= 0.5) return false;
      const target = Math.max(rangeStart + 0.05, liveEdge - reserve);
      if (!Number.isFinite(target) || target - this.video.currentTime < 1.25) return false;

      this.emit("connecting", "正在追赶直播", "播放器正在回到最新画面");
      this.video.currentTime = target;
      void this.video.play().catch(() => undefined);
      return true;
    } catch {
      return false;
    }
  }

  private scheduleRecovery(reason: string): void {
    if (this.decodeBlocked || !this.source || this.userPaused || this.reconnectTimer !== undefined) return;
    this.clearBufferRefill();
    if (normalizeLiveSource(this.source).ok && this.source.startsWith("iptv:") && this.attempt >= 6) {
      this.destroyPlayers();
      this.emit("error", "此频道暂时无法播放", `${compactReason(reason)} · 请换线、刷新目录或重新播放`);
      return;
    }
    if (!navigator.onLine) {
      this.handleOffline();
      return;
    }

    const lineCount = this.currentStream?.lineCount ?? 0;
    const startingUp = this.source.startsWith("iptv:") && !this.hasPlayed;
    const now = Date.now();
    const decision = decideRecoveryLine(
      {
        failuresOnCurrentLine: this.failuresOnCurrentLine,
        lastFailureAt: this.lastFailureAt,
      },
      now,
      lineCount,
      startingUp,
    );
    this.failuresOnCurrentLine = decision.failuresOnCurrentLine;
    this.lastFailureAt = decision.lastFailureAt;
    this.reconnectCount += 1;
    diag(`REBUILD reason=${reason} t=${this.video.currentTime.toFixed(2)} buf=${bufferedRanges(this.video)}`);
    this.lastRecoveryReason = compactReason(reason);
    if (decision.switchLine) {
      this.lineCursor += 1;
      this.lineSwitchCount += 1;
      this.lastRecoveryAction = "切换备用线路";
    } else {
      this.lastRecoveryAction = "刷新当前线路";
    }
    this.attempt += 1;
    const untriedLine = startingUp && decision.switchLine && this.attempt < lineCount;
    const delay = untriedLine ? 0 : RECONNECT_DELAYS_MS[Math.min(this.attempt - 1, RECONNECT_DELAYS_MS.length - 1)];
    const generation = this.generation;
    if (startingUp) {
      this.emit("recovering", "正在建立播放", decision.switchLine
        ? `线路 ${(this.currentStream?.lineIndex ?? 0) + 1} 无法连接 · 正在尝试线路 ${this.lineCursor % lineCount + 1}`
        : `${this.lastRecoveryReason} · 正在重试`);
    } else this.emit(
      "recovering",
      "连接波动，正在自动恢复",
      delay === 0
        ? `${this.lastRecoveryReason} · ${this.lastRecoveryAction}`
        : `${compactReason(reason)} · ${Math.ceil(delay / 1_000)} 秒后重试`,
    );
    this.reconnectTimer = window.setTimeout(() => {
      this.reconnectTimer = undefined;
      void this.connect(generation);
    }, delay);
  }

  private readonly handleOnline = (): void => {
    if (this.decodeBlocked || !this.source) return;
    window.clearTimeout(this.reconnectTimer);
    this.reconnectTimer = undefined;
    void this.connect(this.generation);
  };

  private readonly handleOffline = (): void => {
    if (this.decodeBlocked || !this.source) return;
    if (this.startup) {
      this.startup.abort();
      this.destroyPlayers();
    }
    this.clearBufferRefill();
    this.connecting = false;
    window.clearTimeout(this.reconnectTimer);
    this.reconnectTimer = undefined;
    this.emit("error", "网络已断开", "网络恢复后会自动重新连接");
  };

  private readonly handleVisibilityChange = (): void => {
    if (
      document.visibilityState === "visible" &&
      this.source &&
      !this.userPaused &&
      Date.now() - this.lastAdvanceAt >= STALL_LIMIT_MS
    ) {
      this.scheduleRecovery("应用恢复后未检测到新画面");
    }
  };

  private readonly collectStats = (): void => {
    const stream = this.currentStream;
    if (!stream) {
      this.emitEmptyStats();
      return;
    }

    const now = performance.now();
    const live = stream.isLive && Boolean(stream.url);
    const replay = stream.isReplay && Boolean(stream.url);
    const playing = (live || replay) && !this.connecting;
    const elapsedMs = Math.max(now - this.lastStatsAt, 1);
    const quality = this.video.getVideoPlaybackQuality?.();
    const webkitQuality = this.video as HTMLVideoElement & {
      webkitDecodedFrameCount?: number;
      webkitDroppedFrameCount?: number;
    };
    const totalFrames = quality?.totalVideoFrames ?? webkitQuality.webkitDecodedFrameCount ?? null;
    const droppedFrames = quality?.droppedVideoFrames ?? webkitQuality.webkitDroppedFrameCount ?? null;

    let frameRate: number | null = null;
    if (
      totalFrames !== null &&
      this.lastFrameCount !== undefined &&
      totalFrames >= this.lastFrameCount &&
      totalFrames > this.lastFrameCount
    ) {
      const rate = ((totalFrames - this.lastFrameCount) * 1_000) / elapsedMs;
      // A decoder reset can jump the counter by thousands; that is not a rate.
      frameRate = rate <= 300 ? rate : null;
      this.lastFrameAdvanceAt = Date.now();
      this.softRecoveryAt = 0;
    }

    const width = this.video.videoWidth;
    const height = this.video.videoHeight;
    const currentBuffer = playing ? bufferedAhead(this.video) : null;
    const stabilityNow = Date.now();
    this.recentBilibiliBufferEvents = this.recentBilibiliBufferEvents
      .filter((timestamp) => stabilityNow - timestamp <= BILIBILI_BUFFER_WINDOW_MS);
    if (
      stream.platform === "bilibili"
      && stream.isLive
      && !this.preferStableBilibiliQuality
      && bilibiliQn(stream.qualityLabel) > 400
      && shouldPreferStableBilibiliQuality({
        recentBufferEvents: this.recentBilibiliBufferEvents.length,
        bufferedSeconds: currentBuffer,
        droppedFrames,
        totalFrames,
      })
    ) {
      this.scheduleBilibiliStableQuality();
    }
    this.onStats({
      connecting: this.connecting,
      active: true,
      live,
      replay,
      platform: stream.platform,
      platformLabel: stream.platformLabel,
      sourceUrl: stream.sourceUrl,
      roomId: stream.roomId,
      anchor: stream.anchor,
      title: stream.title,
      avatarUrl: stream.avatarUrl,
      coverUrl: stream.coverUrl,
      qualityLabel: stream.qualityLabel,
      selectedQualityValue: this.requestedQualityValue,
      qualityOptions: stream.qualityOptions,
      nominalBitrateKbps: stream.bitrate,
      measuredBitrateKbps: playing ? this.session?.measuredBitrateKbps ?? null : null,
      resolution: playing && width > 0 && height > 0 ? `${width} × ${height}` : "",
      frameRate: playing ? frameRate : null,
      bufferedSeconds: currentBuffer,
      droppedFrames: playing ? droppedFrames : null,
      totalFrames: playing ? totalFrames : null,
      lineLabel:
        replay
          ? "录像回放"
          : live && stream.lineCount > 0
          ? [stream.lineName, `${stream.lineIndex + 1}/${stream.lineCount}`]
              .filter(Boolean)
              .join(" · ")
          : "",
      selectedLineIndex: stream.lineIndex,
      lineOptions: stream.lineOptions,
      connectionHealth: this.connectionHealthLabel(),
    });

    if (totalFrames !== null) this.lastFrameCount = totalFrames;
    this.lastStatsAt = now;
  };

  private emitEmptyStats(): void {
    this.onStats({
      connecting: this.connecting,
      active: false,
      live: false,
      replay: false,
      platform: "",
      platformLabel: "",
      sourceUrl: "",
      roomId: "",
      anchor: "",
      title: "",
      avatarUrl: "",
      coverUrl: "",
      qualityLabel: "",
      selectedQualityValue: 0,
      qualityOptions: [],
      nominalBitrateKbps: 0,
      measuredBitrateKbps: null,
      resolution: "",
      frameRate: null,
      bufferedSeconds: null,
      droppedFrames: null,
      totalFrames: null,
      lineLabel: "",
      selectedLineIndex: 0,
      lineOptions: [],
      connectionHealth: "",
    });
  }

  private connectionHealthLabel(): string {
    if (this.decodeBlocked) return "直播流解码失败";
    if (this.currentStream?.platform === "huya"
      && this.currentStream.isLive && this.currentStream.format === "hls") {
      return [
        "HLS 持续会话",
        `签名续租 ${this.hls?.renewals ?? 0} 次`,
        `故障重连 ${this.reconnectCount} 次`,
        `换线 ${this.lineSwitchCount} 次`,
      ].join(" · ");
    }
    if (this.preferStableBilibiliQuality) {
      return [
        "稳定画质",
        `缓冲 ${this.bilibiliBufferEventCount} 次`,
        `降档 ${this.bilibiliQualityFallbackCount} 次`,
        `换线 ${this.lineSwitchCount} 次`,
      ].join(" · ");
    }
    if (this.reconnectCount === 0 && this.continuationCount === 0) {
      return "稳定 · 未发生重连或换线";
    }
    if (this.reconnectCount === 0) {
      return `稳定 · 流级续接 ${this.continuationCount} 次 · 换线 0 次`;
    }
    return [
      this.lastRecoveryAction,
      this.continuationCount > 0 ? `流级续接 ${this.continuationCount} 次` : "",
      `重连 ${this.reconnectCount} 次`,
      `换线 ${this.lineSwitchCount} 次`,
      this.lastRecoveryReason,
    ].filter(Boolean).join(" · ");
  }

  private resetRecoveryHistory(): void {
    this.hasPlayed = false;
    this.failuresOnCurrentLine = 0;
    this.lastFailureAt = 0;
    this.reconnectCount = 0;
    this.lineSwitchCount = 0;
    this.continuationCount = 0;
    this.lastRecoveryReason = "";
    this.lastRecoveryAction = "";
    this.preferStableBilibiliQuality = false;
    this.recentBilibiliBufferEvents = [];
    this.lastBilibiliBufferEventAt = 0;
    this.bilibiliBufferEventCount = 0;
    this.bilibiliQualityFallbackCount = 0;
  }

  private scheduleBilibiliStableQuality(): void {
    if (
      this.requestedQualityValue > 0
      || this.preferStableBilibiliQuality
      || this.reconnectTimer !== undefined
    ) return;
    this.preferStableBilibiliQuality = true;
    this.clearBufferRefill();
    this.bilibiliQualityFallbackCount += 1;
    this.reconnectCount += 1;
    this.lastRecoveryAction = "切换稳定画质";
    this.lastRecoveryReason = "原画连续缓冲或解码掉帧过高";
    const generation = this.generation;
    this.emit(
      "recovering",
      "原画负载较高，正在切换稳定画质",
      "保持当前 CDN，优先请求蓝光 QN 400",
    );
    this.reconnectTimer = window.setTimeout(() => {
      this.reconnectTimer = undefined;
      void this.connect(generation);
    }, 0);
  }

  private restartCurrentSource(): void {
    if (!this.source) return;
    this.generation += 1;
    this.startup?.abort();
    this.attempt = 0;
    this.decodeBlocked = false;
    this.connecting = false;
    this.userPaused = false;
    this.mutedByPolicy = false;
    this.currentStream = undefined;
    this.resetRecoveryHistory();
    this.clearTimers();
    this.resetMedia();
    void this.connect(this.generation);
    this.emitEmptyStats();
  }

  private resetStatsSample(): void {
    this.lastFrameCount = undefined;
    this.lastStatsAt = performance.now();
    this.lastFrameAdvanceAt = Date.now();
    this.softRecoveryAt = 0;
  }

  private resetMedia(suppressMs = 1_000): void {
    this.suppressMediaEventsUntil = Date.now() + suppressMs;
    this.destroyPlayers();
    this.video.pause();
    this.video.loop = false;
    this.video.removeAttribute("src");
    this.video.load();
    this.lastMediaTime = 0;
    this.lastAdvanceAt = Date.now();
    this.resetStatsSample();
  }

  private destroyPlayers(): void {
    this.clearBufferRefill();
    const session = this.session;
    this.session = undefined;
    session?.destroy();
  }

  private clearTimers(): void {
    window.clearTimeout(this.reconnectTimer);
    window.clearTimeout(this.stableTimer);
    this.reconnectTimer = undefined;
    this.stableTimer = undefined;
  }

  private emit(
    phase: PlaybackPhase,
    headline: string,
    detail: string,
    mutedByPolicy = false,
  ): void {
    this.lastPhase = phase;
    this.onState({ phase, headline, detail, mutedByPolicy });
  }
}

function isAutoplayBlocked(error: unknown): boolean {
  return error instanceof DOMException && error.name === "NotAllowedError";
}

function isUnsupportedMedia(error: unknown): boolean {
  return error instanceof DOMException && error.name === "NotSupportedError";
}

function errorMessage(error: unknown): string {
  if (typeof error === "string") return error;
  if (error instanceof Error) return error.message;
  return "暂时无法建立播放连接";
}

function platformLabelForSource(source: string): string {
  try {
    const url = new URL(source.includes("://") ? source : `https://${source}`);
    const normalized = normalizeLiveSource(url.href);
    return normalized.ok ? normalized.platformLabel : "直播";
  } catch {
    return "直播平台";
  }
}

function bilibiliQn(qualityLabel: string): number {
  const match = qualityLabel.match(/\bQN\s+(\d+)\b/i);
  return match ? Number(match[1]) : 0;
}

function compactReason(reason: string): string {
  const cleaned = reason.replace(/^Error:\s*/i, "").trim();
  return cleaned.length > 46 ? `${cleaned.slice(0, 46)}…` : cleaned;
}
