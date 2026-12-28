import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { ErrorDetails, ErrorTypes, Events } from "hls.js";
import { PlaybackSupervisor, type PlaybackViewState } from "./playback-supervisor";
const mocks = vi.hoisted(() => ({ invoke: vi.fn(), handlers: new Map<string, (event: string, data: unknown) => void>() }));
vi.mock("mpegts.js", () => ({ default: { Events: {} } }));
vi.mock("@tauri-apps/api/core", () => ({ invoke: mocks.invoke }));
vi.mock("hls.js", async importOriginal => {
  const actual = await importOriginal<typeof import("hls.js")>();
  return { ...actual, default: class {
    static Events = actual.Events;
    static isSupported() { return true; }
    config: { progressive: boolean };
    constructor(config: { progressive: boolean }) { this.config = config; }
    on(event: string, callback: (event: string, data: unknown) => void) { mocks.handlers.set(event, callback); }
    attachMedia() {}
    destroy() {}
    stopLoad() {}
    startLoad() {}
  } };
});
let supervisor: PlaybackSupervisor;
let video: HTMLVideoElement;
let states: PlaybackViewState[];
const settle = async () => { for (let i = 0; i < 15; i++) await Promise.resolve(); };
beforeEach(() => {
  vi.useFakeTimers(); mocks.handlers.clear(); mocks.invoke.mockReset();
  vi.stubGlobal("window", Object.assign(new EventTarget(), { setInterval, clearInterval, setTimeout, clearTimeout }));
  vi.stubGlobal("document", Object.assign(new EventTarget(), { hidden: false }));
  vi.stubGlobal("navigator", { onLine: true });
  vi.stubGlobal("HTMLMediaElement", { HAVE_NOTHING: 0 });
  video = Object.assign(new EventTarget(), {
    pause: vi.fn(), load: vi.fn(), removeAttribute: vi.fn(), play: vi.fn().mockResolvedValue(undefined),
    classList: { add: vi.fn(), remove: vi.fn() }, currentTime: 0, readyState: 2, muted: true,
    buffered: { length: 0 }, videoWidth: 0, videoHeight: 0,
  }) as unknown as HTMLVideoElement;
  states = [];
  supervisor = new PlaybackSupervisor(video, state => states.push(state), () => {});
  mocks.invoke.mockImplementation(async command => command === "resolve_live_stream" ? {
    platform: "iptv", platformLabel: "IPTV", roomId: "News.us", sourceUrl: "iptv://channel/News.us",
    title: "News", anchor: "News", isLive: true, isReplay: false, url: "https://example.com/live.m3u8",
    format: "hls", iptvSessionId: 1, lineCount: 1, lineIndex: 0, lineOptions: [{ index: 0, label: "线路 1" }],
    qualityLabel: "自动", qualityOptions: [{value: 0, label: "自动"}],
  } : undefined);
});
afterEach(() => { supervisor.destroy(); vi.useRealTimers(); vi.unstubAllGlobals(); });

it("keeps IPTV startup pending until an actual media fragment is buffered", async () => {
  supervisor.start("iptv://channel/News.us"); await settle();
  mocks.handlers.get(Events.MANIFEST_PARSED)!(Events.MANIFEST_PARSED, {}); await settle();
  expect(video.play).not.toHaveBeenCalled();
  expect(states[states.length - 1].phase).toBe("connecting");
  mocks.handlers.get(Events.FRAG_BUFFERED)!(Events.FRAG_BUFFERED, {}); await settle();
  expect(video.play).toHaveBeenCalledOnce();
});

it("surfaces a real fragment failure during startup instead of waiting for the generic timeout", async () => {
  supervisor.start("iptv://channel/News.us"); await settle();
  mocks.handlers.get(Events.MANIFEST_PARSED)!(Events.MANIFEST_PARSED, {}); await settle();
  mocks.handlers.get(Events.ERROR)!(Events.ERROR, { fatal: true, type: ErrorTypes.NETWORK_ERROR,
    details: ErrorDetails.FRAG_LOAD_ERROR, response: { code: 403 }, error: new Error("IPTV HTTP 403：地区限制") });
  await settle();
  expect(states[states.length - 1].phase).toBe("recovering");
  expect(states[states.length - 1].detail).toContain("403");
});

it("can start from decoded progressive media before FRAG_BUFFERED completes", async () => {
  supervisor.start("iptv://channel/News.us"); await settle();
  mocks.handlers.get(Events.MANIFEST_PARSED)!(Events.MANIFEST_PARSED, {}); await settle();
  expect(video.play).not.toHaveBeenCalled();
  video.dispatchEvent(new Event("loadeddata")); await settle();
  expect(video.play).toHaveBeenCalledOnce();
});

