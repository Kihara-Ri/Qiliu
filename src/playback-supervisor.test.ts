import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { invoke } from "@tauri-apps/api/core";
import mpegts from "mpegts.js";
import { PlaybackSupervisor, type PlaybackStats } from "./playback-supervisor";

vi.mock("@tauri-apps/api/core", () => ({ invoke: vi.fn() }));
vi.mock("mpegts.js", () => ({ default: {
  createPlayer: vi.fn(),
  Events: { ERROR: "error", MEDIA_INFO: "media_info", STATISTICS_INFO: "stats", LOADING_COMPLETE: "complete" },
} }));
vi.mock("hls.js", async (importOriginal) => ({
  ...await importOriginal<typeof import("hls.js")>(), default: { isSupported: vi.fn(() => true) },
}));

let supervisor: PlaybackSupervisor;
let samples: PlaybackStats[];
let video: HTMLVideoElement;
let ahead: number;
const stream = (qn = 10000, line = 0) => ({
  platform: "bilibili", platformLabel: "Bilibili", sourceUrl: "https://live.bilibili.com/4420009",
  roomId: "4420009", anchor: "主播", title: "直播", avatarUrl: "",
  url: "https://test.bilivideo.com/live.flv", isLive: true, isReplay: false,
  format: "flv", bitrate: 0, qualityLabel: `QN ${qn}`,
  qualityOptions: [{ value: 0, label: "自动" }, { value: 400, label: "蓝光" }],
  lineIndex: line, lineCount: 2, lineName: `cdn-${line}`,
  lineOptions: [{ index: 0, label: "线路 1" }, { index: 1, label: "线路 2" }],
});
const settle = async () => { for (let i = 0; i < 10; i++) await Promise.resolve(); };

beforeEach(() => {
  vi.useFakeTimers();
  vi.stubGlobal("window", Object.assign(new EventTarget(), {
    setInterval, clearInterval, setTimeout, clearTimeout,
  }));
  vi.stubGlobal("document", Object.assign(new EventTarget(), { hidden: false }));
  vi.stubGlobal("navigator", { onLine: true });
  vi.stubGlobal("HTMLMediaElement", { HAVE_NOTHING: 0 });
  ahead = 0;
  video = Object.assign(new EventTarget(), {
    pause: vi.fn(), load: vi.fn(), removeAttribute: vi.fn(),
    classList: { add: vi.fn(), remove: vi.fn() },
    play: vi.fn().mockResolvedValue(undefined), src: "blob:test", readyState: 2,
    currentTime: 0, videoWidth: 1920, videoHeight: 1080,
    buffered: { length: 1, start: () => 0, end: () => ahead },
    getVideoPlaybackQuality: () => ({ totalVideoFrames: 100, droppedVideoFrames: 0 }),
  }) as unknown as HTMLVideoElement;
  samples = [];
  supervisor = new PlaybackSupervisor(video, () => {}, stats => samples.push(stats));
  vi.spyOn(supervisor as unknown as { playUrl: () => Promise<void> }, "playUrl").mockResolvedValue();
  vi.mocked(invoke).mockResolvedValue(stream());
});
afterEach(() => { supervisor.destroy(); vi.unstubAllGlobals(); vi.clearAllMocks(); vi.useRealTimers(); });

it("starts resolving immediately and clears old measurements while switching quality", async () => {
  supervisor.start("https://live.bilibili.com/4420009");
  expect(invoke).toHaveBeenCalledOnce();
  expect(samples[samples.length - 1]).toMatchObject({ active: false, connecting: true });
  await settle();
  expect(samples[samples.length - 1]).toMatchObject({ active: true, connecting: false, qualityLabel: "QN 10000" });
  let finish!: (value: unknown) => void;
  vi.mocked(invoke).mockImplementationOnce(() => new Promise(resolve => { finish = resolve; }));
  supervisor.selectQuality(400);
  expect(samples[samples.length - 1]).toMatchObject({ active: false, connecting: true, resolution: "" });
  finish(stream(400));
  await settle();
  expect(samples[samples.length - 1]).toMatchObject({ connecting: false, qualityLabel: "QN 400", selectedQualityValue: 400 });
  const pending = samples.find(sample => sample.active && sample.connecting);
  expect(pending).toMatchObject({ resolution: "", frameRate: null, bufferedSeconds: null });
});

