import { describe, expect, it } from "vitest";
import { emptyMessage, minuteLabel } from "./danmaku";

describe("danmaku panel wording", () => {
  it("groups lines by whole minutes", () => {
    expect([0, 59, 60, 119, 120, 179].map(minuteLabel))
      .toEqual(["刚刚", "刚刚", "1 分钟前", "1 分钟前", "2 分钟前", "2 分钟前"]);
  });

  it("does not blame the stream when only the chat is unavailable", () => {
    expect(emptyMessage("connected")).toContain("没有人发弹幕");
    expect(emptyMessage("interrupted")).toContain("直播不受影响");
  });
});
