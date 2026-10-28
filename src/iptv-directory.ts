import { invoke } from "@tauri-apps/api/core";
import { filterChannels, pageChannels, type IptvCatalog, type IptvChannel } from "./iptv-catalog";

const countries: Record<string, string> = { CN: "中国", JP: "日本", TW: "台湾", HK: "香港", MO: "澳门", US: "美国", GB: "英国", KR: "韩国", FR: "法国", DE: "德国", CA: "加拿大", AU: "澳大利亚", SG: "新加坡", IN: "印度" };
const languages: Record<string, string> = { zho: "中文", cmn: "普通话", yue: "粤语", jpn: "日语", eng: "英语", kor: "韩语", fra: "法语", deu: "德语", spa: "西班牙语", rus: "俄语", por: "葡萄牙语", ara: "阿拉伯语", hin: "印地语" };
const categories: Record<string, string> = { news: "新闻", general: "综合", music: "音乐", movies: "电影", sports: "体育", kids: "少儿", documentary: "纪录片", education: "教育", entertainment: "娱乐", culture: "文化", animation: "动画", business: "财经", science: "科学", travel: "旅行", weather: "天气", cooking: "烹饪", lifestyle: "生活", family: "家庭", classic: "经典", comedy: "喜剧", auto: "汽车", series: "剧集", religious: "宗教", shop: "购物", outdoor: "户外", public: "公共", legislative: "议会", relax: "放松", interactive: "互动" };

interface DirectoryActions {
  play(channel: IptvChannel): void;
  save(channel: IptvChannel): void;
  isSaved(id: string): boolean;
}

export class IptvDirectory {
  private catalog: IptvCatalog | null = null;
  private loading = false;
  private page = 0;
  private searchTimer: ReturnType<typeof setTimeout> | undefined;
  private readonly search: HTMLInputElement;
  private readonly country: HTMLSelectElement;
  private readonly language: HTMLSelectElement;
  private readonly category: HTMLSelectElement;
  private readonly status: HTMLElement;
  private readonly list: HTMLElement;
  private readonly refresh: HTMLButtonElement;
  private readonly previous: HTMLButtonElement;
  private readonly next: HTMLButtonElement;
  private readonly pageLabel: HTMLElement;
  private readonly count: HTMLElement;

  constructor(private root: HTMLElement, private actions: DirectoryActions) {
    const get = <T extends HTMLElement>(id: string): T => {
      const node = root.querySelector<T>(`#${id}`);
      if (!node) throw new Error(`Missing IPTV control: ${id}`);
      return node;
    };
    this.search = get("iptv-search"); this.country = get("iptv-country");
    this.language = get("iptv-language"); this.category = get("iptv-category");
    this.status = get("iptv-status"); this.list = get("iptv-list"); this.refresh = get("iptv-refresh");
    this.previous = get("iptv-previous"); this.next = get("iptv-next");
    this.pageLabel = get("iptv-page"); this.count = get("iptv-count");
    this.refresh.addEventListener("click", () => { void this.load(true); });
    this.search.addEventListener("input", () => {
      clearTimeout(this.searchTimer);
      this.searchTimer = setTimeout(() => { this.page = 0; this.render(); }, 120);
    });
    for (const control of [this.country, this.language, this.category]) {
      control.addEventListener("change", () => { this.page = 0; this.render(); });
    }
    this.previous.addEventListener("click", () => { this.page--; this.render(); });
    this.next.addEventListener("click", () => { this.page++; this.render(); });
  }

  show(): void { if (!this.catalog && !this.loading) void this.load(false); }

  refreshFavorites(): void {
    for (const button of this.root.querySelectorAll<HTMLButtonElement>("[data-save-channel]")) {
      const saved = this.actions.isSaved(button.dataset.saveChannel!);
      button.textContent = saved ? "已收藏" : "收藏";
      button.disabled = saved;
    }
  }