it("publishes the server applied line immediately after switching", async () => {
  supervisor.start("https://live.bilibili.com/4420009");
  await settle();
  vi.mocked(invoke).mockResolvedValueOnce(stream(10000, 1));
  supervisor.selectLine(1);
  await settle();
  expect(samples[samples.length - 1]).toMatchObject({ connecting: false, selectedLineIndex: 1, lineLabel: "cdn-1 · 2/2" });
});

it("keeps downloading through an underflow and resumes only with a usable reserve", async () => {
  supervisor.start(stream().sourceUrl);
  await settle();
  vi.advanceTimersByTime(1_001);
  video.dispatchEvent(new Event("waiting"));
  expect(video.pause).toHaveBeenCalled();
  ahead = 0.3;
  vi.advanceTimersByTime(1_000);
  expect(video.play).not.toHaveBeenCalled();
  ahead = 4;
  vi.advanceTimersByTime(250);
  expect(video.play).toHaveBeenCalledOnce();
  expect(invoke).toHaveBeenCalledOnce();
});

it("does not interrupt healthy playback for a network stalled event", async () => {
  supervisor.start(stream().sourceUrl);
  await settle();
  vi.mocked(video.pause).mockClear();
  ahead = 5;
  vi.advanceTimersByTime(1_001);
  video.dispatchEvent(new Event("stalled"));
  vi.advanceTimersByTime(1_000);
  expect(video.pause).not.toHaveBeenCalled();
  expect(video.play).not.toHaveBeenCalled();
});

it("does not resume a refill after the user pauses or stops", async () => {
  supervisor.start(stream().sourceUrl);
  await settle();
  vi.advanceTimersByTime(1_001);
  video.dispatchEvent(new Event("waiting"));
  await supervisor.togglePause();
  ahead = 5;
  vi.advanceTimersByTime(1_000);
  expect(video.play).not.toHaveBeenCalled();
  supervisor.stop();
  vi.advanceTimersByTime(15_000);
  expect(video.play).not.toHaveBeenCalled();
});

it("recovers a dead connection instead of waiting indefinitely for refill", async () => {
  supervisor.start(stream().sourceUrl);
  await settle();
  vi.advanceTimersByTime(1_001);
  video.dispatchEvent(new Event("waiting"));
  await vi.advanceTimersByTimeAsync(12_100);
  expect(vi.mocked(invoke).mock.calls.filter(([name]: [string, ...unknown[]]) => name !== "playback_log")).toHaveLength(2);
  expect(video.play).not.toHaveBeenCalled();
});

it("resumes from downloaded frames beyond a timestamp gap without reconnecting", async () => {
  supervisor.start(stream().sourceUrl);
  await settle();
  video.currentTime = 5;
  Object.assign(video, { buffered: {
    length: 2, start: (i: number) => [0, 5.2][i], end: (i: number) => [5, 10][i],
  } });
  vi.advanceTimersByTime(1_001);
  video.dispatchEvent(new Event("waiting"));
  vi.advanceTimersByTime(250);
  expect(video.currentTime).toBeCloseTo(5.25);
  expect(video.play).toHaveBeenCalledOnce();
  expect(invoke).toHaveBeenCalledOnce();
});

