import { Channel, invoke } from "@tauri-apps/api/core";
import Hls, { type HlsConfig, FragmentLoaderContext, Loader, LoaderCallbacks, LoaderConfiguration, LoaderContext, LoaderStats } from "hls.js";

function emptyStats(): LoaderStats {
  return {
    aborted: false, loaded: 0, retry: 0, total: 0, chunkCount: 0, bwEstimate: 0,
    loading: { start: 0, first: 0, end: 0 }, parsing: { start: 0, end: 0 }, buffering: { start: 0, first: 0, end: 0 },
  };
}

/** All IPTV HLS resources use the scoped Rust transport, including keys and segments. */
export function iptvHlsConfig(sessionId: number): Pick<HlsConfig, "loader" | "progressive"> {
  return { progressive: true, loader: class IptvLoader implements Loader<LoaderContext> {
    context: LoaderContext | null = null;
    stats = emptyStats();
    private generation = 0;
    private active = false;
    private cancelStream: (() => void) | undefined;
    private timer: ReturnType<typeof setTimeout> | undefined;

    load(context: LoaderContext, config: LoaderConfiguration, callbacks: LoaderCallbacks<LoaderContext>): void {
      this.abort();
      const generation = this.generation;
      this.context = context;
      const stats = this.stats;
      Object.assign(stats, emptyStats());
      stats.loading.start = performance.now();
      let done = false;
      this.active = true;
      const finish = (): boolean => {
        if (done || generation !== this.generation) return false;
        done = true;
        this.active = false;
        this.cancelStream = undefined;
        clearTimeout(this.timer);
        stats.loading.end = performance.now();
        return true;
      };
      this.timer = setTimeout(() => {
        if (finish()) callbacks.onTimeout(stats, context, null);
      }, config.timeout || 20_000);
      const ranged = context.rangeEnd !== undefined && context.rangeEnd > (context.rangeStart ?? 0);
      const progressive = context.responseType === "arraybuffer" && context.type === "media-fragment"
        && Boolean(callbacks.onProgress) && Number.isFinite(config.highWaterMark);
      const encryption = context.type === "media-fragment"
        ? (context as FragmentLoaderContext).frag?.decryptdata?.method : undefined;
      // Full-segment CBC decryption needs one ciphertext buffer. Feeding each
      // IPC chunk separately resets its IV/padding state and corrupts TS packets.
      const streaming = progressive && (!encryption || encryption === "NONE");
      let completeStream!: () => void;
      const streamFinished = new Promise<void>(resolve => { completeStream = resolve; });
      this.cancelStream = completeStream;
      const onChunk = new Channel<{ data: string; loaded: number; total: number | null; done?: boolean }>();
      onChunk.onmessage = chunk => {
        if (generation !== this.generation || done) return;
        if (chunk.done) { completeStream(); return; }
        const bytes = Uint8Array.from(atob(chunk.data), char => char.charCodeAt(0));
        if (!stats.loading.first) stats.loading.first = performance.now();
        stats.loaded = chunk.loaded;
        stats.total = chunk.total || chunk.loaded;
        callbacks.onProgress?.(stats, context, bytes.buffer, null);
      };
      invoke<{ url: string; data: string; streamed?: boolean }>("read_iptv_resource", {
        sessionId, url: context.url, rangeStart: ranged ? context.rangeStart ?? 0 : null, rangeEnd: ranged ? context.rangeEnd : null,
        playlist: context.responseType === "text", onChunk, streaming,
      }).then(async response => {
        // Large Channel messages are fetched asynchronously. Its end marker is ordered
        // after all chunks, whereas the invoke reply can arrive before those fetches.
        if (response.streamed) await streamFinished;
        if (generation !== this.generation || done) return;
        const bytes = Uint8Array.from(atob(response.data), char => char.charCodeAt(0));
        const data = context.responseType === "arraybuffer" ? bytes.buffer : new TextDecoder().decode(bytes);
        if (!finish()) return;
        if (!response.streamed) stats.loaded = stats.total = bytes.byteLength;
        if (!stats.loading.first) stats.loading.first = stats.loading.start;
        // Older native builds return a complete body; still honor progressive HLS callbacks.
        if (progressive && !response.streamed) callbacks.onProgress?.(stats, context, data, null);
        callbacks.onSuccess({ url: response.url, data: progressive ? new ArrayBuffer(0) : data }, stats, context, null);
      }).catch((error: unknown) => {
        if (!finish()) return;
        const text = String(error);
        callbacks.onError({ code: Number(/HTTP (\d{3})/.exec(text)?.[1] || 0), text }, context, null, stats);
      });
    }
    abort(): void {
      this.generation++;
      this.cancelStream?.();
      this.cancelStream = undefined;
      clearTimeout(this.timer);
      // HLS destroys a loader inside its success callback before using frag.stats.
      if (this.active) this.stats.aborted = true;
      this.active = false;
    }
    destroy(): void { this.abort(); this.context = null; }
    getCacheAge(): null { return null; }
    getResponseHeader(): null { return null; }
  } };
}

/** HLS assumes custom loaders cannot stream and resets this flag in its constructor. */
export function createIptvHls(config: Partial<HlsConfig>, sessionId: number): Hls {
  const hls = new Hls({ ...config, ...iptvHlsConfig(sessionId) });
  hls.config.progressive = true;
  return hls;
}
