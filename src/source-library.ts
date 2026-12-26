export const SOURCE_LIBRARY_STORAGE_KEY = "simple-live.source-library.v1";
export const LEGACY_HUYA_SOURCE_STORAGE_KEY = "simple-live.huya-source.v1";
export const LAST_PLAYED_SOURCE_STORAGE_KEY = "simple-live.last-source.v1";

const SOURCE_LIBRARY_VERSION = 1;
export const MAX_FAVORITES = 50;

export type LivePlatform = "huya" | "bilibili" | "douyu" | "douyin" | "cctv" | "twitch" | "iptv";

export interface FavoriteSource {
  id: string;
  source: string;
  platform: LivePlatform;
  platformLabel: string;
  roomId: string;
  anchor: string;
  title: string;
  avatarUrl: string;
  addedAt: number;
  lastPlayedAt: number;
}

export interface SourceLibraryState {
  version: 1;
  activeId: string | null;
  favorites: FavoriteSource[];
}

export type NormalizeSourceResult =
  | {
      ok: true;
      source: string;
      id: string;
      roomId: string;
      platform: LivePlatform;
      platformLabel: string;
    }
  | { ok: false; message: string };

export type NormalizedSource = Extract<NormalizeSourceResult, { ok: true }>;

export interface FavoriteMetadata {
  platform?: string;
  platformLabel?: string;
  roomId?: string;
  anchor?: string;
  title?: string;
  avatarUrl?: string;
}

export function emptySourceLibrary(): SourceLibraryState {
  return { version: SOURCE_LIBRARY_VERSION, activeId: null, favorites: [] };
}

export function readSourceLibrary(storage: Pick<Storage, "getItem">): SourceLibraryState {
  const saved = storage.getItem(SOURCE_LIBRARY_STORAGE_KEY);
  if (saved) {
    try {
      return sanitizeLibrary(JSON.parse(saved));
    } catch {
      // Fall through to the recoverable legacy source instead of losing it.
    }
  }

  const legacy = storage.getItem(LEGACY_HUYA_SOURCE_STORAGE_KEY)?.trim() ?? "";
  const normalized = normalizeLiveSource(legacy);
  return normalized.ok
    ? addOrActivateSource(emptySourceLibrary(), normalized, Date.now())
    : emptySourceLibrary();
}

export function writeSourceLibrary(
  storage: Pick<Storage, "setItem">,
  library: SourceLibraryState,
): void {
  storage.setItem(SOURCE_LIBRARY_STORAGE_KEY, JSON.stringify(sanitizeLibrary(library)));
}

export function readLastPlayedSource(
  storage: Pick<Storage, "getItem">,
  library: SourceLibraryState,
): Extract<NormalizeSourceResult, { ok: true }> | null {
  const saved = normalizeLiveSource(storage.getItem(LAST_PLAYED_SOURCE_STORAGE_KEY) ?? "");
  if (saved.ok) return saved;
  const legacyActive = activeFavorite(library);
  if (!legacyActive) return null;
  const normalized = normalizeLiveSource(legacyActive.source);
  return normalized.ok ? normalized : null;
}

export function writeLastPlayedSource(
  storage: Pick<Storage, "setItem">,
  source: string,
): void {
  const normalized = normalizeLiveSource(source);
  if (normalized.ok) storage.setItem(LAST_PLAYED_SOURCE_STORAGE_KEY, normalized.source);
}

export function normalizeLiveSource(value: string): NormalizeSourceResult {
  const cleaned = value.replace(/[\u200B-\u200D\u2060\uFEFF]/gu, "").trim();
  if (/^iptv:/i.test(cleaned)) {
    const match = /^iptv:\/\/channel\/([A-Za-z0-9_-][A-Za-z0-9_.-]{0,127})$/.exec(cleaned);
    if (!match) return { ok: false, message: "IPTV 频道标识无效，请从频道目录选择" };
    return { ok: true, source: cleaned, id: `iptv:${match[1]}`, roomId: match[1], platform: "iptv", platformLabel: "IPTV" };
  }
  if (!cleaned) return { ok: false, message: "请输入虎牙、Bilibili、斗鱼、抖音、央视或 Twitch 链接" };

  let failure: NormalizeSourceResult = {
    ok: false,
    message: "粘贴内容中没有可识别的虎牙、Bilibili、斗鱼、抖音、央视或 Twitch 链接",
  };
  for (const candidate of liveSourceCandidates(cleaned)) {
    const normalized = normalizeLiveSourceCandidate(candidate);
    if (normalized.ok) return normalized;
    failure = normalized;
  }
  return failure;
}

