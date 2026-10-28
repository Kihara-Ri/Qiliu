import { beforeEach, describe, expect, it, vi } from "vitest";
import type { HlsConfig, LoaderCallbacks, LoaderContext, LoaderConfiguration } from "hls.js";
import { iptvHlsConfig } from "./iptv-hls-loader";
const { invoke } = vi.hoisted(() => ({ invoke: vi.fn() }));
vi.mock("@tauri-apps/api/core", () => ({ invoke, Channel: class {
  onmessage: (message: unknown) => void = () => {};
} }));

function setup(responseType: "text" | "arraybuffer" = "text") {
  const LoaderClass = iptvHlsConfig(7).loader!;
  const loader = new LoaderClass({} as HlsConfig);
  const callbacks = { onSuccess: vi.fn(), onError: vi.fn(), onTimeout: vi.fn() } satisfies LoaderCallbacks<LoaderContext>;
  const context: LoaderContext = { type: "manifest" as LoaderContext["type"], url: "https://example.com/live.m3u8", responseType };
  return { loader, callbacks, context };
}
beforeEach(() => { invoke.mockReset(); });
describe("IPTV HLS loader", () => {
  it("returns the final redirect URL for relative playlist resolution", async () => {
    invoke.mockResolvedValue({ url: "https://cdn.example.com/live/index.m3u8", data: btoa("#EXTM3U\nsegment.ts") });
    const { loader, callbacks, context } = setup();
    loader.load(context, { timeout: 1000 } as LoaderConfiguration, callbacks);
    await vi.waitFor(() => expect(callbacks.onSuccess).toHaveBeenCalled());
    expect(callbacks.onSuccess.mock.calls[0][0]).toEqual({ url: "https://cdn.example.com/live/index.m3u8", data: "#EXTM3U\nsegment.ts" });
    loader.destroy();
  });
  it("fetches binary segments and forwards exclusive byte ranges", async () => {
    invoke.mockResolvedValue({ url: "https://example.com/seg.ts", data: "AAEC/w==" });
    const { loader, callbacks, context } = setup("arraybuffer");
    context.rangeStart = 4; context.rangeEnd = 8;
    loader.load(context, { timeout: 1000 } as LoaderConfiguration, callbacks);
    await vi.waitFor(() => expect(callbacks.onSuccess).toHaveBeenCalled());
    expect(invoke).toHaveBeenCalledWith("read_iptv_resource", expect.objectContaining({ sessionId: 7, rangeStart: 4, rangeEnd: 8 }));
    expect(new Uint8Array(callbacks.onSuccess.mock.calls[0][0].data as ArrayBuffer)).toEqual(new Uint8Array([0, 1, 2, 255]));
    loader.destroy();
  });
  it("treats HLS ordinary fragment 0/0 range sentinels as a full resource request", async () => {
    invoke.mockResolvedValue({ url: "https://example.com/seg.ts", data: "AAEC/w==" });
    const { loader, callbacks, context } = setup("arraybuffer");
    context.rangeStart = 0; context.rangeEnd = 0;
    loader.load(context, { timeout: 1000 } as LoaderConfiguration, callbacks);
    await vi.waitFor(() => expect(callbacks.onSuccess).toHaveBeenCalled());
    expect(invoke).toHaveBeenCalledWith("read_iptv_resource", expect.objectContaining({ rangeStart: null, rangeEnd: null }));
    loader.destroy();
  });
  it("preserves the stats object captured by HLS before load", async () => {
    invoke.mockResolvedValue({ url: "https://example.com/seg.ts", data: "AAEC/w==" });
    const { loader, callbacks, context } = setup("arraybuffer");
    const captured = loader.stats;
    loader.load(context, { timeout: 1000 } as LoaderConfiguration, callbacks);
    expect(loader.stats).toBe(captured);
    expect(captured.aborted).toBe(false);
    await vi.waitFor(() => expect(callbacks.onSuccess).toHaveBeenCalled());
    expect(captured.loaded).toBe(4);
    expect(captured.loading.first).toBe(captured.loading.start);
    loader.destroy();
  });
  it("does not mark successful fragments aborted when HLS destroys their loader", async () => {
    invoke.mockResolvedValue({ url: "https://example.com/seg.ts", data: "AAEC/w==" });
    const { loader, callbacks, context } = setup("arraybuffer");
    const stats = loader.stats;
    callbacks.onSuccess.mockImplementation(() => { loader.destroy(); });
    loader.load(context, { timeout: 1000 } as LoaderConfiguration, callbacks);
    await vi.waitFor(() => expect(callbacks.onSuccess).toHaveBeenCalled());
    expect(stats.loaded).toBe(4);
    expect(stats.aborted).toBe(false);
  });
  it("ignores late results after cancellation", async () => {
    let finish!: (value: unknown) => void;
    invoke.mockImplementation(() => new Promise(resolve => { finish = resolve; }));
    const { loader, callbacks, context } = setup();
    loader.load(context, { timeout: 1000 } as LoaderConfiguration, callbacks);
    loader.abort();
    finish({ url: context.url, data: btoa("#EXTM3U") });
    await Promise.resolve();
    expect(callbacks.onSuccess).not.toHaveBeenCalled();
    expect(loader.stats.aborted).toBe(true);
  });
  it("reports a backend rejection as a load error", async () => {
    invoke.mockRejectedValue("IPTV HTTP 403");
    const { loader, callbacks, context } = setup();
    loader.load(context, { timeout: 1000 } as LoaderConfiguration, callbacks);
    await vi.waitFor(() => expect(callbacks.onError).toHaveBeenCalled());
    expect(callbacks.onError.mock.calls[0][0]).toMatchObject({ code: 403 });
    loader.destroy();
  });
  it("delivers media chunks before a slow segment has finished downloading", async () => {
    let finish!: (response: unknown) => void;
    invoke.mockImplementation(() => new Promise(resolve => { finish = resolve; }));
    const { loader, callbacks, context } = setup("arraybuffer");
    const progress = vi.fn();
    context.type = "media-fragment" as LoaderContext["type"];
    loader.load(context, { timeout: 1000, highWaterMark: 131072 } as LoaderConfiguration, { ...callbacks, onProgress: progress });
    const channel = invoke.mock.calls[0][1].onChunk;
    expect(channel).toBeDefined();
    channel.onmessage({ data: "AAEC/w==", loaded: 4, total: 8 });
    expect(progress).toHaveBeenCalledOnce();
    expect(callbacks.onSuccess).not.toHaveBeenCalled();
    channel.onmessage({ data: "AAEC/w==", loaded: 8, total: 8 });
    finish({ url: context.url, data: "", streamed: true });
    await Promise.resolve();
    expect(callbacks.onSuccess).not.toHaveBeenCalled();
    channel.onmessage({ data: "", loaded: 8, total: 8, done: true });
    await vi.waitFor(() => expect(callbacks.onSuccess).toHaveBeenCalled());
    expect(loader.stats.loaded).toBe(8);
    expect((callbacks.onSuccess.mock.calls[0][0].data as ArrayBuffer).byteLength).toBe(0);
    loader.destroy();
  });

  it("ignores streamed chunks after aborting a segment", () => {
    invoke.mockImplementation(() => new Promise(() => {}));
    const { loader, callbacks, context } = setup("arraybuffer");
    const progress = vi.fn();
    context.type = "media-fragment" as LoaderContext["type"];
    loader.load(context, { timeout: 1000, highWaterMark: 131072 } as LoaderConfiguration, { ...callbacks, onProgress: progress });
    const channel = invoke.mock.calls[0][1].onChunk;
    expect(channel).toBeDefined();
    loader.abort();
    channel.onmessage({ data: "AAEC/w==", loaded: 4, total: 8 });
    expect(progress).not.toHaveBeenCalled();
  });

  it("delivers an AES-128 fragment as one complete ciphertext buffer", async () => {
    invoke.mockResolvedValue({ url: "https://example.com/encrypted.ts", data: "AAEC/w==" });
    const { loader, callbacks, context } = setup("arraybuffer");
    context.type = "media-fragment" as LoaderContext["type"];
    Object.assign(context, { frag: { decryptdata: { method: "AES-128" } } });
    const progress = vi.fn();
    loader.load(context, { timeout: 1000, highWaterMark: 131072 } as LoaderConfiguration, { ...callbacks, onProgress: progress });
    await vi.waitFor(() => expect(callbacks.onSuccess).toHaveBeenCalled());
    expect(invoke.mock.calls[0][1].streaming).toBe(false);
    expect(progress).toHaveBeenCalledOnce();
    expect(new Uint8Array(progress.mock.calls[0][2])).toEqual(new Uint8Array([0,1,2,255]));
    loader.destroy();
  });

});