it("does not mistake separate short ranges for four seconds of playable buffer", async () => {
  supervisor.start(stream().sourceUrl);
  await settle();
  video.currentTime = 5;
  Object.assign(video, { buffered: {
    length: 3, start: (i: number) => [0, 5.2, 9][i], end: (i: number) => [5, 7, 11][i],
  } });
  vi.advanceTimersByTime(1_001);
  video.dispatchEvent(new Event("waiting"));
  vi.advanceTimersByTime(250);
  expect(video.currentTime).toBe(5);
  expect(video.play).not.toHaveBeenCalled();
  vi.advanceTimersByTime(11_750);
  expect(video.currentTime).toBeCloseTo(5.25);
  expect(video.play).toHaveBeenCalledOnce();
  expect(invoke).toHaveBeenCalledOnce();
});

it("uses actual downloaded ranges for stall recovery, not a broader seekable timeline", async () => {
  supervisor.start(stream().sourceUrl);
  await settle();
  video.currentTime = 5;
  Object.assign(video, {
    buffered: { length: 2, start: (i: number) => [0, 18][i], end: (i: number) => [5, 20][i] },
    seekable: { length: 1, start: () => 0, end: () => 20 },
  });
  vi.advanceTimersByTime(15_000);
  expect(video.currentTime).toBeCloseTo(18.05);
  expect(video.play).toHaveBeenCalledOnce();
});

it("opens Huya through the FLV resolver without depending on HLS playlist availability", async () => {
  vi.mocked(invoke).mockImplementation(async (command) => {
    if (command === "resolve_huya_hls_stream") throw new Error("HLS CDN 403");
    return huyaStream();
  });
  supervisor.start("https://www.huya.com/691406");
  await settle();
  expect(invoke).toHaveBeenCalledWith("resolve_live_stream", {
    source: "https://www.huya.com/691406", lineIndex: 0, bitrate: 0,
  });
  expect(samples[samples.length - 1]).toMatchObject({ live: true, platform: "huya", connecting: false });
});

async function stalledHls(target: number | null) {
  vi.mocked(invoke).mockResolvedValue({ ...huyaStream(), format: "hls" });
  supervisor.start(huyaStream().sourceUrl);
  await settle();
  video.currentTime = 159.99;
  Object.assign(video, {
    buffered: { length: 1, start: () => 156.03, end: () => 159.99 },
  });
  video.dispatchEvent(new Event("timeupdate"));
  const hls = { liveSyncPosition: target, startLoad: vi.fn(), destroy: vi.fn() };
  Object.assign(supervisor, { hls });
  return hls;
}

it.each([158.03, 159.99, 160.1, null, NaN])(
  "does not replay buffered HLS footage when the sync point is stale or unusable (%s)",
  async target => {
    const hls = await stalledHls(target);
    vi.advanceTimersByTime(15_000);
    expect(video.currentTime).toBe(159.99);
    expect(hls.startLoad).not.toHaveBeenCalled();
    expect(video.play).not.toHaveBeenCalled();
  },
);

it("reconnects a stalled HLS session within its deadline instead of replaying old frames", async () => {
  await stalledHls(158.03);
  await vi.advanceTimersByTimeAsync(33_000);
  expect(video.currentTime).toBe(159.99);
  expect(vi.mocked(invoke).mock.calls.filter(([name]) => name === "resolve_live_stream")).toHaveLength(2);
});

it("still catches up when HLS has a newer live position", async () => {
  const hls = await stalledHls(164);
  vi.advanceTimersByTime(15_000);
  expect(video.currentTime).toBe(164);
  expect(hls.startLoad).toHaveBeenCalledWith(164);
  expect(video.play).toHaveBeenCalledOnce();
});

it("does not count backward live seeks or replayed media time as new progress", async () => {
  await stalledHls(158.03);
  const progress = supervisor as unknown as { lastAdvanceAt: number; softRecoveryAt: number };
  const advancedAt = progress.lastAdvanceAt;
  progress.softRecoveryAt = Date.now();
  vi.advanceTimersByTime(500);
  video.currentTime = 158.03;
  video.dispatchEvent(new Event("timeupdate"));
  video.currentTime = 159;
  video.dispatchEvent(new Event("timeupdate"));
  expect(progress.lastAdvanceAt).toBe(advancedAt);
  expect(progress.softRecoveryAt).not.toBe(0);
  video.currentTime = 160.1;
  video.dispatchEvent(new Event("timeupdate"));
  expect(progress.lastAdvanceAt).toBe(Date.now());
  expect(progress.softRecoveryAt).toBe(0);
});

