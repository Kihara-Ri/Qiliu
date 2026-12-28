import { describe, expect, it } from "vitest";
import { blockedSource, FAILURE_LIFETIME_MS, failureLabel, TvFailures } from "./source-availability";

function memory() {
  const values = new Map<string, string>();
  return { getItem: (k: string) => values.get(k) ?? null, setItem: (k: string, v: string) => { values.set(k, v); } };
}

describe("source availability", () => {
  it("explains broadcaster links that cannot show a picture", () => {
    expect(blockedSource("https://tv.cctv.com/live/cctv1/")?.label).toBe("官方加密");
    expect(blockedSource("cctv:cctv13")?.label).toBe("官方加密");
    expect(blockedSource("https://tv.cctv.com/live/cctv5/")?.label).toBe("暂不支持");
    expect(blockedSource("iptv://channel/CCTV1.cn")).toBeNull();
    expect(blockedSource("https://www.huya.com/cctv1")).toBeNull();
  });

  it.each([
    ["网络已断开", "网络恢复后会自动重新连接", ""],
    ["此频道暂时无法播放", "HTTP 403 · 请换线", "源站拒绝访问"],
    ["此频道暂时无法播放", "频道线路返回 HTTP 404", "线路已失效"],
    ["此频道暂时无法播放", "HTTP 502", "源站故障"],
    ["此频道暂时无法播放", "连接超时", "连接超时"],
    ["当前直播流无法解码", "bufferAddCodecError", "画面无法解码"],
    ["此频道暂时无法播放", "未知", "无法播放"],
  ])("labels %s / %s", (headline, detail, label) => {
    expect(failureLabel(headline, detail)).toBe(label);
  });

  it("remembers failures across restarts until they expire or the channel plays", () => {
    const storage = memory();
    let now = 1_000;
    const failures = new TvFailures(storage, () => now);
    failures.failed("iptv:A", "此频道暂时无法播放", "HTTP 404");
    failures.failed("iptv:B", "网络已断开", "");
    expect(new TvFailures(storage, () => now).label("iptv:A")).toBe("线路已失效");
    expect(failures.label("iptv:B")).toBe("");
    now += FAILURE_LIFETIME_MS;
    expect(failures.label("iptv:A")).toBe("");
    failures.failed("iptv:A", "此频道暂时无法播放", "HTTP 500");
    failures.played("iptv:A");
    expect(new TvFailures(storage, () => now).label("iptv:A")).toBe("");
  });

  it("ignores damaged storage", () => {
    const storage = memory();
    storage.setItem("qiliu-tv-unavailable-v1", "{\"x\":1}");
    expect(new TvFailures(storage).label("x")).toBe("");
  });
});
