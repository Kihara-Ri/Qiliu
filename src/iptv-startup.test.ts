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