  private async load(refresh: boolean): Promise<void> {
    if (this.loading) return;
    this.loading = true;
    this.refresh.disabled = true;
    this.list.setAttribute("aria-busy", "true");
    this.status.textContent = this.catalog ? "正在刷新频道目录…" : "首次加载需要下载频道目录，请稍候…";
    try {
      this.catalog = await invoke<IptvCatalog>("get_iptv_catalog", { refresh });
      this.fillFilter(this.country, this.catalog.channels.map(c => c.country), countries);
      this.fillFilter(this.language, this.catalog.channels.flatMap(c => c.languages), languages);
      this.fillFilter(this.category, this.catalog.channels.flatMap(c => c.categories), categories);
      this.status.textContent = this.catalog.warning || `目录更新于 ${new Date(this.catalog.fetchedAt).toLocaleString()}${this.catalog.stale ? " · 缓存已过期" : ""}`;
      this.render();
    } catch (error) {
      this.status.textContent = String(error);
    } finally {
      this.loading = false;
      this.refresh.disabled = false;
      this.list.setAttribute("aria-busy", "false");
    }
  }

  private fillFilter(select: HTMLSelectElement, values: string[], names: Record<string, string>): void {
    const selected = select.value;
    while (select.options.length > 1) select.remove(1);
    for (const value of [...new Set(values)].filter(Boolean).sort()) {
      const option = document.createElement("option");
      option.value = value;
      option.textContent = names[value] ? `${names[value]} · ${value}` : value;
      select.append(option);
    }
    select.value = [...select.options].some(o => o.value === selected) ? selected : "";
  }

  private render(): void {
    if (!this.catalog) return;
    const filtered = filterChannels(this.catalog.channels, { query: this.search.value, country: this.country.value, language: this.language.value, category: this.category.value });
    const result = pageChannels(filtered, this.page);
    this.page = result.page;
    this.count.textContent = `${filtered.length} 个频道`;
    this.pageLabel.textContent = `${result.page + 1} / ${result.pageCount}`;
    this.previous.disabled = result.page === 0;
    this.next.disabled = result.page + 1 >= result.pageCount;
    this.list.replaceChildren(...result.items.map(channel => this.row(channel)));
    if (filtered.length === 0) {
      const empty = document.createElement("p"); empty.className = "iptv-empty";
      empty.textContent = "没有匹配的频道，试试其他关键词或筛选条件";
      this.list.append(empty);
    }
    this.refreshFavorites();
  }

  private row(channel: IptvChannel): HTMLElement {
    const row = document.createElement("div"); row.className = "favorite-row iptv-row";
    const play = document.createElement("button"); play.type = "button"; play.className = "favorite-select";
    play.setAttribute("aria-label", `播放 ${channel.name}`);
    play.addEventListener("click", () => this.actions.play(channel));
    const avatar = document.createElement("span"); avatar.className = "favorite-avatar"; avatar.textContent = "TV";
    if (channel.logo) {
      const image = document.createElement("img"); image.src = channel.logo; image.alt = "";
      image.loading = "lazy"; image.referrerPolicy = "no-referrer";
      image.addEventListener("error", () => image.remove(), { once: true }); avatar.append(image);
    }
    const copy = document.createElement("span"); copy.className = "favorite-copy";
    const name = document.createElement("span"); name.className = "favorite-title"; name.textContent = channel.name;
    const meta = document.createElement("span"); meta.className = "favorite-subtitle";
    meta.textContent = [countries[channel.country] || channel.country, ...channel.languages.map(l => languages[l] || l), `${channel.lineCount} 条线路`, ...(channel.labels.includes("Geo-blocked") ? ["地区限制"] : [])].filter(Boolean).join(" · ");
    copy.append(name, meta); play.append(avatar, copy);
    const save = document.createElement("button"); save.type = "button"; save.className = "iptv-save";
    save.dataset.saveChannel = channel.id; save.setAttribute("aria-label", `收藏 ${channel.name}`);
    save.addEventListener("click", () => { this.actions.save(channel); this.refreshFavorites(); });
    row.append(play, save);
    return row;
  }
}
