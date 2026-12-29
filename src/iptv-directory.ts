import { invoke } from "@tauri-apps/api/core";
import { StreamSelect } from "./stream-select";
import type { SourceItem } from "./ui/favorite-row";
import { filterChannels, pageChannels, type IptvCatalog, type IptvChannel } from "./iptv-catalog";

const countries: Record<string, string> = { CN: "中国", JP: "日本", TW: "台湾", HK: "香港", MO: "澳门", US: "美国", GB: "英国", KR: "韩国", FR: "法国", DE: "德国", CA: "加拿大", AU: "澳大利亚", SG: "新加坡", IN: "印度" };
const languages: Record<string, string> = { zho: "中文", cmn: "普通话", yue: "粤语", jpn: "日语", eng: "英语", kor: "韩语", fra: "法语", deu: "德语", spa: "西班牙语", rus: "俄语", por: "葡萄牙语", ara: "阿拉伯语", hin: "印地语" };
const categories: Record<string, string> = { news: "新闻", general: "综合", music: "音乐", movies: "电影", sports: "体育", kids: "少儿", documentary: "纪录片", education: "教育", entertainment: "娱乐", culture: "文化", animation: "动画", business: "财经", science: "科学", travel: "旅行", weather: "天气", cooking: "烹饪", lifestyle: "生活", family: "家庭", classic: "经典", comedy: "喜剧", auto: "汽车", series: "剧集", religious: "宗教", shop: "购物", outdoor: "户外", public: "公共", legislative: "议会", relax: "放松", interactive: "互动" };

interface DirectoryActions {
  row(item: SourceItem): HTMLElement;
  /** The catalog, or the reason it is missing, changed. */
  changed(): void;
}

export class IptvDirectory {
  private catalog: IptvCatalog | null = null;
  private loading = false;
  private failure = "";
  private matches: IptvChannel[] = [];
  private page = 0;
  private readonly country: StreamSelect;
  private readonly language: StreamSelect;
  private readonly category: StreamSelect;
  /** A region chosen before the catalog arrived. */
  private wantedRegion: string | null = null;
  private readonly summary = control("iptv-summary");
  private readonly status = control("iptv-status");
  private readonly list = control("iptv-list");
  private readonly refresh = control<HTMLButtonElement>("iptv-refresh");
  private readonly end = control("iptv-end");
  private readonly more: IntersectionObserver;

  constructor(private readonly root: HTMLElement, private readonly actions: DirectoryActions) {
    this.country = new StreamSelect(control<HTMLButtonElement>("iptv-country"), { placement: "bottom", minWidth: 168 });
    this.language = new StreamSelect(control<HTMLButtonElement>("iptv-language"), { placement: "bottom", minWidth: 168 });
    this.category = new StreamSelect(control<HTMLButtonElement>("iptv-category"), { placement: "bottom", minWidth: 168 });
    this.country.update([{ value: "", label: "全部地区" }], "");
    this.language.update([{ value: "", label: "全部语言" }], "");
    this.category.update([{ value: "", label: "全部分类" }], "");
    this.refresh.addEventListener("click", () => { void this.load(true); });
    for (const select of [this.country, this.language, this.category]) {
      select.addEventListener("change", () => this.render());
    }
    // The next batch is added just before the reader reaches the end of the list.
    this.more = new IntersectionObserver(entries => {
      if (entries.some(entry => entry.isIntersecting)) this.append();
    }, { root, rootMargin: "600px 0px" });
  }

  /** Loads the catalog the first time somebody needs it. */
  show(): void { if (!this.catalog && !this.loading) void this.load(false); }

  /** Text explaining why search cannot include channels yet. */
  get notice(): string { return this.catalog ? "" : this.loading ? "正在加载频道目录…" : this.failure; }

  search(query: string): SourceItem[] {
    return this.catalog ? filterChannels(this.catalog.channels, { query }).map(channelItem) : [];
  }

  /** Narrows the list to one region, or to none, with the other filters cleared. */
  choose(region: string): void {
    this.wantedRegion = region;
    if (this.catalog) this.applyRegion();
    else this.show();
  }

  /** The listed channels among these catalog ids, in the order asked for. */
  find(ids: readonly string[]): SourceItem[] {
    const channels = this.catalog?.channels ?? [];
    return ids.flatMap(id => {
      const channel = channels.find(other => `iptv:${other.id}` === id);
      return channel ? [channelItem(channel)] : [];
    });
  }

