//! Official iptv-org catalog, stable channel identity and scoped playback sessions.
use crate::{
    iptv_transport as transport, live_source,
    stream::{LiveStream, StreamLineOption, StreamQualityOption},
};
use base64::{engine::general_purpose::STANDARD, Engine};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::{
    collections::{HashMap, HashSet},
    path::Path,
    sync::{
        atomic::{AtomicU64, Ordering},
        Mutex,
    },
    time::{SystemTime, UNIX_EPOCH},
};

const CACHE_VERSION: u32 = 1;
const CACHE_TTL: u64 = 24 * 60 * 60;

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Channel {
    pub id: String,
    pub name: String,
    pub aliases: Vec<String>,
    pub country: String,
    pub languages: Vec<String>,
    pub categories: Vec<String>,
    pub logo: String,
    pub lines: Vec<Line>,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct Line {
    pub url: String,
    pub quality: String,
    pub labels: Vec<String>,
    pub referer: Option<String>,
    pub user_agent: Option<String>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ChannelSummary {
    id: String,
    name: String,
    aliases: Vec<String>,
    country: String,
    languages: Vec<String>,
    categories: Vec<String>,
    logo: String,
    line_count: usize,
    labels: Vec<String>,
}

#[derive(Clone, Deserialize, Serialize)]
struct CachedCatalog {
    version: u32,
    fetched_at: u64,
    channels: Vec<Channel>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CatalogView {
    channels: Vec<ChannelSummary>,
    fetched_at: u64,
    stale: bool,
    warning: String,
}

impl CachedCatalog {
    fn view(&self, warning: String) -> CatalogView {
        CatalogView {
            channels: self
                .channels
                .iter()
                .map(|c| ChannelSummary {
                    id: c.id.clone(),
                    name: c.name.clone(),
                    aliases: c.aliases.clone(),
                    country: c.country.clone(),
                    languages: c.languages.clone(),
                    categories: c.categories.clone(),
                    logo: c.logo.clone(),
                    line_count: c.lines.len(),
                    labels: c
                        .lines
                        .iter()
                        .flat_map(|l| l.labels.clone())
                        .collect::<HashSet<_>>()
                        .into_iter()
                        .collect(),
                })
                .collect(),
            fetched_at: self.fetched_at * 1000,
            stale: now().saturating_sub(self.fetched_at) >= CACHE_TTL || !warning.is_empty(),
            warning,
        }
    }
}

fn now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs()
}
fn strings(v: &Value) -> Vec<String> {
    v.as_array()
        .map(|a| {
            a.iter()
                .filter_map(|v| v.as_str().map(str::to_owned))
                .collect()
        })
        .unwrap_or_default()
}
fn field(v: &Value, key: &str) -> String {
    v[key].as_str().unwrap_or_default().to_owned()
}

pub fn channel_id(source: &str) -> Result<String, String> {
    let id = source
        .strip_prefix("iptv://channel/")
        .ok_or("IPTV 频道标识无效")?;
    if id.is_empty()
        || id.len() > 128
        || !id.as_bytes()[0].is_ascii_alphanumeric() && !matches!(id.as_bytes()[0], b'_' | b'-')
        || !id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'-' | b'.'))
    {
        return Err("IPTV 频道标识无效，请从频道目录选择".into());
    }
    Ok(id.into())
}

