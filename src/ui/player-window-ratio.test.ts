import { describe, expect, it, vi } from "vitest";
import { frameRatioKey, setupPlayerWindowRatio } from "./player-window-ratio";

class FakeVideo extends EventTarget {
  videoWidth = 0;
  videoHeight = 0;
  change(width: number, height: number, event = "resize") {
    this.videoWidth = width;
    this.videoHeight = height;
    this.dispatchEvent(new Event(event));
  }
}

describe("native player ratio", () => {
  it("recognizes equal display aspect ratios independent of resolution", () => {
    expect(frameRatioKey(1920, 1080)).toBe("16:9");
    expect(frameRatioKey(1280, 720)).toBe("16:9");
    expect(frameRatioKey(1080, 1920)).toBe("9:16");
    expect(frameRatioKey(720, 540)).toBe("4:3");
    expect(frameRatioKey(0, 1080)).toBeNull();
    expect(frameRatioKey(10, NaN)).toBeNull();
  });

  it("only applies valid changing media dimensions; not empty or quality switches", () => {
    const video = new FakeVideo();
    const apply = vi.fn(async () => {});
    const ratio = setupPlayerWindowRatio(video as unknown as HTMLVideoElement, true, apply);
    video.change(1920, 1080, "loadedmetadata");
    video.change(0, 0);
    video.change(1280, 720, "loadedmetadata");
    video.change(1080, 1920);
    expect(apply.mock.calls).toEqual([[{width: 1920, height: 1080}], [{width: 1080, height: 1920}]]);
    ratio.restoreWindowedRatio();
    expect(apply).toHaveBeenLastCalledWith({width: 1080, height: 1920});
    ratio.dispose();
    video.change(640, 480);
    expect(apply).toHaveBeenCalledTimes(3);
  });

  it("does not resize other platforms", () => {
    const video = new FakeVideo();
    const apply = vi.fn(async () => {});
    const ratio = setupPlayerWindowRatio(video as unknown as HTMLVideoElement, false, apply);
    video.change(1920, 1080, "loadedmetadata");
    ratio.restoreWindowedRatio();
    expect(apply).not.toHaveBeenCalled();
    ratio.dispose();
  });
});