it("allows replay progress to resume after seeking backward", async () => {
  vi.mocked(invoke).mockResolvedValue({ ...huyaStream(), isLive: false, isReplay: true, format: "hls" });
  supervisor.start(huyaStream().sourceUrl);
  await settle();
  video.currentTime = 160;
  video.dispatchEvent(new Event("timeupdate"));
  vi.advanceTimersByTime(500);
  video.currentTime = 30;
  video.dispatchEvent(new Event("timeupdate"));
  const progress = supervisor as unknown as { lastMediaTime: number; lastAdvanceAt: number };
  expect(progress.lastMediaTime).toBe(30);
  expect(progress.lastAdvanceAt).toBe(Date.now());
});

function huyaStream() {
  return { ...stream(), platform: "huya", sourceUrl: "https://www.huya.com/196645", roomId: "196645" };
}
function warmVideo() {
  const next = Object.assign(new EventTarget(), {
    id: "", paused: false, muted: true, volume: 0.7,
    removeAttribute: vi.fn(), remove: vi.fn(), pause: vi.fn(), load: vi.fn(),
    classList: { add: vi.fn(), remove: vi.fn() },
    currentTime: 0, buffered: { length: 1, start: () => 0, end: () => 2 },
    play: vi.fn(),
  }) as unknown as HTMLVideoElement;
  vi.mocked(next.play).mockImplementation(async () => { next.dispatchEvent(new Event("playing")); });
  return next;
}
function setupWarmPlayer(next: HTMLVideoElement) {
  const handlers = new Map<string, (...args: unknown[]) => void>();
  const player = { on: vi.fn((event, cb) => handlers.set(event, cb)),
    off: vi.fn((event) => handlers.delete(event)), attachMediaElement: vi.fn(),
    load: vi.fn(), destroy: vi.fn(), unload: vi.fn(), detachMediaElement: vi.fn() };
  vi.mocked(mpegts.createPlayer).mockReturnValue(player as never);
  Object.assign(video, { cloneNode: () => next, after: vi.fn(), remove: vi.fn(), id: "live-video", volume: 0.4, muted: false });
  return { player, handlers };
}
const warm = () => (supervisor as unknown as { prepareHuyaContinuation: () => Promise<void> }).prepareHuyaContinuation();

it("hands off Huya only after replacement frames and buffer exist without clearing the playing video", async () => {
  vi.mocked(invoke).mockResolvedValue(huyaStream());
  supervisor.start(huyaStream().sourceUrl);
  await settle();
  const next = warmVideo();
  const { player } = setupWarmPlayer(next);
  // Start with too little buffer; an initial playing event alone is not enough.
  let reserve = 0.2;
  next.buffered.end = () => reserve;
  vi.mocked(video.pause).mockClear();
  vi.mocked(video.load).mockClear();
  const promise = warm();
  await settle();
  expect(video.pause).not.toHaveBeenCalled();
  expect(video.load).not.toHaveBeenCalled();
  expect(next.muted).toBe(true);
  reserve = 2;
  vi.advanceTimersByTime(100);
  await promise;
  // Do not tear down the old decoded surface during the CSS crossfade.
  expect(video.pause).not.toHaveBeenCalled();
  expect(video.load).not.toHaveBeenCalled();
  expect(video.classList.add).toHaveBeenCalledWith("live-video");
  expect(next.classList.add).toHaveBeenCalledWith("live-video-handoff");
  expect(next.classList.remove).toHaveBeenCalledWith("live-video-preparing");
  expect(next.muted).toBe(false);
  expect(video.muted).toBe(true);
  expect(next.volume).toBe(0.4);
  expect(next.id).toBe("live-video");
  expect(player.destroy).not.toHaveBeenCalled();
  expect(samples[samples.length - 1]?.connectionHealth).toContain("同线路续接 1 次");
  vi.advanceTimersByTime(379);
  expect(video.pause).not.toHaveBeenCalled();
  vi.advanceTimersByTime(1);
  expect(video.pause).toHaveBeenCalledOnce();
  expect(video.remove).toHaveBeenCalledOnce();
  expect(next.classList.remove).toHaveBeenCalledWith("live-video-handoff");
});

