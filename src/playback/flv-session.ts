import { createHuyaFlvLoader } from "../huya-flv-loader";
import mpegts from "mpegts.js";
import type { LiveStream } from "./types";
import { diag, resolveLiveStream } from "./backend";

interface FlvEvents {
  onContinuation(): void;
  onFailure(reason: string): void;
}

export class FlvSession {
  readonly kind = "flv";
  private player?: ReturnType<typeof mpegts.createPlayer>;
  measuredBitrateKbps: number | null = null;

  constructor(
    private readonly video: HTMLVideoElement,
    private readonly events: FlvEvents,
  ) {}

  attach(stream: LiveStream, url: string, bitrate: number): Promise<void> {
    if (!mpegts.isSupported()) {
      return Promise.reject(new DOMException("MSE FLV is not supported", "NotSupportedError"));
    }

    return new Promise<void>((resolve, reject) => {
      const customLoader = stream.platform === "huya" && stream.isLive
        ? createHuyaFlvLoader({
            renew: async () => {
              const next = await resolveLiveStream(stream.sourceUrl, stream.lineIndex, bitrate);
              if (this.player !== player) {
                throw new Error("虎牙续接会话已取消");
              }
              if (!next.url || !next.isLive || next.format !== "flv" || next.lineName !== stream.lineName) {
                throw new Error("虎牙直播或线路已变化，需要重新解析");
              }
              return next.url;
            },
            log: diag,
            onContinuation: () => {
              if (this.player !== player) return;
              this.events.onContinuation();
            },
          }) : undefined;
      const player = createFlvPlayer(stream, url, customLoader);
      this.player = player;
      this.bindMpegtsEvents(stream, player, resolve, reject);
      player.attachMediaElement(this.video);
      player.load();
    });
  }

  private bindMpegtsEvents(
    stream: LiveStream,
    player: ReturnType<typeof mpegts.createPlayer>,
    resolve: () => void,
    reject: (error: Error) => void,
  ): void {
    let settled = false;
    player.on(mpegts.Events.MEDIA_INFO, () => {
      if (settled || this.player !== player) return;
      settled = true;
      resolve();
    });
    player.on(mpegts.Events.STATISTICS_INFO, (statistics: unknown) => {
      if (this.player !== player || !isRecord(statistics)) return;
      const speed = statistics.speed;
      if (typeof speed === "number" && Number.isFinite(speed) && speed > 0) {
        this.measuredBitrateKbps = speed * 8;
      }
    });
    player.on(mpegts.Events.LOADING_COMPLETE, () => {
      if (this.player !== player) return;
      if (stream.platform === "huya" && stream.isLive) this.events.onFailure("FLV 时间轴意外结束");
    });
    player.on(
      mpegts.Events.ERROR,
      (errorType: unknown, errorDetail: unknown, errorInfo: unknown) => {
        if (this.player !== player) return;
        const message = mpegtsErrorMessage(errorType, errorDetail, errorInfo);
        if (!settled) {
          settled = true;
          reject(new Error(message));
          return;
        }
        this.events.onFailure(message);
      },
    );
  }

  destroy(): void {
    const player = this.player;
    this.player = undefined;
    if (!player) return;
    // WebKit may have already detached the element. Still release the worker.
    for (const step of ["unload", "detachMediaElement", "destroy"] as const) {
      try { player[step](); } catch { /* Continue with the remaining cleanup. */ }
    }
  }
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null;
}

function mpegtsErrorMessage(
  errorType: unknown,
  errorDetail: unknown,
  errorInfo: unknown,
): string {
  const headline =
    errorType === mpegts.ErrorTypes.NETWORK_ERROR
      ? "直播数据连接中断"
      : errorType === mpegts.ErrorTypes.MEDIA_ERROR
        ? "直播画面解码中断"
        : "FLV 播放连接中断";
  const detail = typeof errorDetail === "string" ? errorDetail : "";
  const info = isRecord(errorInfo) && typeof errorInfo.msg === "string" ? errorInfo.msg : "";
  const diagnostic = [detail, info].filter(Boolean).join(" · ");
  return diagnostic ? `${headline}（${diagnostic}）` : headline;
}

function createFlvPlayer(stream: LiveStream, url: string, customLoader?: mpegts.Config["customLoader"]): ReturnType<typeof mpegts.createPlayer> {
  const isBilibiliLive = stream.platform === "bilibili"
    && stream.isLive;
  return mpegts.createPlayer(
    {
      type: "flv",
      isLive: true,
      cors: true,
      withCredentials: false,
      hasAudio: true,
      hasVideo: true,
      url,
    },
    {
      // Bilibili original quality can deliver many small FLV chunks. Move
      // transmuxing off the WebView UI thread so MSE appends do not fall
      // behind while the network itself is still healthy.
      enableWorker: isBilibiliLive,
      ...(customLoader ? { customLoader } : {}),
      enableStashBuffer: true,
      // Use the library's 64 KB initial stash for Bilibili; it adapts to
      // measured throughput. A fixed 1 MB startup stash delays low-bitrate
      // streams and is not a media buffer measured in seconds.
      stashInitialSize: (isBilibiliLive ? 64 : 256) * 1_024,
      lazyLoad: false,
      autoCleanupSourceBuffer: true,
      // Use mpegts.js' conservative live defaults. Keeping only 15 seconds
      // behind the playhead caused WKWebView to remove SourceBuffer ranges
      // too close to active playback roughly every 45 seconds.
      autoCleanupMaxBackwardDuration: 3 * 60,
      autoCleanupMinBackwardDuration: 2 * 60,
      liveSync: false,
      statisticsInfoReportInterval: 1_000,
      fixAudioTimestampGap: true,
    },
  );
}