fn build_catalog(
    channels: Value,
    streams: Value,
    feeds: Value,
    logos: Value,
) -> Result<Vec<Channel>, String> {
    let channels = channels.as_array().ok_or("IPTV 频道数据格式异常")?;
    let streams = streams.as_array().ok_or("IPTV 线路数据格式异常")?;
    let feeds = feeds.as_array().ok_or("IPTV 语言数据格式异常")?;
    let logos = logos.as_array().ok_or("IPTV 台标数据格式异常")?;
    let mut lines: HashMap<String, Vec<Line>> = HashMap::new();
    for stream in streams {
        let id = field(stream, "channel");
        if id.is_empty() {
            continue;
        }
        let Ok(url) = transport::public_url(&field(stream, "url")) else {
            continue;
        };
        if !url.path().to_ascii_lowercase().ends_with(".m3u8") {
            continue;
        }
        let entry = lines.entry(id).or_default();
        if entry.iter().any(|line| line.url == url.as_str()) {
            continue;
        }
        let referer = stream["referrer"]
            .as_str()
            .filter(|v| !v.is_empty())
            .map(str::to_owned);
        if referer
            .as_ref()
            .is_some_and(|r| transport::public_url(r).is_err())
        {
            continue;
        }
        let user_agent = stream["user_agent"]
            .as_str()
            .filter(|v| !v.is_empty())
            .map(str::to_owned);
        if user_agent
            .as_ref()
            .is_some_and(|v| v.len() > 2048 || v.contains(['\r', '\n']))
        {
            continue;
        }
        entry.push(Line {
            url: url.to_string(),
            quality: field(stream, "quality"),
            labels: strings(&stream["labels"]),
            referer,
            user_agent,
        });
    }
    let mut languages: HashMap<String, HashSet<String>> = HashMap::new();
    for feed in feeds {
        languages
            .entry(field(feed, "channel"))
            .or_default()
            .extend(strings(&feed["languages"]));
    }
    let mut images = HashMap::new();
    // A feed logo can belong to an affiliate carrying the channel (e.g. PBS),
    // so prefer the channel-wide logo before falling back to individual feeds.
    let mut logos: Vec<_> = logos.iter().collect();
    logos.sort_by_key(|logo| logo["feed"].is_string());
    for logo in logos {
        if logo["in_use"] != true {
            continue;
        }
        let Ok(url) = transport::public_url(&field(logo, "url")) else {
            continue;
        };
        if url.scheme() == "https" {
            images
                .entry(field(logo, "channel"))
                .or_insert(url.to_string());
        }
    }
    let mut result = Vec::new();
    for c in channels {
        let id = field(c, "id");
        if channel_id(&format!("iptv://channel/{id}")).is_err()
            || c["closed"].is_string()
            || c["is_nsfw"] == true
        {
            continue;
        }
        let Some(lines) = lines.remove(&id) else {
            continue;
        };
        let mut langs: Vec<String> = languages
            .remove(&id)
            .unwrap_or_default()
            .into_iter()
            .collect();
        langs.sort();
        result.push(Channel {
            name: field(c, "name"),
            aliases: strings(&c["alt_names"]),
            country: field(c, "country"),
            languages: langs,
            categories: strings(&c["categories"]),
            logo: images.remove(&id).unwrap_or_default(),
            id,
            lines,
        });
    }
    result.sort_by(|a, b| {
        a.name
            .to_lowercase()
            .cmp(&b.name.to_lowercase())
            .then(a.id.cmp(&b.id))
    });
    if result.is_empty() {
        return Err("IPTV 目录中没有支持的 HLS 频道".into());
    }
    Ok(result)
}

fn valid_cache(cache: &CachedCatalog) -> bool {
    cache.version == CACHE_VERSION
        && cache.fetched_at > 0
        && cache.fetched_at <= now() + 300
        && !cache.channels.is_empty()
        && cache.channels.len() <= 50_000
        && cache.channels.iter().all(|c| {
            !c.lines.is_empty()
                && channel_id(&format!("iptv://channel/{}", c.id)).is_ok()
                && c.lines
                    .iter()
                    .all(|line| transport::public_url(&line.url).is_ok())
        })
}

struct Session {
    allowed: HashSet<String>,
    line: Line,
}

pub struct IptvClient {
    catalog: tauri::async_runtime::Mutex<Option<CachedCatalog>>,
    sessions: Mutex<HashMap<u64, Session>>,
    next_session: AtomicU64,
}

impl IptvClient {
    pub fn new() -> Self {
        Self {
            catalog: tauri::async_runtime::Mutex::new(None),
            sessions: Mutex::new(HashMap::new()),
            next_session: AtomicU64::new(1),
        }
    }

