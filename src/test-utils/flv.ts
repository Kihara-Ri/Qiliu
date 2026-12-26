export const header = Uint8Array.of(70, 76, 86, 1, 5, 0, 0, 0, 9, 0, 0, 0, 0);
export function tag(type: number, timestamp: number, payload: number[]): Uint8Array {
  const out = new Uint8Array(15 + payload.length);
  out.set([type, payload.length >>> 16, payload.length >>> 8, payload.length & 255,
    (timestamp >>> 16) & 255, (timestamp >>> 8) & 255, timestamp & 255, timestamp >>> 24, 0, 0, 0]);
  out.set(payload, 11);
  new DataView(out.buffer).setUint32(out.length - 4, payload.length + 11);
  return out;
}
export function bytes(...parts: Uint8Array[]): Uint8Array {
  const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let at = 0; for (const p of parts) { out.set(p, at); at += p.length; }
  return out;
}
export const videoConfig = tag(9, 0, [0x17, 0, 0, 0, 0, 1, 100, 0, 31]);
export const audioConfig = tag(8, 0, [0xaf, 0, 0x12, 0x10]);
export const flv = (...parts: Uint8Array[]) => bytes(header, videoConfig, audioConfig, ...parts);