it("seeks into an available progressive live range instead of waiting at time zero", async () => {
  supervisor.start("iptv://channel/News.us"); await settle();
  mocks.handlers.get(Events.MANIFEST_PARSED)!(Events.MANIFEST_PARSED, {}); await settle();
  Object.assign(video, { currentTime: 0, buffered: { length: 1, start: () => 162, end: () => 163.7 } });
  mocks.handlers.get(Events.BUFFER_APPENDED)!(Events.BUFFER_APPENDED, { type: "video" }); await settle();
  expect(video.currentTime).toBeGreaterThan(162);
  expect(video.play).toHaveBeenCalledOnce();
});

it("does not play the next channel when a ready session is replaced in the same tick", async () => {
  supervisor.start("iptv://channel/News.us");
  await settle();
  mocks.handlers.get(Events.FRAG_BUFFERED)!(Events.FRAG_BUFFERED, {});
  supervisor.start("iptv://channel/Other.us");
  await settle();
  expect(video.play).not.toHaveBeenCalled();
  mocks.handlers.get(Events.FRAG_BUFFERED)!(Events.FRAG_BUFFERED, {});
  await settle();
  expect(video.play).toHaveBeenCalledOnce();
});

it("discards a resolver result from before the network went offline", async () => {
  let finish!: (value: unknown) => void;
  mocks.invoke.mockImplementationOnce(() => new Promise(resolve => { finish = resolve; }));
  supervisor.start("iptv://channel/News.us");
  window.dispatchEvent(new Event("offline"));
  window.dispatchEvent(new Event("online"));
  await settle();
  mocks.handlers.get(Events.FRAG_BUFFERED)!(Events.FRAG_BUFFERED, {});
  await settle();
  finish({ url: null, title: "stale" });
  await settle();
  expect(states[states.length - 1].phase).toBe("playing");
  expect(video.play).toHaveBeenCalledOnce();
});

it("cancels metadata listeners and deadlines when stopping during replay startup", async () => {
  mocks.invoke.mockResolvedValueOnce({
    platform: "iptv", format: "hls", isReplay: true, isLive: false,
    url: "https://example.com/replay.m3u8", startPositionSeconds: 120,
  });
  Object.assign(video, { readyState: 0 });
  vi.stubGlobal("HTMLMediaElement", { HAVE_METADATA: 1, HAVE_NOTHING: 0 });
  const remove = vi.spyOn(video, "removeEventListener");
  const timers = vi.getTimerCount();
  supervisor.start("iptv://channel/News.us");
  await settle();
  mocks.handlers.get(Events.FRAG_BUFFERED)!(Events.FRAG_BUFFERED, {});
  await settle();
  supervisor.stop();
  await settle();
  expect(remove).toHaveBeenCalledWith("loadedmetadata", expect.any(Function));
  expect(vi.getTimerCount()).toBe(timers);
  video.dispatchEvent(new Event("loadedmetadata"));
  await settle();
  expect(video.currentTime).toBe(0);
  expect(video.play).not.toHaveBeenCalled();
});

it("ignores late autoplay rejection instead of muting the replacement channel", async () => {
  video.muted = false;
  let deny!: (error: Error) => void;
  vi.mocked(video.play).mockImplementationOnce(() => new Promise((_, reject) => { deny = reject; }));
  supervisor.start("iptv://channel/News.us");
  await settle();
  mocks.handlers.get(Events.FRAG_BUFFERED)!(Events.FRAG_BUFFERED, {});
  await settle();
  supervisor.start("iptv://channel/Other.us");
  deny(new DOMException("blocked", "NotAllowedError"));
  await settle();
  expect(video.muted).toBe(false);
  expect(video.play).toHaveBeenCalledOnce();
});

it("repairs four fatal HLS errors locally before requesting a new stream", async () => {
  supervisor.start("iptv://channel/News.us");
  await settle();
  mocks.handlers.get(Events.FRAG_BUFFERED)!(Events.FRAG_BUFFERED, {});
  await settle();
  const fail = () => mocks.handlers.get(Events.ERROR)!(Events.ERROR, {
    fatal: true, type: ErrorTypes.NETWORK_ERROR, details: ErrorDetails.FRAG_LOAD_ERROR,
  });
  for (let i = 0; i < 4; i++) {
    fail();
    await settle();
  }
  expect(states[states.length - 1].phase).toBe("playing");
  expect(video.play).toHaveBeenCalledTimes(5);
  fail();
  expect(states[states.length - 1].phase).toBe("recovering");
});

async function pendingHlsPlay(play = new Promise<void>(() => {})) {
  mocks.invoke.mockResolvedValueOnce({
    platform: "douyin", format: "hls", isLive: true, url: "https://example.com/live.m3u8",
    qualityOptions: [{ value: 480, label: "480p" }], lineCount: 1,
  });
  vi.mocked(video.play).mockReturnValueOnce(play);
  supervisor.start("https://live.douyin.com/123456");
  await settle();
  mocks.handlers.get(Events.MANIFEST_PARSED)!(Events.MANIFEST_PARSED, {});
  await settle();
  expect(video.play).toHaveBeenCalledOnce();
  return mocks.handlers.get(Events.ERROR)!;
}