    pub async fn catalog(&self, cache_dir: &Path, refresh: bool) -> Result<CatalogView, String> {
        let mut saved = self.catalog.lock().await;
        let path = cache_dir.join("iptv-catalog-v1.json");
        if saved.is_none() {
            if let Ok(meta) = std::fs::metadata(&path) {
                if meta.len() <= transport::MAX_RESOURCE as u64 {
                    if let Ok(bytes) = std::fs::read(&path) {
                        if let Ok(cache) = serde_json::from_slice::<CachedCatalog>(&bytes) {
                            if valid_cache(&cache) {
                                *saved = Some(cache);
                            }
                        }
                    }
                }
            }
        }
        if !refresh {
            if let Some(cache) = saved
                .as_ref()
                .filter(|c| now().saturating_sub(c.fetched_at) < CACHE_TTL)
            {
                return Ok(cache.view(String::new()));
            }
        }
        match download_catalog().await {
            Ok(channels) => {
                let cache = CachedCatalog {
                    version: CACHE_VERSION,
                    fetched_at: now(),
                    channels,
                };
                let write = (|| -> Result<(), Box<dyn std::error::Error>> {
                    std::fs::create_dir_all(cache_dir)?;
                    let temporary = path.with_extension("tmp");
                    std::fs::write(&temporary, serde_json::to_vec(&cache)?)?;
                    // Windows rename does not replace an existing file. A lost cache is recoverable.
                    if path.exists() {
                        std::fs::remove_file(&path)?;
                    }
                    std::fs::rename(temporary, &path)?;
                    Ok(())
                })();
                let warning = if write.is_err() {
                    "目录已更新，但未能保存本机缓存".into()
                } else {
                    String::new()
                };
                let view = cache.view(warning);
                *saved = Some(cache);
                Ok(view)
            }
            Err(error) => match saved.as_ref() {
                Some(cache) => Ok(cache.view(format!("刷新失败，正在使用缓存目录：{error}"))),
                None => Err(format!("无法加载 IPTV 目录：{error}，请检查网络后重试")),
            },
        }
    }

    pub async fn resolve(
        &self,
        cache_dir: &Path,
        source: &str,
        line_index: usize,
    ) -> Result<LiveStream, String> {
        let id = channel_id(source)?;
        self.catalog(cache_dir, false).await?;
        let saved = self.catalog.lock().await;
        let channel = saved
            .as_ref()
            .and_then(|c| c.channels.iter().find(|c| c.id == id))
            .ok_or("IPTV 目录中已没有此频道，请刷新目录或选择其他频道")?;
        let index = line_index % channel.lines.len();
        let line = channel.lines[index].clone();
        let session_id = self.next_session.fetch_add(1, Ordering::Relaxed);
        let mut sessions = self.sessions.lock().map_err(|_| "IPTV 会话不可用")?;
        if sessions.len() >= 8 {
            if let Some(oldest) = sessions.keys().min().copied() {
                sessions.remove(&oldest);
            }
        }
        sessions.insert(
            session_id,
            Session {
                allowed: HashSet::from([line.url.clone()]),
                line: line.clone(),
            },
        );
        let mut stream = live_source::room("iptv", "IPTV", id, source.into());
        stream.title = channel.name.clone();
        stream.anchor = channel.name.clone();
        stream.avatar_url = channel.logo.clone();
        stream.is_live = true;
        stream.url = Some(line.url);
        stream.format = "hls".into();
        stream.line_index = index;
        stream.line_count = channel.lines.len();
        stream.line_options = channel
            .lines
            .iter()
            .enumerate()
            .map(|(i, l)| StreamLineOption {
                index: i,
                label: format!(
                    "线路 {}{}{}",
                    i + 1,
                    if l.quality.is_empty() {
                        String::new()
                    } else {
                        format!(" · {}", l.quality)
                    },
                    if l.labels.contains(&"Geo-blocked".to_string()) {
                        " · 地区限制"
                    } else {
                        ""
                    }
                ),
            })
            .collect();
        stream.line_name = stream.line_options[index].label.clone();
        stream.quality_label = if line.quality.is_empty() {
            "自动画质".into()
        } else {
            line.quality
        };
        stream.quality_options = vec![StreamQualityOption {
            value: 0,
            label: "自动画质".into(),
        }];
        stream.iptv_session_id = Some(session_id);
        Ok(stream)
    }

    #[cfg(test)]
    pub async fn read(
        &self,
        session_id: u64,
        url: &str,
        start: Option<u64>,
        end: Option<u64>,
        playlist: bool,
    ) -> Result<MediaResponse, String> {
        self.read_progress(session_id, url, start, end, playlist, None)
            .await
    }

