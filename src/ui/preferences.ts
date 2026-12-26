import { writeText } from "@tauri-apps/plugin-clipboard-manager";
import { element } from "./dom";

const PALETTE_STORAGE_KEY = "qiliu.watch-palette.v1";

export function setupPreferences(app: HTMLElement, settingsPanel: HTMLElement, settingsModal: HTMLElement): void {
  const navTabs = Array.from(settingsModal.querySelectorAll<HTMLButtonElement>("[data-settings-tab]"));
  const panes = Array.from(settingsModal.querySelectorAll<HTMLElement>("[data-settings-pane]"));
  const paneTitle = element<HTMLElement>("settings-pane-title");
  const scrollBox = settingsModal.querySelector<HTMLElement>(".settings-scroll");

  function selectTab(tabName: string): void {
    for (const tab of navTabs) {
      const active = tab.dataset.settingsTab === tabName;
      tab.setAttribute("aria-selected", String(active));
      if (active) paneTitle.textContent = tab.textContent?.trim() ?? "设置";
    }
    for (const pane of panes) {
      pane.hidden = pane.dataset.settingsPane !== tabName;
    }
    if (scrollBox) scrollBox.scrollTop = 0;
  }

  for (const tab of navTabs) {
    tab.addEventListener("click", () => {
      if (tab.dataset.settingsTab) selectTab(tab.dataset.settingsTab);
    });
  }

  const paletteOptions = app.querySelectorAll<HTMLInputElement>('input[name="watch-palette"]');
  const savedPalette = localStorage.getItem(PALETTE_STORAGE_KEY) === "ice" ? "ice" : "warm";
  app.dataset.palette = savedPalette;
  for (const option of paletteOptions) {
    option.checked = option.value === savedPalette;
    option.addEventListener("change", () => {
      app.dataset.palette = option.value;
      localStorage.setItem(PALETTE_STORAGE_KEY, option.value);
    });
  }
  const aboutCopyFeedback = element<HTMLOutputElement>("about-copy-feedback");
  const aboutCopyButtons = Array.from(settingsModal.querySelectorAll<HTMLButtonElement>("[data-copy-value]"));
  let aboutCopyFeedbackTimer: number | undefined;
  aboutCopyButtons.forEach((button) => {
    button.addEventListener("click", () => void copyAboutLink(button));
  });
  setupPanelTransparency();
  async function copyAboutLink(button: HTMLButtonElement): Promise<void> {
    const value = button.dataset.copyValue;
    if (!value) return;
    try {
      await writeText(value);
      window.clearTimeout(aboutCopyFeedbackTimer);
      aboutCopyButtons.forEach((item) => item.classList.toggle("is-copied", item === button));
      aboutCopyFeedback.textContent = "GitHub 链接已复制";
      aboutCopyFeedbackTimer = window.setTimeout(() => {
        button.classList.remove("is-copied");
        aboutCopyFeedback.textContent = "";
      }, 2_200);
    } catch {
      aboutCopyFeedback.textContent = "复制失败，请稍后重试";
    }
  }

  function setupPanelTransparency(): void {
    const key = "qiliu.panel-transparency.v1";
    const slider = element<HTMLInputElement>("panel-transparency");
    const output = element<HTMLOutputElement>("panel-transparency-value");
    const reset = element<HTMLButtonElement>("panel-transparency-reset");
    const solidMode = matchMedia("(prefers-reduced-transparency: reduce), (forced-colors: active)");
    const supportsGlass = CSS.supports("(backdrop-filter: blur(16px)) or (-webkit-backdrop-filter: blur(16px))");
    const saved = localStorage.getItem(key);
    let transparency = saved !== null && /^(?:100|[1-9]?\d)$/.test(saved) ? Number(saved) : null;

    function render(): void {
      if (transparency === null) settingsPanel.style.removeProperty("--user-glass-alpha");
      else settingsPanel.style.setProperty("--user-glass-alpha", `${100 - transparency}%`);

      slider.disabled = solidMode.matches || !supportsGlass;
      const value = slider.disabled ? 0 : transparency ??
        (100 - parseFloat(getComputedStyle(settingsPanel).getPropertyValue("--glass-alpha")));
      slider.value = String(value);
      slider.setAttribute("aria-valuetext", `${value}%`);
      output.value = slider.disabled ? "0%（实色）" : `${value}%`;
      reset.disabled = transparency === null;
    }

    slider.addEventListener("input", () => {
      transparency = slider.valueAsNumber;
      render();
    });
    slider.addEventListener("change", () => localStorage.setItem(key, slider.value));
    reset.addEventListener("click", () => {
      transparency = null;
      localStorage.removeItem(key);
      render();
    });
    solidMode.addEventListener("change", render);
    window.addEventListener("resize", () => { if (transparency === null) render(); });
    render();
  }
}
