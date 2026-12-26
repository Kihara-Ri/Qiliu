import type mpegts from "mpegts.js";
import { HuyaFlvTimeline, HuyaFlvTimelineError } from "./huya-flv-timeline";

interface Options {
  renew: () => Promise<string>;
  log: (message: string) => void;
  onContinuation: () => void;
}

/** One mpegts IO loader, many signed HTTP connections, one demuxer/MSE timeline. */
export function createHuyaFlvLoader(options: Options) {
  return class HuyaFlvLoader implements mpegts.BaseLoader {
    _status = 0;
    _needStash = false;
    readonly type = "huya-continuous-flv";
    get status(): number { return this._status; }
    get needStashBuffer(): boolean { return false; }
    onContentLengthKnown: mpegts.BaseLoader["onContentLengthKnown"] = () => {};
    onURLRedirect: mpegts.BaseLoader["onURLRedirect"] = () => {};
    onDataArrival: mpegts.BaseLoader["onDataArrival"] = () => {};
    onError: mpegts.BaseLoader["onError"] = () => {};
    onComplete: mpegts.BaseLoader["onComplete"] = () => {};
    private stopped = false;
    private controller: AbortController | undefined;
    private reader: ReadableStreamDefaultReader<Uint8Array> | undefined;
    private timer: ReturnType<typeof setTimeout> | undefined;
    private retryTimer: ReturnType<typeof setTimeout> | undefined;
    private cancelRetry: (() => void) | undefined;
    private offset = 0;
    private timeline = new HuyaFlvTimeline();

    isWorking(): boolean { return this._status === 1 || this._status === 2; }
    open(data: { url: string }, range: { from: number; to: number }): void {
      if (range.from !== 0 || this.isWorking() || this.stopped) {
        this.fail("Unsupported seek in a continuous live FLV session"); return;
      }
      this._status = 1;
      void this.run(data.url);
    }
    abort(): void {
      this.stopped = true;
      clearTimeout(this.timer); clearTimeout(this.retryTimer);
      this.cancelRetry?.(); this.cancelRetry = undefined;
      this.controller?.abort();
      void this.reader?.cancel().catch(() => {});
      this._status = 0;
    }
    destroy(): void {
      this.abort();
      this.onDataArrival = () => {}; this.onError = () => {};
    }

    private async run(initialUrl: string): Promise<void> {
      let failures = 0;
      let connection = 0;
      const identity = new URL(initialUrl).pathname;
      while (!this.stopped) {
        const before = this.timeline.lastMediaTimestamp;
        const started = Date.now();
        let reason = "eof";
        let fatal = false;
        let resumed = false;
        let networkBytes = 0;
        let maximumChunkGap = 0;
        let lastChunkAt = Date.now();
        this.controller = new AbortController();
        const signal = this.controller.signal;
        this.armTimeout(connection === 0 ? 8_000 : 20_000);
        try {
          let url = connection === 0 ? initialUrl : await abortable(options.renew(), signal);
          if (this.stopped) return;
          const parsed = new URL(url);
          if (parsed.protocol !== "https:" || !parsed.hostname.endsWith(".huya.com") || parsed.pathname !== identity) {
            throw new HuyaFlvTimelineError("Huya stream identity changed");
          }
          const resume = this.timeline.resumeTimestamp;
          if (connection > 0 && resume !== null) parsed.searchParams.set("startPts", String(resume));
          url = parsed.href;
          options.log(`flv-connect n=${connection} host=${parsed.hostname} startPts=${resume ?? "initial"}`);
          this.timeline.beginConnection();
          this._status = 1;
          if (signal.aborted) throw new Error("Huya FLV renewal timed out");
          this.armTimeout();
          const response = await fetch(url, { signal, credentials: "omit", cache: "no-store" });
          if (!response.ok || !response.body) throw new Error(`Huya FLV HTTP ${response.status}`);
          this._status = 2;
          this.reader = response.body.getReader();
          let lastProgress = Date.now();
          while (!this.stopped) {
            this.armTimeout();
            const { done, value } = await this.reader.read();
            if (this.stopped || done) break;
            const now = Date.now();
            const gap = now - lastChunkAt;
            maximumChunkGap = Math.max(maximumChunkGap, gap);
            networkBytes += value.length;
            if (gap >= 1_000) options.log(`flv-chunk-gap n=${connection} gap=${gap} bytes=${value.length}`);
            lastChunkAt = now;
            const previous = this.timeline.lastMediaTimestamp;
            const output = this.timeline.push(value);
            if (output.length) {
              const offset = this.offset;
              this.offset += output.length;
              this.onDataArrival(output.buffer as ArrayBuffer, offset, this.offset);
            }
            if (this.timeline.lastMediaTimestamp !== previous) {
              lastProgress = Date.now();
              if (connection > 0 && before !== null && !resumed) {
                resumed = true;
                options.log(`flv-resumed n=${connection} dts=${this.timeline.lastMediaTimestamp} dropped=${this.timeline.droppedTags}`);
                options.onContinuation();
              }
            }
            if (Date.now() - lastProgress > 20_000) throw new Error("Huya FLV made no forward progress");
          }
        } catch (error) {
          if (this.stopped) return;
          reason = error instanceof Error ? error.message : "Huya FLV connection failed";
          fatal = error instanceof HuyaFlvTimelineError;
        } finally {
          clearTimeout(this.timer);
          this.controller.abort();
          await this.reader?.cancel().catch(() => {});
          this.reader = undefined;
        }
        if (this.stopped) return;
        const advance = (this.timeline.lastMediaTimestamp ?? 0) - (before ?? 0);
        const healthy = advance >= 1_000 || (advance > 0 && Date.now() - started >= 30_000);
        failures = healthy ? 0 : failures + 1;
        options.log(`flv-boundary n=${connection} reason=${reason} advance=${advance} failures=${failures} bytes=${networkBytes} maxGap=${maximumChunkGap}`);
        if (fatal || failures >= 3) { this.fail(reason); return; }
        connection += 1;
        if (failures > 0) await new Promise<void>(resolve => {
          this.cancelRetry = resolve;
          this.retryTimer = setTimeout(resolve, failures * 1_000);
        });
        this.cancelRetry = undefined;
      }
    }
    private armTimeout(milliseconds = 8_000): void {
      clearTimeout(this.timer);
      this.timer = setTimeout(() => this.controller?.abort(), milliseconds);
    }
    private fail(message: string): void {
      this._status = 3;
      // mpegts.js declares LoaderErrors as an object, but runtime callbacks use
      // its string values. Keep the cast local to this upstream type mismatch.
      this.onError("Exception" as unknown as mpegts.LoaderErrors, { code: -1, msg: message });
    }
  };
}

function abortable<T>(pending: Promise<T>, signal: AbortSignal): Promise<T> {
  return new Promise<T>((resolve, reject) => {
    const abort = () => reject(new DOMException("Huya FLV request aborted", "AbortError"));
    signal.addEventListener("abort", abort, { once: true });
    pending.then(resolve, reject).finally(() => signal.removeEventListener("abort", abort));
    if (signal.aborted) abort();
  });
}
