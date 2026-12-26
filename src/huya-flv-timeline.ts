/** Stop in-place recovery if the new stream cannot share the existing decoder. */
export class HuyaFlvTimelineError extends Error {}

/**
 * Presents independent HTTP-FLV responses as one demuxer byte stream. Original
 * DTS/PTS are retained: startPts asks the CDN for overlapping media, and each
 * track's output watermark removes that overlap. No guessed timestamp rebasing.
 */
export class HuyaFlvTimeline {
  private pending = new Uint8Array(0);
  private needsHeader = true;
  private headerFlags: number | undefined;
  private videoConfig: Uint8Array | undefined;
  private audioConfig: Uint8Array | undefined;
  private videoDts: number | undefined;
  private audioDts: number | undefined;
  private keyframeDts: number | null = null;
  private connectionHasKeyframe = false;
  private firstConnection = true;
  private connectionCount = 0;
  droppedTags = 0;

  get resumeTimestamp(): number | null { return this.keyframeDts; }
  get lastMediaTimestamp(): number | null {
    return this.videoDts === undefined && this.audioDts === undefined
      ? null : Math.max(this.videoDts ?? 0, this.audioDts ?? 0);
  }

  beginConnection(): void {
    this.pending = new Uint8Array(0);
    this.needsHeader = true;
    this.connectionHasKeyframe = false;
    this.firstConnection = this.connectionCount++ === 0;
  }

  push(input: Uint8Array): Uint8Array {
    const data = join([this.pending, input]);
    const output: Uint8Array[] = [];
    let at = 0;
    if (this.needsHeader) {
      if (data.length < 9) { this.pending = data; return new Uint8Array(0); }
      if (data[0] !== 70 || data[1] !== 76 || data[2] !== 86 || data[3] !== 1) {
        throw new HuyaFlvTimelineError("Invalid FLV header");
      }
      const size = read32(data, 5);
      if (size < 9 || size > 1024) throw new HuyaFlvTimelineError("Invalid FLV header size");
      if (data.length < size + 4) { this.pending = data; return new Uint8Array(0); }
      if (this.headerFlags !== undefined && data[4] !== this.headerFlags) {
        // Some first responses declare video only but carry both AVC and AAC.
        // Accept a corrected declaration only for tracks already delivered.
        const observed = (this.videoDts !== undefined ? 1 : 0) | (this.audioDts !== undefined ? 4 : 0);
        if (data[4] !== observed || (this.headerFlags & observed) !== this.headerFlags) {
          throw new HuyaFlvTimelineError("FLV track configuration changed");
        }
      }
      if (read32(data, size) !== 0) throw new HuyaFlvTimelineError("Invalid FLV first tag size");
      if (this.headerFlags === undefined) { this.headerFlags = data[4]; output.push(data.slice(0, size + 4)); }
      this.needsHeader = false;
      at = size + 4;
    }
    while (data.length - at >= 11) {
      const size = data[at + 1] * 65536 + data[at + 2] * 256 + data[at + 3];
      if (size > 8 * 1024 * 1024) throw new HuyaFlvTimelineError("FLV tag exceeds size limit");
      if (data.length - at < size + 15) break;
      if (read32(data, at + 11 + size) !== size + 11) throw new HuyaFlvTimelineError("Invalid FLV tag size");
      const tag = data.subarray(at, at + size + 15);
      if (this.accept(tag, size)) output.push(tag);
      at += size + 15;
    }
    this.pending = data.slice(at);
    return join(output);
  }

  private accept(tag: Uint8Array, size: number): boolean {
    const type = tag[0];
    if (type === 18) return this.firstConnection;
    if ((type !== 8 && type !== 9) || size < 2) throw new HuyaFlvTimelineError("Unsupported FLV tag");
    const video = type === 9;
    if (video ? (tag[11] & 15) !== 7 : tag[11] >>> 4 !== 10) {
      throw new HuyaFlvTimelineError("FLV continuation requires AVC/AAC configuration");
    }
    const packet = tag[12];
    if (packet === 0) {
      const payload = tag.slice(11, 11 + size);
      const previous = video ? this.videoConfig : this.audioConfig;
      if (previous) {
        if (previous.length !== payload.length || previous.some((b, i) => b !== payload[i])) {
          throw new HuyaFlvTimelineError("FLV codec configuration changed");
        }
        return false;
      }
      if (!this.firstConnection && this.lastMediaTimestamp !== null) {
        throw new HuyaFlvTimelineError("FLV track configuration changed");
      }
      if (video) this.videoConfig = payload; else this.audioConfig = payload;
      return true;
    }
    if (packet === 2 && video) return false; // Sequence end is a connection boundary, not live EOS.
    if (packet !== 1 || (video && size < 5)) throw new HuyaFlvTimelineError("Invalid FLV media packet");
    if (!(video ? this.videoConfig : this.audioConfig)) throw new HuyaFlvTimelineError("Missing FLV codec configuration");
    const dts = tag[7] * 16777216 + tag[4] * 65536 + tag[5] * 256 + tag[6];
    const keyframe = video && tag[11] >>> 4 === 1;
    if (keyframe) this.connectionHasKeyframe = true;
    const previous = video ? this.videoDts : this.audioDts;
    if ((video && !this.connectionHasKeyframe) || (previous !== undefined && dts <= previous)) {
      this.droppedTags += 1;
      return false;
    }
    if (previous !== undefined && dts - previous > 15_000) {
      throw new HuyaFlvTimelineError("FLV timestamp discontinuity exceeds 15 seconds");
    }
    if (video) { this.videoDts = dts; if (keyframe) this.keyframeDts = dts; }
    else this.audioDts = dts;
    return true;
  }
}

function read32(data: Uint8Array, offset: number): number {
  return new DataView(data.buffer, data.byteOffset, data.byteLength).getUint32(offset);
}
function join(parts: Uint8Array[]): Uint8Array {
  const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let at = 0;
  for (const part of parts) { out.set(part, at); at += part.length; }
  return out;
}
