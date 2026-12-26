export function waitForMediaMetadata(video: HTMLVideoElement, signal: AbortSignal): Promise<void> {
  if (video.readyState >= HTMLMediaElement.HAVE_METADATA) return Promise.resolve();

  return new Promise<void>((resolve, reject) => {
    const cleanup = (): void => {
      signal.removeEventListener("abort", cancel);
      video.removeEventListener("loadedmetadata", handleLoaded);
      video.removeEventListener("error", handleError);
    };
    const handleLoaded = (): void => {
      cleanup();
      resolve();
    };
    const handleError = (): void => {
      cleanup();
      reject(new Error(mediaErrorMessage(video.error)));
    };
    const cancel = (): void => {
      cleanup();
      reject(new DOMException("回放已取消", "AbortError"));
    };
    if (signal.aborted) return cancel();
    signal.addEventListener("abort", cancel, { once: true });
    video.addEventListener("loadedmetadata", handleLoaded, { once: true });
    video.addEventListener("error", handleError, { once: true });
  });
}

export function withTimeout(task: Promise<void>, timeoutMs: number, signal: AbortSignal): Promise<void> {
  return new Promise<void>((resolve, reject) => {
    const finish = (settle: () => void) => {
      window.clearTimeout(timer);
      signal.removeEventListener("abort", cancel);
      settle();
    };
    const cancel = () => finish(() => reject(new DOMException("播放启动已取消", "AbortError")));
    const timer = window.setTimeout(() => finish(() => reject(new Error("建立播放连接超时"))), timeoutMs);
    signal.addEventListener("abort", cancel, { once: true });
    task.then(() => finish(resolve), error => finish(() => reject(error)));
    if (signal.aborted) cancel();
  });
}

export function mediaErrorMessage(error: MediaError | null): string {
  if (!error) return "播放连接已中断";
  switch (error.code) {
    case MediaError.MEDIA_ERR_ABORTED:
      return "播放请求被中断";
    case MediaError.MEDIA_ERR_NETWORK:
      return "直播数据连接中断";
    case MediaError.MEDIA_ERR_DECODE:
      return "当前画面解码失败";
    case MediaError.MEDIA_ERR_SRC_NOT_SUPPORTED:
      return "当前直播地址无法播放";
    default:
      return "播放连接已中断";
  }
}
