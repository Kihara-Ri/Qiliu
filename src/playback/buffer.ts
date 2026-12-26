export function bufferedRanges(video: HTMLVideoElement): string {
  const parts: string[] = [];
  for (let i = 0; i < video.buffered.length; i += 1) {
    parts.push(`${video.buffered.start(i).toFixed(2)}-${video.buffered.end(i).toFixed(2)}`);
  }
  return `[${parts.join(",")}]`;
}

export function bufferedAhead(video: HTMLVideoElement): number | null {
  const currentTime = video.currentTime;
  for (let index = 0; index < video.buffered.length; index += 1) {
    const start = video.buffered.start(index);
    const end = video.buffered.end(index);
    if (currentTime >= start - 0.05 && currentTime <= end + 0.05) {
      return Math.max(0, end - currentTime);
    }
  }
  return video.readyState > HTMLMediaElement.HAVE_NOTHING ? 0 : null;
}

export function bufferedResumePosition(video: HTMLVideoElement, reserve: number): number | null {
  const currentTime = video.currentTime;
  for (let index = 0; index < video.buffered.length; index += 1) {
    const start = video.buffered.start(index);
    const end = video.buffered.end(index);
    const target = currentTime < start ? start + 0.05 : currentTime;
    // Check each contiguous range separately, never sum across timestamp gaps.
    if (Number.isFinite(target) && Number.isFinite(end) && end - target >= reserve) {
      return target;
    }
  }
  return null;
}
