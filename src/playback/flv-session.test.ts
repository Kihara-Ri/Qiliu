import { expect, it, vi } from "vitest";
import mpegts from "mpegts.js";
import { FlvSession } from "./flv-session";
import type { LiveStream } from "./types";

vi.mock("mpegts.js", () => ({ default: {
  isSupported: () => true,
  createPlayer: vi.fn(),
  Events: { ERROR: "error", MEDIA_INFO: "info", STATISTICS_INFO: "stats", LOADING_COMPLETE: "end" },
  ErrorTypes: { NETWORK_ERROR: "network" },
} }));

function start() {
  const listeners = new Map<string, (...args: unknown[]) => void>();
  const player = {
    on: (event: string, handler: (...args: unknown[]) => void) => listeners.set(event, handler),
    attachMediaElement: vi.fn(), load: vi.fn(), unload: vi.fn(),
    detachMediaElement: vi.fn(), destroy: vi.fn(),
  };
  vi.mocked(mpegts.createPlayer).mockReturnValueOnce(player as unknown as ReturnType<typeof mpegts.createPlayer>);
  const onFailure = vi.fn();
  const session = new FlvSession({} as HTMLVideoElement, { onFailure, onContinuation: vi.fn() });
  const stream = { platform: "huya", isLive: true } as LiveStream;
  const ready = session.attach(stream, "https://example.com/live.flv", 0);
  const emit = (event: string, ...args: unknown[]) => listeners.get(event)!(...args);
  return { player, onFailure, session, ready, emit };
}

it("rejects initial FLV failures without requesting a second recovery", async () => {
  const { session, ready, emit, onFailure } = start();
  emit("error", "network", "403");
  await expect(ready).rejects.toThrow("403");
  expect(onFailure).not.toHaveBeenCalled();
  session.destroy();
});

it("isolates FLV measurements and failure events even when teardown partially fails", async () => {
  const { player, session, ready, emit, onFailure } = start();
  emit("info");
  await ready;
  emit("stats", { speed: 500 });
  expect(session.measuredBitrateKbps).toBe(4000);
  emit("end");
  expect(onFailure).toHaveBeenCalledWith("FLV 时间轴意外结束");
  player.unload.mockImplementation(() => { throw new Error("already detached"); });
  session.destroy();
  session.destroy();
  emit("error", "network", "403");
  emit("stats", { speed: 200 });
  expect(onFailure).toHaveBeenCalledOnce();
  expect(session.measuredBitrateKbps).toBe(4000);
  expect(player.destroy).toHaveBeenCalledOnce();
});
