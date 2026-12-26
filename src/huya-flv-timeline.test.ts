import { describe, expect, it } from "vitest";
import { HuyaFlvTimeline } from "./huya-flv-timeline";

import { tag, bytes, flv, header, videoConfig } from "./test-utils/flv";

const key = (t: number) => tag(9, t, [0x17, 1, 0, 0, 0, 7]);
const delta = (t: number) => tag(9, t, [0x27, 1, 0, 0, 0, 8]);
const audio = (t: number) => tag(8, t, [0xaf, 1, 9]);

// A second independent FLV header, repeated samples or backward DTS must never
// enter the existing demuxer; all assertions compare actual output bytes.
describe("Huya continuous FLV timeline", () => {
  it("accepts arbitrarily split headers and tags without changing initial media", () => {
    const timeline = new HuyaFlvTimeline();
    timeline.beginConnection();
    const input = flv(key(1000), audio(1000), delta(1040));
    const output = [...input].map(b => timeline.push(Uint8Array.of(b)));
    expect(bytes(...output)).toEqual(input);
    expect(timeline.resumeTimestamp).toBe(1000);
  });

  it("strips the next FLV header/config and duplicate samples while retaining forward media", () => {
    const timeline = new HuyaFlvTimeline();
    timeline.beginConnection();
    timeline.push(flv(key(1000), audio(1000), delta(1040), audio(1046)));
    timeline.beginConnection();
    expect(timeline.push(flv(key(1000), audio(1000), delta(1040), audio(1046), delta(1080), audio(1092))))
      .toEqual(bytes(delta(1080), audio(1092)));
  });

  it("continues across several connections using the latest emitted keyframe", () => {
    const timeline = new HuyaFlvTimeline();
    timeline.beginConnection(); timeline.push(flv(key(1000), audio(1000)));
    timeline.beginConnection(); timeline.push(flv(key(1000), key(2000), audio(2000)));
    timeline.beginConnection();
    expect(timeline.resumeTimestamp).toBe(2000);
    expect(timeline.push(flv(key(2000), delta(2040), audio(2046))))
      .toEqual(bytes(delta(2040), audio(2046)));
  });

  it("accepts a corrected audio flag when the initial stream actually carried AAC", () => {
    const timeline = new HuyaFlvTimeline();
    const initial = flv(key(1000), audio(1000));
    initial[4] = 1;
    timeline.beginConnection();
    timeline.push(initial);
    timeline.beginConnection();
    expect(timeline.push(flv(key(1000), audio(1023), delta(1040))))
      .toEqual(bytes(audio(1023), delta(1040)));
  });

  it("rejects a new audio track even if the header stays unchanged", () => {
    const timeline = new HuyaFlvTimeline();
    timeline.beginConnection();
    timeline.push(bytes(header, videoConfig, key(1000)));
    timeline.beginConnection();
    expect(() => timeline.push(flv(key(2000), audio(2000)))).toThrow(/track/i);
  });

  it("rejects changed codec configuration before forwarding it to the existing decoder", () => {
    const timeline = new HuyaFlvTimeline();
    timeline.beginConnection(); timeline.push(flv(key(1000)));
    timeline.beginConnection();
    expect(() => timeline.push(bytes(header, tag(9, 0, [0x17, 0, 0, 0, 0, 1, 77, 0, 31]))))
      .toThrow(/configuration/i);
  });

  it("requires a keyframe before accepting video from a new connection", () => {
    const timeline = new HuyaFlvTimeline();
    timeline.beginConnection(); timeline.push(flv(key(1000)));
    timeline.beginConnection();
    expect(timeline.push(flv(delta(1040), key(2000), delta(2040))))
      .toEqual(bytes(key(2000), delta(2040)));
  });

  it("rejects a large forward timestamp discontinuity rather than appending a broken range", () => {
    const timeline = new HuyaFlvTimeline();
    timeline.beginConnection(); timeline.push(flv(key(1000), audio(1000)));
    timeline.beginConnection();
    expect(() => timeline.push(flv(key(60000)))).toThrow(/timestamp/i);
  });

  it("discards an interrupted partial tag and accepts its complete retransmission", () => {
    const timeline = new HuyaFlvTimeline();
    timeline.beginConnection(); timeline.push(flv(key(1000)));
    timeline.push(delta(1040).slice(0, 12));
    timeline.beginConnection();
    expect(timeline.push(flv(key(1000), delta(1040)))).toEqual(delta(1040));
  });

  it("rejects invalid FLV headers and corrupt tag sizes", () => {
    const timeline = new HuyaFlvTimeline(); timeline.beginConnection();
    expect(() => timeline.push(new Uint8Array(13))).toThrow(/FLV/);
    const other = new HuyaFlvTimeline(); other.beginConnection();
    const invalid = key(1000); invalid[invalid.length - 1] = 0;
    expect(() => other.push(bytes(header, invalid))).toThrow(/tag/i);
  });
});
