import { invoke } from "@tauri-apps/api/core";
import type { LiveStream } from "./types";

export function resolveLiveStream(source: string, lineIndex: number, bitrate: number): Promise<LiveStream> {
  return invoke<LiveStream>("resolve_live_stream", { source, lineIndex, bitrate });
}

export function diag(message: string): void {
  void invoke("playback_log", { line: `${new Date().toISOString()} ${message}` }).catch(() => undefined);
}
