import type { PlaybackSupervisor } from "../playback-supervisor";
import { element } from "./dom";

const VOLUME_STORAGE_KEY = "simple-live.volume.v1";
const MUTED_STORAGE_KEY = "simple-live.muted.v1";

export function setupVolume(
  app: HTMLElement, video: HTMLVideoElement,
  supervisor: Pick<PlaybackSupervisor, "setMuted" | "unlockSound">, showControls: () => void,
) {
  const soundUnlock = element<HTMLButtonElement>("sound-unlock");
  const volumeToggle = element<HTMLButtonElement>("volume-toggle");
  const volumeIcon = element<HTMLElement>("volume-icon");
  const volumeSpeaker = element<HTMLElement>("volume-speaker");
  const volumeSlider = element<HTMLInputElement>("volume-slider");
  let lastAudibleVolume = readSavedVolume();
  video.volume = lastAudibleVolume;
  video.muted = window.localStorage.getItem(MUTED_STORAGE_KEY) === "true";
  renderVolumeControl();

  volumeToggle.addEventListener("click", () => void toggleMute());
  // A dragged slider must not keep the arrow and space keys afterwards.
  volumeSlider.addEventListener("pointerup", () => volumeSlider.blur());
  volumeSlider.addEventListener("input", () => void setVolumeFromSlider());
  video.addEventListener("volumechange", renderVolumeControl);
  soundUnlock.addEventListener("click", () => void restoreSound());
  video.addEventListener("click", handleVideoClick);
  function handleVideoClick(): void {
    if (!soundUnlock.hidden) void restoreSound();
  }
  app.addEventListener("wheel", (event) => {
    const target = event.target;
    if (!(target instanceof Element) || target.closest(".settings-panel, .settings-modal-backdrop, .stream-select-menu, .danmaku-panel")) return;
    event.preventDefault();
    void nudgeVolume(event.deltaY < 0 ? 0.05 : -0.05);
  }, { passive: false });

  async function nudgeVolume(delta: number): Promise<void> {
    const next = Math.min(1, Math.max(0, Math.round((video.muted ? 0 : video.volume) * 20 + delta * 20) / 20));
    volumeSlider.value = String(Math.round(next * 100));
    showControls();
    await setVolumeFromSlider();
  }

  async function toggleMute(): Promise<void> {
    const currentlySilent = video.muted || video.volume === 0;
    if (currentlySilent && video.volume === 0) {
      video.volume = lastAudibleVolume > 0 ? lastAudibleVolume : 0.8;
    }

    await supervisor.setMuted(!currentlySilent);
    persistAudioPreference();
    renderVolumeControl();
  }

  async function setVolumeFromSlider(): Promise<void> {
    const volume = Math.min(1, Math.max(0, Number(volumeSlider.value) / 100));
    video.volume = volume;

    if (volume > 0) {
      lastAudibleVolume = volume;
      if (video.muted) await supervisor.setMuted(false);
    } else if (!video.muted) {
      await supervisor.setMuted(true);
    }

    persistAudioPreference();
    renderVolumeControl();
  }

  async function restoreSound(): Promise<void> {
    if (video.volume === 0) video.volume = lastAudibleVolume > 0 ? lastAudibleVolume : 0.8;
    await supervisor.unlockSound();
    if (!video.muted) persistAudioPreference();
    renderVolumeControl();
  }

  function renderVolumeControl(): void {
    const silent = video.muted || video.volume === 0;
    const volumePercent = Math.round(video.volume * 100);
    const volumeLevel = silent
      ? "muted"
      : volumePercent <= 33
        ? "low"
        : volumePercent <= 66
          ? "medium"
          : "high";
    volumeSlider.value = String(silent ? 0 : volumePercent);
    volumeSlider.style.setProperty("--volume-progress", `${silent ? 0 : volumePercent}%`);
    volumeToggle.setAttribute("aria-pressed", String(silent));
    volumeToggle.setAttribute("aria-label", silent ? "取消静音" : "静音");
    volumeToggle.title = silent ? "取消静音" : "静音";
    volumeIcon.dataset.level = volumeLevel;
    volumeSpeaker.classList.toggle("bi-volume-off-fill", !silent);
    volumeSpeaker.classList.toggle("bi-volume-mute-fill", silent);
  }

  function persistAudioPreference(): void {
    window.localStorage.setItem(VOLUME_STORAGE_KEY, String(lastAudibleVolume));
    window.localStorage.setItem(MUTED_STORAGE_KEY, String(video.muted || video.volume === 0));
  }

  function readSavedVolume(): number {
    const savedVolume = Number(window.localStorage.getItem(VOLUME_STORAGE_KEY));
    return Number.isFinite(savedVolume) && savedVolume > 0 && savedVolume <= 1 ? savedVolume : 1;
  }

  return { toggleMute, nudgeVolume };
}
