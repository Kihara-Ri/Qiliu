/** Why a TV source cannot be played: a short label for lists, a sentence for the player. */
export interface Unavailability {
  label: string;
  detail: string;
}

interface Failure { label: string; at: number }

const STORAGE_KEY = "qiliu-tv-unavailable-v1";
export const FAILURE_LIFETIME_MS = 6 * 3_600_000;

/**
 * The broadcaster scrambles the picture of its web streams, so only the sound decodes here.
 * Other CCTV links never had a public stream. Neither improves by retrying.
 */
export function blockedSource(source: string): Unavailability | null {
  const slug = /^(?:https:\/\/tv\.cctv\.com\/live\/|cctv:)([\w-]+)\/?$/i.exec(source)?.[1].toLowerCase();
  if (!slug) return null;
  return slug === "cctv1" || slug === "cctv13"
    ? { label: "官方加密", detail: "央视对这路直播的画面做了加密，官方线路只有声音、没有画面 · 可在“电视”里搜索同名频道，试试其他线路" }
    : { label: "暂不支持", detail: "央视没有公开这个频道的官方线路 · 可在“电视”里搜索同名频道，试试其他线路" };
}

/** Failures of this machine's own playback attempts; they expire and clear on the next success. */
export class TvFailures {
  private entries: Map<string, Failure>;

  constructor(private storage: Pick<Storage, "getItem" | "setItem">, private now: () => number = Date.now) {
    this.entries = new Map(read(storage));
  }

  label(id: string): string {
    const entry = this.entries.get(id);
    if (!entry) return "";
    const age = this.now() - entry.at;
    return age >= 0 && age < FAILURE_LIFETIME_MS ? entry.label : "";
  }

  failed(id: string, headline: string, detail: string): void {
    const label = failureLabel(headline, detail);
    if (!label || this.label(id) === label) return;
    this.entries.set(id, { label, at: this.now() });
    this.save();
  }

  played(id: string): void {
    if (this.entries.delete(id)) this.save();
  }

  private save(): void {
    for (const id of [...this.entries.keys()]) if (!this.label(id)) this.entries.delete(id);
    try {
      this.storage.setItem(STORAGE_KEY, JSON.stringify([...this.entries]));
    } catch { /* Full storage only costs the mark after a restart. */ }
  }
}

/** Empty when the failure says nothing about the channel, such as this device being offline. */
export function failureLabel(headline: string, detail: string): string {
  if (headline.includes("网络已断开")) return "";
  if (/解码/.test(headline)) return "画面无法解码";
  const status = Number(/HTTP\D{0,4}([1-5]\d{2})/i.exec(detail)?.[1] ?? 0);
  if (status === 401 || status === 403) return "源站拒绝访问";
  if (status === 404 || status === 410) return "线路已失效";
  if (status === 451) return "地区或法律限制";
  if (status === 429) return "";
  if (status >= 500) return "源站故障";
  if (/超时|timeout/i.test(detail)) return "连接超时";
  return "无法播放";
}

function read(storage: Pick<Storage, "getItem">): [string, Failure][] {
  try {
    const value: unknown = JSON.parse(storage.getItem(STORAGE_KEY) ?? "[]");
    if (!Array.isArray(value)) return [];
    return value.filter((entry): entry is [string, Failure] => Array.isArray(entry)
      && typeof entry[0] === "string" && typeof entry[1]?.label === "string" && typeof entry[1]?.at === "number");
  } catch {
    return [];
  }
}
