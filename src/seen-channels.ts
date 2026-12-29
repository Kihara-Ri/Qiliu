/** Television channels that have shown a picture on this device. It says nothing about whether they work now. */
const KEY = "qiliu.tv-seen.v1";
const LIMIT = 500;

export function readSeenChannels(storage: Pick<Storage, "getItem">): Set<string> {
  try {
    const value: unknown = JSON.parse(storage.getItem(KEY) ?? "[]");
    return new Set(Array.isArray(value) ? value.filter((id): id is string => typeof id === "string") : []);
  } catch {
    return new Set();
  }
}

/** Keeps the newest LIMIT channels. */
export function rememberSeenChannel(storage: Pick<Storage, "setItem">, seen: ReadonlySet<string>, id: string): Set<string> {
  const next = [...seen].filter(other => other !== id).concat(id).slice(-LIMIT);
  storage.setItem(KEY, JSON.stringify(next));
  return new Set(next);
}
