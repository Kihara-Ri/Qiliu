import { element } from "./dom";

interface HudActions {
  readonly panelOpen: boolean;
  /** A picture is on screen, so there is something to uncover. */
  readonly watching: boolean;
  readonly selecting: boolean;
  sleep(): void;
}

/** The title and control bar over the picture: when they stay, and what a touch means. */
export function setupHud(app: HTMLElement, video: HTMLVideoElement, actions: HudActions) {
  const hud = element<HTMLElement>("hud");
  const soundUnlock = element<HTMLElement>("sound-unlock");
  let shownAtPress = true;
  let uncoverOnTap = false;

  document.addEventListener("pointerdown", (event) => {
    shownAtPress = getComputedStyle(hud).visibility === "visible";
    uncoverOnTap = event.pointerType === "touch" && shownAtPress && actions.watching
      && !actions.panelOpen && !actions.selecting && soundUnlock.hidden;
  }, { capture: true, passive: true });
  hud.addEventListener("click", (event) => {
    // The tap that brings the controls back must not also press the one that appears under the finger.
    if (shownAtPress || event.detail === 0) return;
    event.preventDefault();
    event.stopPropagation();
  }, { capture: true });
  // Pressing with a pointer leaves the keyboard shortcuts with the player.
  hud.addEventListener("mousedown", (event) => {
    if (event.target instanceof Element && event.target.closest("button")) event.preventDefault();
  });
  app.addEventListener("click", (event) => {
    if (event.target === video && uncoverOnTap) actions.sleep();
  });

  return {
    /** Keep the controls while a menu, a message or the keyboard is using them. */
    held: () => actions.selecting || Boolean(hud.querySelector(".panel-notice.is-visible, :focus-visible")),
  };
}
