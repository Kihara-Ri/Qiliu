import { describe, expect, it } from "vitest";
import { emptyMessage, lineTone, minuteLabel, segments } from "./danmaku";

describe("danmaku panel wording", () => {
  it("groups lines by whole minutes", () => {
    expect([0, 59, 60, 119, 120, 179].map(minuteLabel))
      .toEqual(["刚刚", "刚刚", "1 分钟前", "1 分钟前", "2 分钟前", "2 分钟前"]);
  });

  it("makes short reactions and repeated lines stand out", () => {
    expect(lineTone("？", 1)).toBe("shout");
    expect(lineTone("心态崩了", 3)).toBe("hot");
    expect(lineTone("这把真的要输了", 2)).toBe("");
  });

  it("swaps known emote codes for pictures and keeps the rest as words", () => {
    expect(segments("好[dog][未知]", { "[dog]": "d.png" }))
      .toEqual([{ text: "好" }, { text: "[dog]", image: "d.png" }, { text: "[未知]" }]);
    expect(segments("[constructor]")).toEqual([{ text: "[constructor]", image: undefined }]);
  });

  it("does not blame the stream when only the chat is unavailable", () => {
    expect(emptyMessage("connected")).toContain("没有人发弹幕");
    expect(emptyMessage("interrupted")).toContain("直播不受影响");
  });
});