it("retains the first unsupported codec error through pending play and permits manual quality change", async () => {
  const fail = await pendingHlsPlay();
  fail(Events.ERROR, { fatal: true, type: ErrorTypes.MEDIA_ERROR,
    details: ErrorDetails.BUFFER_ADD_CODEC_ERROR, error: new DOMException("unsupported", "NotSupportedError") });
  fail(Events.ERROR, { fatal: true, type: ErrorTypes.MEDIA_ERROR, details: ErrorDetails.BUFFER_APPEND_ERROR });
  await settle();
  await vi.advanceTimersByTimeAsync(30000);
  video.dispatchEvent(new Event("error"));
  expect(states[states.length - 1]?.phase).toBe("error");
  expect(states[states.length - 1]?.detail).toContain("bufferAddCodecError");
  supervisor.selectQuality(480);
  await settle();
  expect(states[states.length - 1]?.phase).toBe("connecting");
  fail(Events.ERROR, { fatal: true, type: ErrorTypes.NETWORK_ERROR, details: ErrorDetails.FRAG_LOAD_ERROR });
  await settle();
  expect(states[states.length - 1]?.phase).toBe("connecting");
});

it("retries a fatal network failure during play with its HTTP status", async () => {
  const fail = await pendingHlsPlay();
  fail(Events.ERROR, { fatal: true, type: ErrorTypes.NETWORK_ERROR,
    details: ErrorDetails.FRAG_LOAD_ERROR, response: { code: 502 } });
  await settle();
  expect(states[states.length - 1]?.phase).toBe("recovering");
  expect(states[states.length - 1]?.detail).toContain("502");
});

it("allows one WebKit decode reset but reports repeated startup decode failures", async () => {
  const fail = await pendingHlsPlay();
  const reset = { fatal: false, type: ErrorTypes.MEDIA_ERROR, details: ErrorDetails.MEDIA_SOURCE_REQUIRES_RESET,
    error: new Error("Media failed to decode") };
  fail(Events.ERROR, reset);
  await settle();
  expect(states[states.length - 1]?.phase).toBe("connecting");
  fail(Events.ERROR, reset);
  await settle();
  expect(states[states.length - 1]?.detail).toContain("解码");
});

it("preserves WebKit's decode failure when closing MediaSource aborts play", async () => {
  let abort!: (error: Error) => void;
  const fail = await pendingHlsPlay(new Promise<void>((_, reject) => { abort = reject; }));
  fail(Events.ERROR, { fatal: false, type: ErrorTypes.MEDIA_ERROR,
    details: ErrorDetails.MEDIA_SOURCE_REQUIRES_RESET, error: new Error("Media failed to decode") });
  abort(new DOMException("The operation was aborted.", "AbortError"));
  await settle();
  expect(states[states.length - 1].phase).toBe("error");
  expect(states[states.length - 1].detail).toContain("mediaSourceRequiresReset");
});

it("explains a scrambled broadcaster source without connecting or retrying", async () => {
  supervisor.start("https://tv.cctv.com/live/cctv1/");
  await vi.advanceTimersByTimeAsync(30000);
  expect(states[states.length - 1]).toMatchObject({ phase: "error", blocked: true });
  expect(states[states.length - 1].detail).toContain("加密");
  expect(mocks.invoke).not.toHaveBeenCalled();
});

it("tries every line under one steady notice before the first picture", async () => {
  mocks.invoke.mockImplementation(async (command, args) => command === "resolve_live_stream" ? {
    platform: "iptv", platformLabel: "IPTV", roomId: "News.us", sourceUrl: "iptv://channel/News.us",
    title: "News", anchor: "News", isLive: true, isReplay: false, url: "https://example.com/live.m3u8",
    format: "hls", iptvSessionId: 1, lineCount: 3, lineIndex: args.lineIndex % 3, lineOptions: [],
    qualityLabel: "自动", qualityOptions: [],
  } : undefined);
  const fail = () => mocks.handlers.get(Events.ERROR)!(Events.ERROR, { fatal: true, type: ErrorTypes.NETWORK_ERROR,
    details: ErrorDetails.MANIFEST_LOAD_ERROR, error: new Error("HTTP 403") });
  supervisor.start("iptv://channel/News.us"); await settle();
  states.length = 0;
  fail(); await settle(); await vi.advanceTimersByTimeAsync(0); await settle();
  fail(); await settle(); await vi.advanceTimersByTimeAsync(0); await settle();
  expect(new Set(states.map(state => `${state.phase}|${state.headline}`))).toEqual(new Set(["recovering|正在建立播放"]));
  expect(states[states.length - 1].detail).toBe("线路 2 无法连接 · 正在尝试线路 3");
  mocks.handlers.get(Events.FRAG_BUFFERED)!(Events.FRAG_BUFFERED, {}); await settle();
  expect(states[states.length - 1].phase).toBe("playing");
});
