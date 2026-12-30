import { describe, expect, it } from "vitest";
import { defaultBox, fitBox, readSaved } from "./danmaku-window";

describe("danmaku floating window", () => {
  it("stays inside the player", () => {
    expect(fitBox({ right: -50, top: 900, width: 320, height: 400 }, 1280, 720))
      .toEqual({ right: 8, top: 312, width: 320, height: 400 });
    expect(fitBox(defaultBox(360), 640, 360)).toEqual({ right: 16, top: 72, width: 320, height: 200 });
    expect(defaultBox(720, 108).height).toBe(420);
    expect(fitBox({ right: 16, top: 76, width: 900, height: 900 }, 640, 360))
      .toEqual({ right: 8, top: 8, width: 624, height: 344 });
  });

  it("ignores a damaged saved layout", () => {
    expect(readSaved("{")).toEqual({ alpha: 60, size: 16 });
    expect(readSaved('{"alpha":500,"size":1,"box":{"right":"x"}}')).toEqual({ alpha: 95, size: 13 });
  });
});