    pub async fn read_progress(
        &self,
        session_id: u64,
        url: &str,
        start: Option<u64>,
        end: Option<u64>,
        playlist: bool,
        on_chunk: Option<tauri::ipc::Channel<MediaChunk>>,
    ) -> Result<MediaResponse, String> {
        let url = transport::public_url(url)?.to_string();
        let line = {
            let sessions = self.sessions.lock().map_err(|_| "IPTV 会话不可用")?;
            let session = sessions.get(&session_id).ok_or("IPTV 播放会话已过期")?;
            if !session.allowed.contains(&url) {
                return Err("IPTV 资源不属于当前播放清单".into());
            }
            session.line.clone()
        };
        let range = transport::range_header(start, end)?;
        let streamed = on_chunk.is_some() && !playlist;
        let emit_chunk = |bytes: &[u8], loaded: usize, total: Option<u64>| -> Result<(), String> {
            if let Some(channel) = &on_chunk {
                channel
                    .send(MediaChunk {
                        data: STANDARD.encode(bytes),
                        loaded,
                        total,
                        done: false,
                    })
                    .map_err(|_| "IPTV 播放已取消".to_string())?;
            }
            Ok(())
        };
        let sink: Option<&transport::ChunkSink<'_>> =
            if streamed { Some(&emit_chunk) } else { None };
        let resource = transport::fetch_with_progress(
            &url,
            line.referer.as_deref(),
            line.user_agent.as_deref(),
            range.as_deref(),
            sink,
        )
        .await?;
        if playlist {
            if resource.bytes.len() > 2 * 1024 * 1024 {
                return Err("IPTV 播放清单过大".into());
            }
            let text = std::str::from_utf8(&resource.bytes).map_err(|_| "IPTV 清单编码无效")?;
            let children = transport::playlist_children(text, &resource.url)?;
            let mut sessions = self.sessions.lock().map_err(|_| "IPTV 会话不可用")?;
            let session = sessions.get_mut(&session_id).ok_or("IPTV 播放会话已过期")?;
            if session.allowed.len() + children.len() > 32768 {
                return Err("IPTV 播放会话资源过多，请重新播放".into());
            }
            session.allowed.extend(children);
            session.allowed.insert(resource.url.to_string());
        }
        if streamed {
            if let Some(channel) = &on_chunk {
                channel
                    .send(MediaChunk {
                        data: String::new(),
                        loaded: resource.bytes.len(),
                        total: Some(resource.bytes.len() as u64),
                        done: true,
                    })
                    .map_err(|_| "IPTV 播放已取消".to_string())?;
            }
        }
        Ok(MediaResponse {
            url: resource.url.to_string(),
            data: if streamed {
                String::new()
            } else {
                STANDARD.encode(resource.bytes)
            },
            streamed,
        })
    }
}

#[derive(Debug, Serialize)]
pub struct MediaResponse {
    url: String,
    data: String,
    streamed: bool,
}

#[derive(Clone, Serialize)]
pub struct MediaChunk {
    data: String,
    loaded: usize,
    total: Option<u64>,
    done: bool,
}