it("retires the previous Huya decoder immediately on pause without leaking video layers", async () => {
  vi.mocked(invoke).mockResolvedValue(huyaStream());
  supervisor.start(huyaStream().sourceUrl);
  await settle();
  const next = warmVideo();
  setupWarmPlayer(next);
  vi.mocked(video.pause).mockClear();
  await warm();
  expect(video.pause).not.toHaveBeenCalled();
  await supervisor.setPaused(true);
  expect(video.pause).toHaveBeenCalledOnce();
  expect(video.remove).toHaveBeenCalledOnce();
  vi.advanceTimersByTime(1_000);
  expect(video.remove).toHaveBeenCalledOnce();
});

it("cancels a pending Huya handoff on pause and never resumes from the stale response", async () => {
  vi.mocked(invoke).mockResolvedValue(huyaStream());
  supervisor.start(huyaStream().sourceUrl);
  await settle();
  let finish!: (value: unknown) => void;
  vi.mocked(invoke).mockImplementationOnce(() => new Promise(resolve => { finish = resolve; }));
  const next = warmVideo();
  const { player } = setupWarmPlayer(next);
  const promise = warm();
  await supervisor.setPaused(true);
  finish(huyaStream());
  await promise;
  expect(player.load).not.toHaveBeenCalled();
  expect(next.play).not.toHaveBeenCalled();
});

it("keeps the foreground player intact when warm-up fails", async () => {
  vi.mocked(invoke).mockResolvedValue(huyaStream());
  supervisor.start(huyaStream().sourceUrl);
  await settle();
  const next = warmVideo();
  const { player, handlers } = setupWarmPlayer(next);
  vi.mocked(next.play).mockResolvedValue(undefined);
  vi.mocked(video.pause).mockClear();
  const promise = warm();
  await settle();
  handlers.get("error")?.();
  await promise;
  expect(video.pause).not.toHaveBeenCalled();
  expect(player.destroy).toHaveBeenCalledOnce();
  expect(next.remove).toHaveBeenCalledOnce();
});

it("returns to normal resolution when a Huya broadcast becomes replay during preparation", async () => {
  vi.mocked(invoke).mockResolvedValue(huyaStream());
  supervisor.start(huyaStream().sourceUrl);
  await settle();
  const replay = { ...huyaStream(), isLive: false, isReplay: true, format: "hls" };
  vi.mocked(invoke).mockResolvedValue(replay);
  await warm();
  expect(samples[samples.length - 1]).toMatchObject({ live: false, replay: true, connecting: false });
  expect(mpegts.createPlayer).not.toHaveBeenCalled();
  expect(vi.mocked(invoke).mock.calls.filter(([name]: [string, ...unknown[]]) => name !== "playback_log")).toHaveLength(3);
});

it("stops retrying unavailable IPTV channels after six recovery attempts", async () => {
  supervisor.destroy();
  const states: string[] = [];
  supervisor = new PlaybackSupervisor(video, state => states.push(state.phase), stats => samples.push(stats));
  vi.mocked(invoke).mockRejectedValue("IPTV HTTP 403");
  supervisor.start("iptv://channel/News.jp");
  await vi.advanceTimersByTimeAsync(180_000);
  const resolves = vi.mocked(invoke).mock.calls.filter(([command]) => command === "resolve_live_stream");
  expect(resolves).toHaveLength(7);
  expect(states[states.length - 1]).toBe("error");
});
