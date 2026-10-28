import { describe, expect, it } from "vitest";
import { filterChannels, pageChannels, type IptvChannel } from "./iptv-catalog";

const channels: IptvChannel[] = [
  { id: "News.jp", name: "World News", aliases: ["ニュース"], country: "JP", categories: ["news"], languages: ["jpn"], logo: "", lineCount: 2, labels: [] },
  { id: "Music.us", name: "Music", aliases: [], country: "US", categories: ["music"], languages: ["eng"], logo: "", lineCount: 1, labels: ["Geo-blocked"] },
];
describe("IPTV directory", () => {
  it("searches names, aliases and stable IDs, combining all filters", () => {
    expect(filterChannels(channels, { query: " ニュース ", country: "JP", language: "jpn", category: "news" })).toEqual([channels[0]]);
    expect(filterChannels(channels, { query: "NEWS.JP" })).toEqual([channels[0]]);
    expect(filterChannels(channels, { query: "news", country: "US" })).toEqual([]);
  });
  it("paginates without skipping results and clamps obsolete page numbers", () => {
    expect(pageChannels(channels, 9, 1)).toEqual({ items: [channels[1]], page: 1, pageCount: 2 });
    expect(pageChannels([], 0)).toEqual({ items: [], page: 0, pageCount: 1 });
  });
});