function normalizeLiveSourceCandidate(candidate: string): NormalizeSourceResult {
  const trimmed = stripLinkPunctuation(candidate);

  try {
    const url = new URL(trimmed.includes("://") ? trimmed : `https://${trimmed}`);
    if (url.protocol !== "http:" && url.protocol !== "https:") {
      return { ok: false, message: "直播间链接只支持 http 或 https" };
    }
    if (url.username || url.password) {
      return { ok: false, message: "直播间链接不能包含账号信息" };
    }

    const host = url.hostname.toLowerCase();
    if (host === "huya.com" || host.endsWith(".huya.com")) {
      const roomId = url.pathname.split("/").filter(Boolean)[0] ?? "";
      if (!/^[a-zA-Z0-9_-]{1,64}$/.test(roomId)) {
        return { ok: false, message: "链接中没有有效的虎牙房间号" };
      }
      return {
        ok: true,
        source: `https://www.huya.com/${roomId}`,
        id: `huya:${roomId.toLowerCase()}`,
        roomId,
        platform: "huya",
        platformLabel: "虎牙",
      };
    }

    if (["douyu.com", "www.douyu.com", "m.douyu.com"].includes(host)) {
      const roomId = url.searchParams.get("rid") || url.pathname.split("/").filter(Boolean)[0] || "";
      if (url.port || !/^[a-zA-Z0-9_-]{1,64}$/.test(roomId) || ["topic", "directory"].includes(roomId)) {
        return { ok: false, message: "链接中没有有效的斗鱼房间号" };
      }
      return { ok: true, source: `https://www.douyu.com/${roomId}`, id: `douyu:${roomId.toLowerCase()}`, roomId, platform: "douyu", platformLabel: "斗鱼" };
    }
    if (host === "live.douyin.com" || host === "v.douyin.com") {
      const roomId = url.pathname.split("/").filter(Boolean)[0] || "";
      const valid = host === "v.douyin.com" ? /^[a-zA-Z0-9_-]{1,64}$/.test(roomId) : /^\d{1,20}$/.test(roomId);
      if (url.port || !valid) return { ok: false, message: "请粘贴抖音直播间链接或分享短链接" };
      const short = host === "v.douyin.com";
      return { ok: true, source: `https://${host}/${roomId}${short ? "/" : ""}`, id: `douyin:${short ? "share:" : ""}${roomId}`, roomId, platform: "douyin", platformLabel: "抖音" };
    }

    if (host === "tv.cctv.com" || host === "www.cctv.com" || host === "live.cctv.com" || host === "cctv.com") {
      const segments = url.pathname.split("/").filter(Boolean);
      const slug = segments[0] === "live" ? segments[1] ?? "" : "";
      if (url.port || !/^[a-z0-9]{1,32}$/.test(slug)) {
        return { ok: false, message: "链接中没有有效的央视频道，例如 https://tv.cctv.com/live/cctv1/" };
      }
      return {
        ok: true,
        source: `https://tv.cctv.com/live/${slug}/`,
        id: `cctv:${slug}`,
        roomId: slug,
        platform: "cctv",
        platformLabel: "央视",
      };
    }

    if (["twitch.tv", "www.twitch.tv", "m.twitch.tv"].includes(host)) {
      const login = url.pathname.split("/").filter(Boolean)[0] ?? "";
      const reserved = ["directory", "videos", "downloads", "settings", "search", "login", "p", "turbo", "jobs", "store"];
      if (url.port || !/^\w{3,25}$/.test(login) || reserved.includes(login.toLowerCase())) {
        return { ok: false, message: "链接中没有有效的 Twitch 频道，例如 https://www.twitch.tv/jankos" };
      }
      const slug = login.toLowerCase();
      return { ok: true, source: `https://www.twitch.tv/${slug}`, id: `twitch:${slug}`, roomId: slug, platform: "twitch", platformLabel: "Twitch" };
    }

    if (host === "live.bilibili.com" || host.endsWith(".live.bilibili.com")) {
      const roomId = url.pathname.split("/").filter(Boolean)[0] ?? "";
      return normalizeBilibiliRoom(roomId);
    }
    if (host === "bilibili.com" || host.endsWith(".bilibili.com")) {
      return normalizeBilibiliRoom(url.searchParams.get("cid") ?? "");
    }
    return { ok: false, message: "目前支持虎牙、Bilibili、斗鱼、抖音、央视和 Twitch 链接" };
  } catch {
    return { ok: false, message: "直播间链接格式不正确" };
  }
}

