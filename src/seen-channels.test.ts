import { describe, expect, it } from "vitest";
import { readSeenChannels, rememberSeenChannel } from "./seen-channels";

function storage(initial: string | null = null) {
  let value = initial;
  return { getItem: () => value, setItem: (_: string, next: string) => { value = next; } };
}

describe("seen channels", () => {
  it("starts empty when nothing or something broken is stored", () => {
    expect(readSeenChannels(storage()).size).toBe(0);
    expect(readSeenChannels(storage("{oops")).size).toBe(0);
    expect(readSeenChannels(storage('{"a":1}')).size).toBe(0);
  });

  it("remembers a channel once and drops the oldest past the limit", () => {
    const store = storage();
    let seen = new Set<string>();
    for (let i = 0; i <= 500; i++) seen = rememberSeenChannel(store, seen, `iptv:${i}`);
    seen = rememberSeenChannel(store, seen, "iptv:500");
    expect(seen.size).toBe(500);
    expect(seen.has("iptv:0")).toBe(false);
    expect(readSeenChannels(store).has("iptv:500")).toBe(true);
  });
});
