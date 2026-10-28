export interface IptvChannel {
  id: string;
  name: string;
  aliases: string[];
  country: string;
  languages: string[];
  categories: string[];
  logo: string;
  lineCount: number;
  labels: string[];
}

export interface IptvCatalog {
  channels: IptvChannel[];
  fetchedAt: number;
  stale: boolean;
  warning: string;
}

export interface IptvFilters {
  query?: string;
  country?: string;
  language?: string;
  category?: string;
}

export function filterChannels(channels: readonly IptvChannel[], filters: IptvFilters): IptvChannel[] {
  const query = filters.query?.trim().toLocaleLowerCase() || "";
  return channels.filter(channel =>
    (!filters.country || channel.country === filters.country)
    && (!filters.language || channel.languages.includes(filters.language))
    && (!filters.category || channel.categories.includes(filters.category))
    && (!query || [channel.name, channel.id, ...channel.aliases].some(value => value.toLocaleLowerCase().includes(query))));
}

export function pageChannels(channels: readonly IptvChannel[], requestedPage: number, size = 40): {
  items: IptvChannel[]; page: number; pageCount: number;
} {
  const pageCount = Math.max(1, Math.ceil(channels.length / size));
  const page = Math.max(0, Math.min(requestedPage, pageCount - 1));
  return { items: channels.slice(page * size, (page + 1) * size), page, pageCount };
}
