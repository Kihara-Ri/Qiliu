import { invoke } from "@tauri-apps/api/core";

export type FrameDimensions = Readonly<{ width: number; height: number }>;

export function frameRatioKey(width: number, height: number): string | null {
  // videoWidth/videoHeight are the actual display dimensions, including the
  // video's pixel aspect ratio. Ignore the transient 0×0 between MSE sessions.
  if (!Number.isSafeInteger(width) || !Number.isSafeInteger(height)
    || width <= 0 || height <= 0) return null;
  let a = width;
  let b = height;
  while (b !== 0) [a, b] = [b, a % b];
  return `${width / a}:${height / a}`;
}

/** Keep the last valid ratio during buffering and across quality/line changes. */
export function setupPlayerWindowRatio(
  video: HTMLVideoElement,
  enabled: boolean,
  apply: (dimensions: FrameDimensions) => Promise<unknown> = ({ width, height }) =>
    invoke("set_player_frame_ratio", { width, height }),
) {
  let lastRatio: string | null = null;
  let dimensions: FrameDimensions | undefined;

  function sync(force = false): void {
    if (!enabled) return;
    const width = video.videoWidth;
    const height = video.videoHeight;
    const ratio = frameRatioKey(width, height);
    if (ratio && ratio !== lastRatio) {
      lastRatio = ratio;
      dimensions = { width, height };
    } else if (!force || !dimensions) return;
    const requested = dimensions!;
    void apply(requested).catch(error => {
      // A subsequent metadata/fullscreen event may retry a failed IPC request.
      if (dimensions === requested) lastRatio = null;
      console.warn("Unable to set native player ratio", error);
    });
  }

  const onMetadata = () => sync();
  if (enabled) {
    video.addEventListener("loadedmetadata", onMetadata);
    video.addEventListener("resize", onMetadata);
    video.addEventListener("playing", onMetadata);
    sync();
  }
  return {
    restoreWindowedRatio: () => sync(true),
    dispose() {
      video.removeEventListener("loadedmetadata", onMetadata);
      video.removeEventListener("resize", onMetadata);
      video.removeEventListener("playing", onMetadata);
    }
  };
}