  private applyRegion(): void {
    if (this.wantedRegion === null) return;
    this.language.value = this.category.value = "";
    this.country.value = this.wantedRegion;
    this.wantedRegion = null;
    this.render();
  }

  private async load(refresh: boolean): Promise<void> {
    if (this.loading) return;
    this.loading = true;
    this.failure = "";
    this.refresh.disabled = true;
    this.list.setAttribute("aria-busy", "true");
    this.status.textContent = this.catalog ? "正在刷新频道目录…" : "正在加载频道目录，首次需要稍等片刻…";
    this.actions.changed();
    try {
      this.catalog = await invoke<IptvCatalog>("get_iptv_catalog", { refresh });
      this.fillFilter(this.country, "全部地区", this.catalog.channels.map(c => c.country), countries);
      this.fillFilter(this.language, "全部语言", this.catalog.channels.flatMap(c => c.languages), languages);
      this.fillFilter(this.category, "全部分类", this.catalog.channels.flatMap(c => c.categories), categories);
      this.status.textContent = this.catalog.warning || "";
      this.render();
      this.applyRegion();
    } catch (error) {
      this.failure = String(error);
      this.status.textContent = this.failure;
    } finally {
      this.loading = false;
      this.refresh.disabled = false;
      this.list.setAttribute("aria-busy", "false");
      this.actions.changed();
    }
  }

  private fillFilter(select: StreamSelect, allLabel: string, values: string[], names: Record<string, string>): void {
    const selected = select.value;
    // Named values first; codes without a Chinese name follow.
    const sorted = [...new Set(values)].filter(Boolean)
      .sort((a, b) => Number(b in names) - Number(a in names) || a.localeCompare(b));
    const options = [
      { value: "", label: allLabel },
      ...sorted.map(value => ({ value, label: names[value] || value })),
    ];
    const next = options.some(o => o.value === selected) ? selected : "";
    select.update(options, next);
  }

  private render(): void {
    if (!this.catalog) return;
    this.matches = filterChannels(this.catalog.channels, {
      country: this.country.value, language: this.language.value, category: this.category.value,
    });
    this.page = 0;
    this.root.scrollTop = 0;
    const updated = new Date(this.catalog.fetchedAt).toLocaleDateString();
    this.summary.textContent = `${this.matches.length} 个频道，目录更新于 ${updated}${this.catalog.stale ? "（已过期）" : ""}`;
    this.list.replaceChildren();
    if (this.matches.length) this.append();
    else this.list.append(this.empty());
  }

  private append(): void {
    const result = pageChannels(this.matches, this.page);
    if (this.page >= result.pageCount || !result.items.length) return;
    this.page++;
    this.list.append(...result.items.map(channel => this.actions.row(channelItem(channel))));
    // Observing again reports the current position, so a tall view keeps filling.
    this.more.unobserve(this.end);
    if (this.page < result.pageCount) this.more.observe(this.end);
  }

  private empty(): HTMLElement {
    const empty = document.createElement("div");
    empty.className = "list-empty";
    empty.textContent = "没有符合条件的频道。";
    const clear = document.createElement("button");
    clear.type = "button";
    clear.className = "panel-button";
    clear.textContent = "清除筛选";
    clear.addEventListener("click", () => {
      this.country.value = this.language.value = this.category.value = "";
      if (this.catalog) {
        this.fillFilter(this.country, "全部地区", this.catalog.channels.map(c => c.country), countries);
        this.fillFilter(this.language, "全部语言", this.catalog.channels.flatMap(c => c.languages), languages);
        this.fillFilter(this.category, "全部分类", this.catalog.channels.flatMap(c => c.categories), categories);
      }
      this.render();
      control("iptv-country").focus();
    });
    empty.append(clear);
    return empty;
  }
}

function channelItem(channel: IptvChannel): SourceItem {
  return {
    id: `iptv:${channel.id}`,
    source: `iptv://channel/${channel.id}`,
    name: channel.name,
    detail: [countries[channel.country] || channel.country, ...channel.languages.map(l => languages[l] || l),
      ...(channel.labels.includes("Geo-blocked") ? ["地区限制"] : [])].filter(Boolean),
    image: channel.logo,
    tv: true,
    region: channel.country || undefined,
  };
}

function control<T extends HTMLElement = HTMLElement>(id: string): T {
  const node = document.getElementById(id);
  if (!node) throw new Error(`Missing IPTV control: ${id}`);
  return node as T;
}
