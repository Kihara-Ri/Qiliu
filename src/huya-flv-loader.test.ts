import { afterEach, expect, it, vi } from "vitest";
import { createHuyaFlvLoader } from "./huya-flv-loader";
import { bytes, flv, tag } from "./test-utils/flv";

const key = (t: number) => tag(9, t, [0x17, 1, 0, 0, 0, 7]);
const delta = (t: number) => tag(9, t, [0x27, 1, 0, 0, 0, 8]);
const url = "https://hs.flv.huya.com/src/same-stream.flv?token=old";
const renewed = "https://hs.flv.huya.com/src/same-stream.flv?token=fresh";
const settle = async () => { for (let n = 0; n < 40; n++) await Promise.resolve(); };
afterEach(() => { vi.unstubAllGlobals(); vi.useRealTimers(); });

it("renews an EOF connection at the last keyframe and emits one continuous FLV byte stream", async () => {
  const arrivals: Uint8Array[] = []; const offsets: number[] = [];
  const fetches: string[] = []; 
  vi.stubGlobal("fetch", async (input: string) => {
    fetches.push(String(input));
    return new Response(new ReadableStream<Uint8Array>({ start(c) {
      if (fetches.length === 1) { c.enqueue(flv(key(1000), delta(1040))); c.close(); }
      else { c.enqueue(flv(key(1000), delta(1040), delta(1080))); }
    } }));
  });
  let continuations = 0;
  const Loader = createHuyaFlvLoader({ renew: async () => renewed,
    log: () => {}, onContinuation: () => continuations++ });
  const loader = new Loader();
  let complete = false; const errors: unknown[] = [];
  loader.onDataArrival = (chunk, start) => { arrivals.push(new Uint8Array(chunk)); offsets.push(start); };
  loader.onComplete = () => { complete = true; };
  loader.onError = (...args) => errors.push(args);
  loader.open({ url }, { from: 0, to: -1 });
  await settle();
  expect(fetches).toHaveLength(2);
  expect(new URL(fetches[1]).searchParams.get("token")).toBe("fresh");
  expect(new URL(fetches[1]).searchParams.get("startPts")).toBe("1000");
  expect(bytes(...arrivals)).toEqual(bytes(flv(key(1000), delta(1040)), delta(1080)));
  expect(offsets).toEqual([0, flv(key(1000), delta(1040)).length]);
  expect(continuations).toBe(1);
  expect(complete).toBe(false);
  expect(errors).toEqual([]);
  loader.destroy();
});

it("does not deliver stale renewal data after a player is stopped", async () => {
  let finish!: (url: string) => void;
  let fetches = 0;
  vi.stubGlobal("fetch", async () => { fetches++; return new Response(flv(key(1000))); });
  const Loader = createHuyaFlvLoader({ renew: () => new Promise(r => { finish = r; }), log: () => {}, onContinuation: () => {} });
  const loader = new Loader(); loader.open({ url }, { from: 0, to: -1 });
  await settle(); loader.destroy(); finish(renewed); await settle();
  expect(fetches).toBe(1);
});

it("escalates an incompatible renewed stream instead of silently switching room or codec", async () => {
  vi.stubGlobal("fetch", async () => new Response(flv(key(1000))));
  const Loader = createHuyaFlvLoader({ renew: async () => renewed.replace('same-stream', 'other-stream'), log: () => {}, onContinuation: () => {} });
  const loader = new Loader(); const errors: string[] = [];
  loader.onError = (_kind, info) => errors.push(info.msg);
  loader.open({ url }, { from: 0, to: -1 }); await settle();
  expect(errors).toHaveLength(1); expect(errors[0]).toMatch(/identity/i); loader.destroy();
});

it("bounds retries when the CDN returns EOF without any new media", async () => {
  vi.useFakeTimers(); let fetches = 0;
  vi.stubGlobal("fetch", async () => { fetches++; return new Response(flv(key(1000))); });
  const Loader = createHuyaFlvLoader({ renew: async () => renewed, log: () => {}, onContinuation: () => {} });
  const loader = new Loader(); const errors: string[] = [];
  loader.onError = (_kind, info) => errors.push(info.msg);
  loader.open({ url }, { from: 0, to: -1 }); await settle();
  await vi.advanceTimersByTimeAsync(30_000);
  expect(fetches).toBeLessThanOrEqual(5);
  expect(errors).toHaveLength(1); loader.destroy();
});

it("retries a connection whose body stops producing bytes without ending MSE", async () => {
  vi.useFakeTimers(); let fetches = 0;
  vi.stubGlobal("fetch", async (_input: string, init: RequestInit) => {
    fetches++;
    return new Response(new ReadableStream<Uint8Array>({ start(c) {
      c.enqueue(flv(key(fetches === 1 ? 1000 : 2000)));
      init.signal?.addEventListener("abort", () => c.error(new DOMException("aborted", "AbortError")));
    } }));
  });
  const Loader = createHuyaFlvLoader({ renew: async () => renewed, log: () => {}, onContinuation: () => {} });
  const loader = new Loader(); let complete = false; loader.onComplete = () => { complete = true; };
  loader.open({ url }, { from: 0, to: -1 }); await settle();
  await vi.advanceTimersByTimeAsync(9_100);
  expect(fetches).toBe(2); expect(complete).toBe(false); loader.destroy();
});

it("allows metadata renewal its own deadline before starting the media connect timeout", async () => {
  vi.useFakeTimers(); let fetches = 0;
  vi.stubGlobal("fetch", async (_input: string, init: RequestInit) => {
    fetches++;
    if (fetches === 1) return new Response(flv(key(1000)));
    return new Response(new ReadableStream<Uint8Array>({ start(c) {
      c.enqueue(flv(key(1000), key(2000)));
      init.signal?.addEventListener("abort", () => c.error(new DOMException("aborted", "AbortError")));
    } }));
  });
  const Loader = createHuyaFlvLoader({ renew: () => new Promise(resolve => setTimeout(() => resolve(renewed), 9_000)), log: () => {}, onContinuation: () => {} });
  const loader = new Loader(); const errors: string[] = [];
  loader.onError = (_kind, info) => errors.push(info.msg);
  loader.open({ url }, { from: 0, to: -1 }); await settle();
  await vi.advanceTimersByTimeAsync(10_000);
  expect(fetches).toBe(2); expect(errors).toEqual([]); loader.destroy();
});
