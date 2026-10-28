import { invoke } from "@tauri-apps/api/core";
import type { HlsConfig, Loader, LoaderCallbacks, LoaderConfiguration, LoaderContext, LoaderStats } from "hls.js";

function emptyStats(): LoaderStats {
  return {
    aborted: false, loaded: 0, retry: 0, total: 0, chunkCount: 0, bwEstimate: 0,
    loading: { start: 0, first: 0, end: 0 }, parsing: { start: 0, end: 0 }, buffering: { start: 0, first: 0, end: 0 },
  };
}

/** All IPTV HLS resources use the scoped Rust transport, including keys and segments. */
export function iptvHlsConfig(sessionId: number): Pick<HlsConfig, "loader"> {
  return { loader: class IptvLoader implements Loader<LoaderContext> {
    context: LoaderContext | null = null;
    stats = emptyStats();
    private generation = 0;
    private active = false;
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
        clearTimeout(this.timer);
        stats.loading.end = performance.now();
        return true;
      };
      this.timer = setTimeout(() => {
        if (finish()) callbacks.onTimeout(stats, context, null);
      }, config.timeout || 20_000);
      const ranged = context.rangeEnd !== undefined && context.rangeEnd > (context.rangeStart ?? 0);
      invoke<{ url: string; data: string }>("read_iptv_resource", {
        sessionId, url: context.url, rangeStart: ranged ? context.rangeStart ?? 0 : null, rangeEnd: ranged ? context.rangeEnd : null,
        playlist: context.responseType === "text",
      }).then(response => {
        if (generation !== this.generation || done) return;
        const bytes = Uint8Array.from(atob(response.data), char => char.charCodeAt(0));
        const data = context.responseType === "arraybuffer" ? bytes.buffer : new TextDecoder().decode(bytes);
        if (!finish()) return;
        stats.loaded = stats.total = bytes.byteLength;
        // IPC returns a complete body; count its entire duration conservatively.
        stats.loading.first = stats.loading.start;
        callbacks.onSuccess({ url: response.url, data }, stats, context, null);
      }).catch((error: unknown) => {
        if (!finish()) return;
        const text = String(error);
        callbacks.onError({ code: Number(/HTTP (\d{3})/.exec(text)?.[1] || 0), text }, context, null, stats);
      });
    }
    abort(): void {
      this.generation++;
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
