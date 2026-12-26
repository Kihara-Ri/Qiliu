// Keep native summary keyboard activation, focus and disclosure semantics.
export function animatePanelDetails(panel: HTMLElement): void {
  const reduced = window.matchMedia("(prefers-reduced-motion: reduce)");
  const timing = { duration: 220, easing: "cubic-bezier(.2,.75,.25,1)" };
  panel.querySelectorAll("details").forEach(details => {
    const summary = details.querySelector(":scope > summary");
    let animation: Animation | undefined;
    let expanding = details.open;
    summary?.addEventListener("click", event => {
      if (reduced.matches) return;
      event.preventDefault();
      const from = details.getBoundingClientRect().height;
      expanding = animation ? !expanding : !details.open;
      animation?.cancel();
      details.open = expanding;
      const to = details.getBoundingClientRect().height;
      details.open = true;
      details.style.overflow = "clip";
      animation = details.animate([{ height: from + "px" }, { height: to + "px" }], timing);
      animation.onfinish = () => {
        details.open = expanding;
        details.style.removeProperty("overflow");
        animation = undefined;
      };
    });
  });
}
