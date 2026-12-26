import { createIptvHls } from "../iptv-hls-loader";
import Hls, {
  ErrorDetails,
  ErrorTypes,
  type ErrorData,
  type HlsConfig,
  type FragLoadedData,
} from "hls.js";
import { bilibiliLivePlaylistConfig } from "../hls-playlist-policy";
import { twitchHlsPlaylistConfig } from "../twitch-hls-playlist-loader";
import { HuyaHlsLease, huyaHlsPlaylistConfig, huyaHlsRetryConfig } from "../huya-hls-playlist-loader";
import type { LiveStream } from "./types";
import { diag } from "./backend";
import { bufferedRanges, bufferedResumePosition } from "./buffer";

const HLS_RECOVERY_WINDOW_MS = 120_000;
const HLS_INPLACE_RECOVERIES = 4;

export class HlsDecodeError extends Error {}

interface HlsEvents {
  onStartupFailure(error: Error): void;
  isConnecting(): boolean;
  onWaiting(): void;
  onRepair(reason: string): void;
  onFailure(reason: string): void;
}

export class HlsSession {
  readonly kind = "hls";
  private hls?: Hls;
  private lease?: HuyaHlsLease;
  private recoveries: number[] = [];
  private bitrateSamples: number[] = [];
  private decodeReset?: Error;
  private cleanupStartup?: () => void;
  measuredBitrateKbps: number | null = null;

  constructor(
    private readonly video: HTMLVideoElement,
    private readonly events: HlsEvents,
  ) {}

  static isSupported(): boolean { return Hls.isSupported(); }

  // WebKit rejects play() with AbortError when it closes a failed decoder.
  startupError(error: unknown): unknown {
    return this.decodeReset && error instanceof DOMException && error.name === "AbortError"
      ? this.decodeReset : error;
  }

  get renewals(): number { return this.lease?.renewals ?? 0; }
  get liveSyncPosition(): number | null { return this.hls?.liveSyncPosition ?? null; }
  get latency() { return this.hls?.latency; }
  get bandwidthEstimate() { return this.hls?.bandwidthEstimate; }

  startLoad(target: number): void { this.hls?.startLoad(target); }

  attach(stream: LiveStream, url: string, bitrate: number, timeoutMs: number): Promise<void> {
    return new Promise<void>((resolve, reject) => {
      const isHuyaLiveHls = stream.platform === "huya"
        && stream.isLive && stream.format === "hls";
      const lease = isHuyaLiveHls
        ? new HuyaHlsLease(
            stream.sourceUrl,
            stream.lineName,
            bitrate,
            url,
          )
        : undefined;
      this.lease = lease;
      const config: Partial<HlsConfig> = {
        enableWorker: true,
        lowLatencyMode: false,
        liveDurationInfinity: Boolean(stream.isLive),
        maxBufferLength: 12,
        maxMaxBufferLength: 24,
        backBufferLength: 2,
        liveSyncDurationCount: 3,
        liveMaxLatencyDurationCount: isHuyaLiveHls ? 7 : 8,
        maxLiveSyncPlaybackRate: 1.08,
        ...(stream.platform === "bilibili" && stream.isLive
          ? bilibiliLivePlaylistConfig() : {}),
        ...(stream.platform === "twitch" && stream.isLive
          ? { ...twitchHlsPlaylistConfig(), ...huyaHlsRetryConfig() } : {}),
        ...(lease ? { ...huyaHlsPlaylistConfig(lease), ...huyaHlsRetryConfig() } : {}),
      };
      const hls = stream.iptvSessionId
        ? createIptvHls(config, stream.iptvSessionId) : new Hls(config);
      this.hls = hls;
      let settled = false;
      let lastStartupError = "";
      let startupTimer: number | undefined;
      const iptvStartup = stream.platform === "iptv";
      const cleanupStartup = (): void => {
        window.clearTimeout(startupTimer);
        this.video.removeEventListener("loadeddata", initialMediaReady);
        this.video.removeEventListener("canplay", initialMediaReady);
      };
      const initialMediaReady = (): void => {
        if (settled || this.hls !== hls) return;
        settled = true;
        cleanupStartup();
        resolve();
      };
      if (iptvStartup) {
        this.video.addEventListener("loadeddata", initialMediaReady, { once: true });
        this.video.addEventListener("canplay", initialMediaReady, { once: true });
        startupTimer = window.setTimeout(() => {
          if (settled || this.hls !== hls) return;
          settled = true;
          cleanupStartup();
          reject(new Error(lastStartupError || "IPTV 未能取得可解码的媒体分片，请换线或选择其他频道"));
        }, timeoutMs - 100);
      }
      this.cleanupStartup = cleanupStartup;
      hls.on(Hls.Events.DESTROYING, cleanupStartup);

      // The manifest can be ready while metadata or video.play() is still pending.
      let decodeResets = 0;
      const checkStartup = (data: ErrorData): void => {
        if (this.hls !== hls || !this.events.isConnecting()) return;
        lastStartupError = iptvStartup ? data.error?.message || hlsErrorMessage(data) : hlsErrorMessage(data);
        const mediaError = this.video.error;
        const decodeReset = data.details === ErrorDetails.MEDIA_SOURCE_REQUIRES_RESET
          && ((mediaError && mediaError.code === mediaError.MEDIA_ERR_DECODE)
            || /failed to decode/i.test(data.error?.message ?? ""));
        if (decodeReset) {
          decodeResets++;
          this.decodeReset = iptvStartup ? new Error(lastStartupError) : new HlsDecodeError(lastStartupError);
        }
        const repeatedDecodeFailure = decodeReset && decodeResets >= 2;
        if (!data.fatal && !repeatedDecodeFailure) return;
        const unsupported = data.details === ErrorDetails.BUFFER_ADD_CODEC_ERROR
          && data.error?.name === "NotSupportedError";
        settled = true;
        cleanupStartup();
        // IPTV can automatically try another line, including for codec errors.
        const error = !iptvStartup && (unsupported || repeatedDecodeFailure)
          ? new HlsDecodeError(lastStartupError) : new Error(lastStartupError);
        this.events.onStartupFailure(error);
      };

      hls.on(Hls.Events.MEDIA_ATTACHED, () => {
        if (this.hls === hls) hls.loadSource(url);
      });
      hls.on(Hls.Events.MANIFEST_PARSED, () => {
        if (iptvStartup || settled || this.hls !== hls) return;
        initialMediaReady();
      });
      if (iptvStartup) {
        hls.on(Hls.Events.BUFFER_APPENDED, () => {
          if (settled || this.hls !== hls) return;
          // A progressive live fragment can begin far beyond media time zero.
          // HLS normally seeks after a whole fragment is buffered, which is too
          // late on slow sources. Start in the usable appended range instead.
          const position = bufferedResumePosition(this.video, 0.5);
          if (position === null) return;
          if (position > this.video.currentTime) this.video.currentTime = position;
          initialMediaReady();
        });
        hls.on(Hls.Events.FRAG_BUFFERED, () => {
          if (settled || this.hls !== hls) return;
          initialMediaReady();
        });
      }
      hls.on(Hls.Events.FRAG_LOADED, (_event, data) => this.handleHlsFragment(hls, data));
      hls.on(Hls.Events.FRAG_CHANGED, (_event, data) => {
        diag(`frag-changed sn=${data.frag.sn} cc=${data.frag.cc} start=${data.frag.start.toFixed(2)} dur=${data.frag.duration.toFixed(2)}`);
      });
      hls.on(Hls.Events.LEVEL_UPDATED, (_event, data) => {
        const d = data.details;
        diag(`level sn=${d.startSN}-${d.endSN} frags=${d.fragments.length} target=${d.targetduration} live=${d.live} disc=${d.fragments.some((f) => f.cc !== d.fragments[0].cc)}`);
      });
      hls.on(Hls.Events.ERROR, (_event, data) => {
        checkStartup(data);
        this.handleHlsError(hls, data);
      });
      hls.attachMedia(this.video);
    });
  }