async fn download_catalog() -> Result<Vec<Channel>, String> {
    let jobs: Vec<_> = ["channels", "streams", "feeds", "logos"]
        .into_iter()
        .map(|name| {
            tauri::async_runtime::spawn(async move {
                let data = transport::fetch(
                    &format!("https://iptv-org.github.io/api/{name}.json"),
                    None,
                    None,
                    None,
                )
                .await?;
                serde_json::from_slice::<Value>(&data.bytes)
                    .map_err(|_| format!("IPTV {name} 数据格式无效"))
            })
        })
        .collect();
    let mut values = Vec::new();
    for job in jobs {
        values.push(job.await.map_err(|_| "IPTV 目录请求中断")??);
    }
    let mut values = values.into_iter();
    build_catalog(
        values.next().unwrap(),
        values.next().unwrap(),
        values.next().unwrap(),
        values.next().unwrap(),
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn iptv_catalog_joins_metadata_and_deduplicates_supported_lines() {
        let channels = json!([
            {"id":"News.jp","name":"News","alt_names":["ニュース"],"country":"JP","categories":["news"]},
            {"id":"NoStreams.jp","name":"No streams"},
            {"id":"Closed.jp","name":"Closed","closed":"2020-01-01"}
        ]);
        let streams = json!([
            {"channel":"News.jp","url":"https://example.com/live.m3u8","quality":"720p","labels":["Geo-blocked"]},
            {"channel":"News.jp","url":"https://example.com/live.m3u8"},
            {"channel":"News.jp","url":"http://example.net:8080/live.m3u8","quality":"1080p"},
            {"channel":"News.jp","url":"rtsp://example.com/live"},
            {"channel":"News.jp","url":"http://127.0.0.1/live.m3u8"},
            {"channel":null,"url":"https://example.com/unknown.m3u8"},
            {"channel":"Closed.jp","url":"https://example.com/closed.m3u8"}
        ]);
        let feeds = json!([{"channel":"News.jp","languages":["jpn"]}]);
        let logos = json!([
            {"channel":"News.jp","feed":"Affiliate","in_use":true,"url":"https://example.com/affiliate.png"},
            {"channel":"News.jp","feed":null,"in_use":true,"url":"https://example.com/logo.png"}
        ]);
        let catalog = build_catalog(channels, streams, feeds, logos).unwrap();
        assert_eq!(catalog.len(), 1);
        assert_eq!(catalog[0].lines.len(), 2);
        assert_eq!(catalog[0].languages, vec!["jpn"]);
        assert_eq!(catalog[0].logo, "https://example.com/logo.png");
        assert_eq!(catalog[0].aliases, vec!["ニュース"]);
    }

    #[test]
    fn iptv_source_identity_is_strict_and_stable() {
        assert_eq!(
            channel_id("iptv://channel/NHKWorld.jp").unwrap(),
            "NHKWorld.jp"
        );
        for invalid in [
            "iptv://channel/../secret",
            "iptv://user@channel/Test.jp",
            "iptv://channel/Test.jp?url=x",
            "iptv://channel/Test.jp/extra",
            "iptv://channel/Test.jp#x",
            "https://example.com",
        ] {
            assert!(channel_id(invalid).is_err(), "{invalid}");
        }
    }

    #[test]
    fn iptv_catalog_rejects_malformed_or_empty_updates() {
        assert!(build_catalog(json!({}), json!([]), json!([]), json!([])).is_err());
        assert!(build_catalog(json!([]), json!([]), json!([]), json!([])).is_err());
    }
    #[tokio::test]
    async fn iptv_cache_restores_channel_favorites_without_network() {
        let directory =
            std::env::temp_dir().join(format!("qiliu-iptv-test-{}", std::process::id()));
        std::fs::create_dir_all(&directory).unwrap();
        let channels = build_catalog(
            json!([{"id":"News.jp","name":"News","country":"JP"}]),
            json!([{"channel":"News.jp","url":"https://example.com/live.m3u8"}]),
            json!([]),
            json!([]),
        )
        .unwrap();
        let cache = CachedCatalog {
            version: CACHE_VERSION,
            fetched_at: now(),
            channels,
        };
        let mut broken = cache.clone();
        broken.channels[0].lines.clear();
        assert!(!valid_cache(&broken));
        std::fs::write(
            directory.join("iptv-catalog-v1.json"),
            serde_json::to_vec(&cache).unwrap(),
        )
        .unwrap();
        let client = IptvClient::new();
        let view = client.catalog(&directory, false).await.unwrap();
        assert_eq!(view.channels[0].line_count, 1);
        let stream = client
            .resolve(&directory, "iptv://channel/News.jp", 9)
            .await
            .unwrap();
        assert_eq!(stream.line_index, 0);
        assert_eq!(stream.title, "News");
        assert_eq!(stream.quality_options[0].label, "自动画质");
        assert!(client
            .read(
                stream.iptv_session_id.unwrap(),
                "https://example.com/unrelated.m3u8",
                None,
                None,
                true
            )
            .await
            .unwrap_err()
            .contains("不属于"));
        std::fs::remove_dir_all(directory).unwrap();
    }

    #[tokio::test]
    #[ignore = "Opt-in live upstream check; requires public internet"]
    async fn iptv_official_network_smoke() {
        let directory = std::env::temp_dir().join("qiliu-iptv-network-smoke");
        let client = IptvClient::new();
        let catalog = client.catalog(&directory, true).await.unwrap();
        println!("Official HLS channels: {}", catalog.channels.len());
        let index = {
            let cache = client.catalog.lock().await;
            cache
                .as_ref()
                .unwrap()
                .channels
                .iter()
                .find(|c| c.id == "NHKWorldJapan.jp")
                .unwrap()
                .lines
                .iter()
                .position(|l| l.url.contains("media-tyo.hls.nhkworld.jp/hls/w/"))
                .unwrap()
        };
        let stream = client
            .resolve(&directory, "iptv://channel/NHKWorldJapan.jp", index)
            .await
            .unwrap();
        let session = stream.iptv_session_id.unwrap();
        let master = client
            .read(session, stream.url.as_ref().unwrap(), None, None, true)
            .await
            .unwrap();
        let master_text = String::from_utf8(STANDARD.decode(master.data).unwrap()).unwrap();
        let variant =
            transport::playlist_children(&master_text, &url::Url::parse(&master.url).unwrap())
                .unwrap()[0]
                .clone();
        let media = client
            .read(session, &variant, None, None, true)
            .await
            .unwrap();
        let media_text = String::from_utf8(STANDARD.decode(media.data).unwrap()).unwrap();
        let segment = media_text
            .lines()
            .find(|l| !l.is_empty() && !l.starts_with('#'))
            .unwrap();
        let segment = url::Url::parse(&media.url).unwrap().join(segment).unwrap();
        let bytes = client
            .read(session, segment.as_str(), None, None, false)
            .await
            .unwrap();
        let size = STANDARD.decode(bytes.data).unwrap().len();
        assert!(size > 1024);
        println!("NHK World-Japan master, variant and binary segment OK ({size} bytes)");
    }
    #[tokio::test]
    #[ignore = "Batch IPTV transport diagnosis; opt-in public network traffic"]
    async fn iptv_diagnose_channel_matrix() {
        use std::sync::Arc;
        let directory = std::env::temp_dir().join("qiliu-iptv-network-smoke");
        let client = Arc::new(IptvClient::new());
        client.catalog(&directory, false).await.unwrap();
        let mut ids = {
            let cache = client.catalog.lock().await;
            let channels = &cache.as_ref().unwrap().channels;
            let mut ids = channels
                .iter()
                .take(12)
                .map(|c| c.id.clone())
                .collect::<Vec<_>>();
            ids.extend(
                channels
                    .iter()
                    .filter(|c| {
                        [
                            "30AGeorgiaHollywoodReview.us",
                            "France24English.fr",
                            "DWEnglish.de",
                            "AlJazeeraEnglish.qa",
                            "CGTN.cn",
                            "CCTV1.cn",
                            "NHKWorldJapan.jp",
                            "NHKGeneralTV.jp",
                            "NHKWorldPremium.jp",
                        ]
                        .contains(&c.id.as_str())
                    })
                    .map(|c| c.id.clone()),
            );
            ids
        };
        if let Ok(count) = std::env::var("QILIU_IPTV_MATRIX_SAMPLE") {
            let count = count.parse::<usize>().expect("sample must be an integer").clamp(1, 1000);
            let cache = client.catalog.lock().await;
            let channels = &cache.as_ref().unwrap().channels;
            let count = count.min(channels.len());
            let front = count.min(40);
            ids = channels.iter().take(front).map(|c| c.id.clone()).collect();
            let rest = count - front;
            for index in 0..rest {
                ids.push(channels[front + index * (channels.len() - front) / rest].id.clone());
            }
        }
        ids.sort();
        ids.dedup();
        let mut results = Vec::new();
        for batch in ids.chunks(4) {
            let jobs: Vec<_> = batch.iter().map(|id| {
                let id = id.clone(); let client = client.clone(); let directory = directory.clone();
                tauri::async_runtime::spawn(async move {
                    let started = std::time::Instant::now();
                    let result = async {
                        let stream = client.resolve(&directory, &format!("iptv://channel/{id}"), 0).await?;
                        let session = stream.iptv_session_id.unwrap();
                        let mut url = stream.url.unwrap();
                        let mut manifests = 0;
                        for _ in 0..4 {
                            let response = client.read(session, &url, None, None, true).await?;
                            let text = String::from_utf8(STANDARD.decode(response.data).unwrap()).unwrap();
                            manifests += 1;
                            let resource = text.lines().map(str::trim).find(|line| !line.is_empty() && !line.starts_with('#'))
                                .ok_or("清单中没有媒体或子清单")?;
                            url = url::Url::parse(&response.url).unwrap().join(resource).unwrap().to_string();
                            if text.contains("#EXTINF:") {
                                let response = client.read(session, &url, None, None, false).await?;
                                let bytes = STANDARD.decode(response.data).unwrap();
                                return Ok::<_,String>(json!({"segmentBytes":bytes.len(), "manifestCount":manifests}));
                            }
                        }
                        Err("播放清单嵌套过深".into())
                    }.await;
                    let row = match result {
                        Ok(details) => json!({"id":id,"ok":true,"details":details,"elapsedMs":started.elapsed().as_millis()}),
                        Err(error) => json!({"id":id,"ok":false,"error":error,"elapsedMs":started.elapsed().as_millis()})
                    };
                    println!("{}", serde_json::to_string(&row).unwrap());
                    row
                })
            }).collect();
            for job in jobs {
                results.push(job.await.unwrap());
            }
        }
        let report = std::env::temp_dir().join("qiliu-iptv-matrix.json");
        std::fs::write(&report, serde_json::to_vec_pretty(&results).unwrap()).unwrap();
        println!("Matrix report: {}", report.display());
    }
    #[tokio::test]
    #[ignore = "Live streaming probe; requires public internet"]
    async fn iptv_streamed_network_probe() {
        use std::sync::Arc;
        let directory = std::env::temp_dir().join("qiliu-iptv-network-smoke");
        let client = IptvClient::new();
        let id = std::env::var("QILIU_IPTV_PROBE_CHANNEL")
            .unwrap_or("30AGeorgiaHollywoodReview.us".into());
        let stream = client
            .resolve(&directory, &format!("iptv://channel/{id}"), 0)
            .await
            .unwrap();
        let session = stream.iptv_session_id.unwrap();
        let mut url = stream.url.unwrap();
        let mut segment = None;
        for _ in 0..4 {
            let response = client.read(session, &url, None, None, true).await.unwrap();
            let text = String::from_utf8(STANDARD.decode(response.data).unwrap()).unwrap();
            let resources: Vec<_> = text
                .lines()
                .map(str::trim)
                .filter(|l| !l.is_empty() && !l.starts_with('#'))
                .collect();
            let index = if text.contains("#EXTINF:") {
                resources.len().saturating_sub(3)
            } else {
                0
            };
            url = url::Url::parse(&response.url)
                .unwrap()
                .join(resources[index])
                .unwrap()
                .to_string();
            if text.contains("#EXTINF:") {
                segment = Some(url);
                break;
            }
        }
        let started = std::time::Instant::now();
        let events = Arc::new(Mutex::new(Vec::new()));
        let received = events.clone();
        let channel = tauri::ipc::Channel::<MediaChunk>::new(move |body| {
            if let tauri::ipc::InvokeResponseBody::Json(body) = body {
                let value: Value = serde_json::from_str(&body).unwrap();
                received.lock().unwrap().push((started.elapsed(), value));
            }
            Ok(())
        });
        let response = client
            .read_progress(session, &segment.unwrap(), None, None, false, Some(channel))
            .await
            .unwrap();
        let events = events.lock().unwrap();
        assert!(response.streamed);
        assert!(response.data.is_empty());
        assert!(events.len() > 1);
        let total: usize = events
            .iter()
            .filter(|(_, v)| v["done"] == false)
            .map(|(_, v)| STANDARD.decode(v["data"].as_str().unwrap()).unwrap().len())
            .sum();
        assert_eq!(
            events.last().unwrap().1["loaded"].as_u64().unwrap() as usize,
            total
        );
        assert_eq!(events.last().unwrap().1["done"], true);
        println!(
            "{id}: {} chunks, {total} bytes, first chunk {:.2}s, complete {:.2}s",
            events.len() - 1,
            events[0].0.as_secs_f64(),
            started.elapsed().as_secs_f64()
        );
    }
}
