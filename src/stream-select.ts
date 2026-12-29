export interface StreamSelectOption {
  value: string | number;
  label: string;
  detail?: string;
}

export interface StreamSelectConfig {
  hoverOpen?: boolean;
  placement?: "top" | "bottom";
  minWidth?: number;
}

const HOVER_CLOSE_DELAY_MS = 150;
const CLOSE_ANIMATION_MS = 170;

/** App-styled single selection with ruler-like slide-out/retract transitions and optional hover trigger. */
export class StreamSelect extends EventTarget {
  private static current: StreamSelect | null = null;
  value = "";
  private options: StreamSelectOption[] = [];
  private readonly menu = document.createElement("div");
  private readonly body = document.createElement("div");
  // Held still while the body slides, so the top edge uncovers it like a tape measure.
  private readonly list = document.createElement("div");
  private active = 0;
  private readonly name: string;
  private readonly hoverOpen: boolean;
  private readonly placement: "top" | "bottom";
  private readonly minWidth: number;
  private openState = false;
  private openedByHoverAt = 0;
  private hoverCloseTimer: number | undefined;
  private hideTimer: number | undefined;
  private readonly reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)");

  constructor(private readonly trigger: HTMLButtonElement, config: StreamSelectConfig = {}) {
    super();
    this.hoverOpen = Boolean(config.hoverOpen);
    this.placement = config.placement ?? "top";
    this.minWidth = config.minWidth ?? 132;
    this.menu.id = `${trigger.id}-options`;
    this.menu.className = "stream-select-menu";
    this.menu.dataset.placement = this.placement;
    this.menu.setAttribute("popover", "manual");
    this.menu.setAttribute("role", "listbox");
    this.name = trigger.getAttribute("aria-label") || "选项";
    this.menu.setAttribute("aria-label", this.name);
    this.body.className = "stream-select-body";
    this.list.className = "stream-select-list";
    this.body.append(this.list);
    this.menu.append(this.body);
    trigger.setAttribute("aria-haspopup", "listbox");
    trigger.setAttribute("aria-controls", this.menu.id);
    trigger.setAttribute("aria-expanded", "false");
    trigger.after(this.menu);

    document.addEventListener("pointerdown", (event) => {
      if (!this.openState) return;
      const target = event.target as Node | null;
      if (target && (this.trigger.contains(target) || this.menu.contains(target))) return;
      this.close(false);
    }, true);

    trigger.addEventListener("click", () => {
      if (this.openState) {
        if (performance.now() - this.openedByHoverAt < 350) return;
        this.close(false);
      } else {
        this.open(true);
      }
    });
    trigger.addEventListener("keydown", (event) => {
      if (event.key === "ArrowDown" || event.key === "ArrowUp") {
        event.preventDefault();
        this.open(true);
      }
    });

    if (this.hoverOpen) {
      const cancelHoverClose = () => {
        window.clearTimeout(this.hoverCloseTimer);
        this.hoverCloseTimer = undefined;
      };
      const scheduleHoverClose = () => {
        cancelHoverClose();
        this.hoverCloseTimer = window.setTimeout(() => {
          this.hoverCloseTimer = undefined;
          if (!this.trigger.matches(":hover") && !this.menu.matches(":hover") && !this.menu.contains(document.activeElement)) {
            this.close(false);
          }
        }, HOVER_CLOSE_DELAY_MS);
      };
      trigger.addEventListener("pointerenter", (event) => {
        if (event.pointerType === "touch") return;
        cancelHoverClose();
        if (!this.openState) {
          this.openedByHoverAt = performance.now();
          this.open(false);
        }
      });
      trigger.addEventListener("pointerleave", (event) => {
        if (event.pointerType === "touch") return;
        scheduleHoverClose();
      });
      this.menu.addEventListener("pointerenter", (event) => {
        if (event.pointerType === "touch") return;
        cancelHoverClose();
      });
      this.menu.addEventListener("pointerleave", (event) => {
        if (event.pointerType === "touch") return;
        scheduleHoverClose();
      });
    }

    this.menu.addEventListener("toggle", () => {
      if (!this.menu.matches(":popover-open")) {
        window.clearTimeout(this.hideTimer);
        window.clearTimeout(this.hoverCloseTimer);
        this.openState = false;
        this.menu.classList.remove("is-open");
        trigger.setAttribute("aria-expanded", "false");
        this.join(null);
      }
    });

    this.menu.addEventListener("keydown", (event) => {
      const keys = ["ArrowDown", "ArrowUp", "Home", "End", "Escape", "Tab"];
      if (!keys.includes(event.key)) return;
      if (event.key === "Tab" || event.key === "Escape") {
        this.close(true);
        if (event.key === "Escape") { event.preventDefault(); event.stopPropagation(); }
        return;
      }
      event.preventDefault();
      this.active = event.key === "Home" ? 0 : event.key === "End" ? this.options.length - 1
        : (this.active + (event.key === (this.menu.dataset.placement === "top" ? "ArrowUp" : "ArrowDown") ? 1 : -1)
          + this.options.length) % this.options.length;
      (this.list.children[this.active] as HTMLElement)?.focus();
    });

    window.addEventListener("resize", () => this.close(false));
  }

  set disabled(disabled: boolean) {
    this.trigger.disabled = disabled;
    if (disabled) this.close(false);
  }

  update(options: StreamSelectOption[], selected: string | number = this.value): void {
    const normalizedSelected = String(selected);
    const changed = JSON.stringify(options) !== JSON.stringify(this.options);
    const matched = options.find((option) => String(option.value) === normalizedSelected) ?? options[0];
    const value = matched ? String(matched.value) : "";
    if (!changed && value === this.value) return;
    this.options = options;
    this.value = value;
    const label = matched?.label ?? "";
    this.trigger.hidden = !options.length;
    this.trigger.textContent = label;
    this.trigger.setAttribute("aria-label", `${this.name}：${label}`);
    this.trigger.removeAttribute("title");
    this.list.replaceChildren(...options.map((option) => {
      const button = document.createElement("button");
      button.type = "button";
      button.tabIndex = -1;
      button.setAttribute("role", "option");
      button.dataset.value = String(option.value);
      button.setAttribute("aria-selected", String(String(option.value) === value));
      const main = document.createElement("span");
      main.className = "option-label";
      main.textContent = option.label;
      button.append(main);
      if (option.detail) {
        const detail = document.createElement("span");
        detail.className = "option-detail";
        detail.textContent = option.detail;
        button.append(detail);
      }
      button.addEventListener("click", (event) => {
        // After a pointer choice the keyboard goes back to the player.
        this.close(event.detail === 0);
        if (this.value === String(option.value)) return;
        this.update(this.options, option.value);
        this.dispatchEvent(new Event("change"));
      });
      return button;
    }));
  }

  private open(focusOption: boolean): void {
    if (this.trigger.disabled || !this.options.length) return;
    if (StreamSelect.current && StreamSelect.current !== this) {
      StreamSelect.current.close(false);
    }
    StreamSelect.current = this;
    window.clearTimeout(this.hideTimer);
    window.clearTimeout(this.hoverCloseTimer);
    if (!this.menu.matches(":popover-open")) {
      this.menu.classList.remove("is-open");
      this.menu.showPopover();
    }
    this.position();
    this.openState = true;
    this.trigger.setAttribute("aria-expanded", "true");
    // Force layout so the transition runs smoothly from closed -> open.
    void this.menu.offsetHeight;
    this.menu.classList.add("is-open");
    this.active = Math.max(0, this.options.findIndex((option) => String(option.value) === this.value));
    const currentButton = this.list.children[this.active] as HTMLElement | undefined;
    if (currentButton && this.body.scrollHeight > this.body.clientHeight) {
      const top = currentButton.offsetTop;
      const bottom = top + currentButton.offsetHeight;
      if (top < this.body.scrollTop) this.body.scrollTop = Math.max(0, top - 5);
      else if (bottom > this.body.scrollTop + this.body.clientHeight) {
        this.body.scrollTop = bottom - this.body.clientHeight + 5;
      }
    }
    if (focusOption) currentButton?.focus();
  }

  private position(): void {
    const rect = this.trigger.getBoundingClientRect();
    const minW = Math.min(Math.max(rect.width, this.minWidth), window.innerWidth - 24);
    this.menu.style.minWidth = `${this.placement === "top" ? rect.width : minW}px`;
    this.menu.style.maxWidth = `${Math.min(236, window.innerWidth - 24)}px`;
    this.menu.style.top = "auto";
    this.menu.style.bottom = "auto";
    this.menu.style.right = "auto";
    const menuW = Math.max(this.body.offsetWidth, this.placement === "top" ? rect.width : minW);
    const menuH = this.body.offsetHeight;

    const barRect = this.placement === "top"
      ? this.trigger.closest(".control-bar")?.getBoundingClientRect() ?? rect
      : rect;

    let actualPlacement = this.placement;
    if (this.placement === "top") {
      if (barRect.top - menuH >= 12) {
        // Flush with the control bar: the two read as one shape.
        this.menu.style.bottom = `${window.innerHeight - barRect.top}px`;
      } else {
        this.menu.style.top = `${Math.min(window.innerHeight - menuH - 12, Math.round(barRect.bottom + 4))}px`;
        actualPlacement = "bottom";
      }
    } else if (rect.bottom + menuH + 6 <= window.innerHeight - 12) {
      this.menu.style.top = `${Math.round(rect.bottom + 4)}px`;
    } else {
      this.menu.style.bottom = `${Math.round(window.innerHeight - rect.top + 4)}px`;
      actualPlacement = "top";
    }

    const centeredLeft = this.placement === "top"
      ? rect.left + rect.width / 2 - menuW / 2
      : rect.left;
    const left = Math.round(Math.max(12, Math.min(centeredLeft, window.innerWidth - menuW - 12)));
    this.menu.dataset.placement = actualPlacement;
    this.menu.style.left = `${left}px`;
    this.join(actualPlacement === "top" && this.placement === "top" ? { left, width: menuW } : null);
  }

  /** Opens the control bar's top edge where the ruler comes out of it. */
  private join(span: { left: number; width: number } | null): void {
    const bar = this.trigger.closest<HTMLElement>(".control-bar");
    if (!bar) return;
    bar.classList.toggle("has-ruler", Boolean(span));
    if (!span) return;
    const origin = bar.getBoundingClientRect().left;
    bar.style.setProperty("--ruler-from", `${span.left - origin + 1}px`);
    bar.style.setProperty("--ruler-to", `${span.left + span.width - origin - 1}px`);
  }

  get isOpen(): boolean { return this.openState; }

  close(focus = true): void {
    window.clearTimeout(this.hoverCloseTimer);
    if (StreamSelect.current === this) StreamSelect.current = null;
    if (!this.menu.matches(":popover-open")) {
      this.openState = false;
      this.trigger.setAttribute("aria-expanded", "false");
      return;
    }
    this.openState = false;
    this.trigger.setAttribute("aria-expanded", "false");
    this.menu.classList.remove("is-open");
    if (focus) this.trigger.focus();

    const finish = () => {
      window.clearTimeout(this.hideTimer);
      this.hideTimer = undefined;
      if (!this.openState && this.menu.matches(":popover-open")) {
        this.menu.hidePopover();
        this.join(null);
      }
    };
    if (this.reducedMotion.matches) {
      finish();
      return;
    }
    window.clearTimeout(this.hideTimer);
    this.hideTimer = window.setTimeout(finish, CLOSE_ANIMATION_MS);
  }
}