function liveSourceCandidates(value: string): string[] {
  const candidates = [value];
  const pattern = /(?:^|[^\w.@-])((?:https?:\/\/)?(?:[a-z0-9-]+\.)*(?:huya\.com|bilibili\.com|douyu\.com|douyin\.com|cctv\.com|twitch\.tv)(?:[/?#][^\s<>"'`，。；！？]*)?)/giu;
  for (const match of value.matchAll(pattern)) {
    if (match[1]) candidates.push(match[1]);
  }
  return [...new Set(candidates.map(stripLinkPunctuation).filter(Boolean))];
}

function stripLinkPunctuation(value: string): string {
  return value
    .trim()
    .replace(/^[<([{（【「『《]+/u, "")
    .replace(/[>)}\]）】」』》,.;!?，。；！？：、]+$/u, "");
}

export function addOrActivateSource(
  library: SourceLibraryState,
  normalized: Extract<NormalizeSourceResult, { ok: true }>,
  now = Date.now(),
): SourceLibraryState {
  const existing = library.favorites.find((favorite) => favorite.id === normalized.id);
  const favorite: FavoriteSource = existing
    ? { ...existing, source: normalized.source, lastPlayedAt: now }
    : {
        id: normalized.id,
        source: normalized.source,
        platform: normalized.platform,
        platformLabel: normalized.platformLabel,
        roomId: normalized.roomId,
        anchor: "",
        title: "",
        avatarUrl: "",
        addedAt: now,
        lastPlayedAt: now,
      };
  const favorites = existing
    ? library.favorites.map((item) => item.id === favorite.id ? favorite : item)
    : [favorite, ...library.favorites].slice(0, MAX_FAVORITES);
  return { version: SOURCE_LIBRARY_VERSION, activeId: favorite.id, favorites };
}

export function addFavoriteSource(
  library: SourceLibraryState,
  normalized: Extract<NormalizeSourceResult, { ok: true }>,
  now = Date.now(),
): SourceLibraryState {
  const existing = library.favorites.find((favorite) => favorite.id === normalized.id);
  if (existing) {
    if (existing.source === normalized.source) return library;
    const favorites = library.favorites.map((favorite) =>
      favorite.id === normalized.id ? { ...favorite, source: normalized.source } : favorite,
    );
    return { ...library, favorites };
  }
  // A full library stays as it is: silently dropping someone's room is worse than refusing.
  if (library.favorites.length >= MAX_FAVORITES) return library;
  const favorite: FavoriteSource = {
    id: normalized.id,
    source: normalized.source,
    platform: normalized.platform,
    platformLabel: normalized.platformLabel,
    roomId: normalized.roomId,
    anchor: "",
    title: "",
    avatarUrl: "",
    addedAt: now,
    lastPlayedAt: now,
  };
  return {
    version: SOURCE_LIBRARY_VERSION,
    activeId: library.activeId,
    favorites: [favorite, ...library.favorites],
  };
}

export function deactivateFavorite(library: SourceLibraryState): SourceLibraryState {
  return library.activeId === null ? library : { ...library, activeId: null };
}

export function activateFavorite(
  library: SourceLibraryState,
  id: string,
  now = Date.now(),
): SourceLibraryState {
  const favorite = library.favorites.find((item) => item.id === id);
  if (!favorite) return library;
  // Playing a room never moves it, so its row stays where the viewer expects it.
  return {
    version: SOURCE_LIBRARY_VERSION,
    activeId: id,
    favorites: library.favorites.map((item) => item.id === id ? { ...item, lastPlayedAt: now } : item),
  };
}

/** Undo of removeFavorite: puts the same entry back at its previous position. */
export function restoreFavorite(
  library: SourceLibraryState,
  favorite: FavoriteSource,
  index: number,
): SourceLibraryState {
  if (library.favorites.some((item) => item.id === favorite.id)) return library;
  const favorites = [...library.favorites];
  favorites.splice(index, 0, favorite);
  return { ...library, favorites: favorites.slice(0, MAX_FAVORITES) };
}

export function removeFavorite(library: SourceLibraryState, id: string): SourceLibraryState {
  const favorites = library.favorites.filter((favorite) => favorite.id !== id);
  const activeId = library.activeId === id
    ? null
    : favorites.some((favorite) => favorite.id === library.activeId)
      ? library.activeId
      : null;
  return { version: SOURCE_LIBRARY_VERSION, activeId, favorites };
}

export function updateActiveFavoriteMetadata(
  library: SourceLibraryState,
  metadata: FavoriteMetadata,
): SourceLibraryState {
  if (!library.activeId) return library;
  let changed = false;
  const favorites = library.favorites.map((favorite) => {
    if (favorite.id !== library.activeId) return favorite;
    const next = {
      ...favorite,
      roomId: safeMetadata(metadata.roomId) || favorite.roomId,
      anchor: safeMetadata(metadata.anchor),
      title: safeMetadata(metadata.title),
      avatarUrl: safeMetadata(metadata.avatarUrl),
      platformLabel: safeMetadata(metadata.platformLabel) || favorite.platformLabel,
    };
    const platform = metadata.platform === "huya" || metadata.platform === "bilibili" || metadata.platform === "douyu" || metadata.platform === "douyin" || metadata.platform === "cctv" || metadata.platform === "twitch" || metadata.platform === "iptv"
      ? metadata.platform
      : favorite.platform;
    next.platform = platform;
    changed = favorite.roomId !== next.roomId
      || favorite.anchor !== next.anchor
      || favorite.title !== next.title
      || favorite.avatarUrl !== next.avatarUrl
      || favorite.platform !== next.platform
      || favorite.platformLabel !== next.platformLabel;
    return changed ? next : favorite;
  });
  return changed ? { ...library, favorites } : library;
}

export function activeFavorite(library: SourceLibraryState): FavoriteSource | undefined {
  return library.favorites.find((favorite) => favorite.id === library.activeId);
}

function normalizeBilibiliRoom(roomId: string): NormalizeSourceResult {
  if (!/^\d{1,20}$/.test(roomId)) {
    return { ok: false, message: "链接中没有有效的 Bilibili 直播间号" };
  }
  return {
    ok: true,
    source: `https://live.bilibili.com/${roomId}`,
    id: `bilibili:${roomId}`,
    roomId,
    platform: "bilibili",
    platformLabel: "Bilibili",
  };
}

function sanitizeLibrary(value: unknown): SourceLibraryState {
  if (!isRecord(value) || !Array.isArray(value.favorites)) return emptySourceLibrary();
  const favorites: FavoriteSource[] = [];
  const seen = new Set<string>();
  for (const raw of value.favorites.slice(0, MAX_FAVORITES)) {
    if (!isRecord(raw)) continue;
    const normalized = normalizeLiveSource(typeof raw.source === "string" ? raw.source : "");
    if (!normalized.ok || seen.has(normalized.id)) continue;
    seen.add(normalized.id);
    favorites.push({
      id: normalized.id,
      source: normalized.source,
      platform: normalized.platform,
      platformLabel: normalized.platformLabel,
      roomId: safeMetadata(raw.roomId) || normalized.roomId,
      anchor: safeMetadata(raw.anchor),
      title: safeMetadata(raw.title),
      avatarUrl: safeMetadata(raw.avatarUrl),
      addedAt: safeTimestamp(raw.addedAt),
      lastPlayedAt: safeTimestamp(raw.lastPlayedAt),
    });
  }
  const requestedActiveId = typeof value.activeId === "string" ? value.activeId : null;
  const activeId = favorites.some((favorite) => favorite.id === requestedActiveId)
    ? requestedActiveId
    : null;
  return { version: SOURCE_LIBRARY_VERSION, activeId, favorites };
}

function safeMetadata(value: unknown): string {
  return typeof value === "string" ? value.trim().slice(0, 1_024) : "";
}

function safeTimestamp(value: unknown): number {
  return typeof value === "number" && Number.isFinite(value) && value > 0 ? value : Date.now();
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null;
}