  private handleHlsFragment(hls: Hls, data: FragLoadedData): void {
    if (this.hls !== hls || data.frag.sn === "initSegment") return;
    const loadedBytes = data.frag.stats.loaded;
    const durationSeconds = data.frag.duration;
    if (loadedBytes <= 0 || !Number.isFinite(durationSeconds) || durationSeconds <= 0) return;

    const sample = loadedBytes * 8 / durationSeconds / 1_000;
    if (!Number.isFinite(sample) || sample <= 0) return;
    this.bitrateSamples.push(sample);
    if (this.bitrateSamples.length > 3) this.bitrateSamples.shift();
    this.measuredBitrateKbps =
      this.bitrateSamples.reduce((sum, value) => sum + value, 0) / this.bitrateSamples.length;
  }

  private handleHlsError(hls: Hls, data: ErrorData): void {
    if (this.hls !== hls) return;
    diag(`hls-error fatal=${data.fatal} ${data.type}/${data.details} code=${data.response?.code ?? ""}`
      + ` sn=${(data as { frag?: { sn?: unknown } }).frag?.sn ?? ""} t=${this.video.currentTime.toFixed(2)}`
      + ` buf=${bufferedRanges(this.video)} reason=${data.reason ?? data.error?.message ?? ""}`);
    if (data.details === ErrorDetails.BUFFER_STALLED_ERROR) this.events.onWaiting();
    if (!data.fatal || this.events.isConnecting()) return;

    // A fatal Hls.js error does not mean the MediaSource is unusable. Repair the
    // existing session first (fresh lease + restart loading, or decoder reset);
    // rebuilding <video>/MediaSource is the last resort after repeated failures
    // inside a short window.
    const now = Date.now();
    this.recoveries = this.recoveries.filter((at) => now - at < HLS_RECOVERY_WINDOW_MS);
    if (this.recoveries.length < HLS_INPLACE_RECOVERIES) {
      const step = this.recoveries.length;
      this.recoveries.push(now);
      this.events.onRepair(hlsErrorMessage(data));
      if (data.type === ErrorTypes.MEDIA_ERROR || data.type === ErrorTypes.MUX_ERROR) {
        if (step > 0) hls.swapAudioCodec();
        hls.recoverMediaError();
      } else {
        void (this.lease?.currentUrl(true) ?? Promise.resolve())
          .catch(() => undefined)
          .then(() => {
            if (this.hls === hls) hls.startLoad(-1);
          });
      }
      void this.video.play().catch(() => undefined);
      return;
    }

    this.events.onFailure(hlsErrorMessage(data));
  }

  destroy(): void {
    this.cleanupStartup?.();
    this.cleanupStartup = undefined;
    this.lease?.close();
    this.lease = undefined;
    const hls = this.hls;
    this.hls = undefined;
    hls?.destroy();
  }
}

function hlsErrorMessage(error: ErrorData): string {
  const status = error.response?.code ? ` · HTTP ${error.response.code}` : "";
  const diagnostic = `（${error.details}${status}）`;
  switch (error.type) {
    case ErrorTypes.NETWORK_ERROR:
      return `直播分片连接中断${diagnostic}`;
    case ErrorTypes.MEDIA_ERROR:
      return `直播画面解码中断${diagnostic}`;
    case ErrorTypes.MUX_ERROR:
      return `直播分片格式异常${diagnostic}`;
    default:
      return error.reason?.trim() || error.error?.message || `HLS 播放连接中断${diagnostic}`;
  }
}
