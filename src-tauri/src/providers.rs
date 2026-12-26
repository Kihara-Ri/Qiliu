//! Shared routing for stream resolution and lightweight favorite status probes.
use crate::{
    bilibili::BilibiliClient,
    cctv::CctvClient,
    douyin::DouyinClient,
    douyu::DouyuClient,
    huya::HuyaClient,
    iptv::{self, IptvClient},
    stream::LiveStream,
    twitch::TwitchClient,
};
use std::{
    future::Future,
    path::{Path, PathBuf},
    pin::Pin,
};
use url::Url;

type Reply<'a, T> = Pin<Box<dyn Future<Output = Result<T, String>> + Send + 'a>>;

#[derive(Clone, Copy)]
pub(crate) struct ResolveRequest<'a> {
    pub source: &'a str,
    pub line_index: usize,
    /// Platform quality code (e.g. Bilibili QN), or bitrate for Huya. Zero means automatic.
    pub quality: u32,
}

trait LiveProvider: Sync {
    fn resolve_stream<'a>(&'a self, request: ResolveRequest<'a>) -> Reply<'a, LiveStream>;
    fn live_status<'a>(&'a self, source: &'a str) -> Reply<'a, bool>;
}

// Each adapter uses the same long-lived client for both operations, including
// the authenticated Bilibili session. Status checks never start a media session.
macro_rules! room_provider {
    ($client:ty) => {
        impl LiveProvider for $client {
            fn resolve_stream<'a>(&'a self, request: ResolveRequest<'a>) -> Reply<'a, LiveStream> {
                Box::pin(self.resolve(request.source, request.line_index, request.quality))
            }
            fn live_status<'a>(&'a self, source: &'a str) -> Reply<'a, bool> {
                Box::pin(self.is_live(source))
            }
        }
    };
}

room_provider!(HuyaClient);
room_provider!(BilibiliClient);
room_provider!(DouyuClient);
room_provider!(DouyinClient);
room_provider!(CctvClient);
room_provider!(TwitchClient);

pub(crate) struct IptvProvider {
    pub client: IptvClient,
    cache: Result<PathBuf, String>,
}

impl IptvProvider {
    pub fn cache_dir(&self) -> Result<&Path, String> {
        self.cache.as_deref().map_err(Clone::clone)
    }
}

impl LiveProvider for IptvProvider {
    fn resolve_stream<'a>(&'a self, request: ResolveRequest<'a>) -> Reply<'a, LiveStream> {
        Box::pin(async move {
            self.client
                .resolve(self.cache_dir()?, request.source, request.line_index)
                .await
        })
    }

    fn live_status<'a>(&'a self, _: &'a str) -> Reply<'a, bool> {
        Box::pin(async { Err("IPTV 频道的直播状态以实际播放为准".into()) })
    }
}

pub(crate) struct LiveClients {
    pub iptv: IptvProvider,
    pub huya: HuyaClient,
    pub bilibili: BilibiliClient,
    douyu: DouyuClient,
    douyin: DouyinClient,
    cctv: CctvClient,
    twitch: TwitchClient,
}

impl LiveClients {
    pub fn new(cache: Result<PathBuf, String>) -> Result<Self, String> {
        Ok(Self {
            iptv: IptvProvider {
                client: IptvClient::new(),
                cache,
            },
            huya: HuyaClient::new()?,
            bilibili: BilibiliClient::new()?,
            douyu: DouyuClient::new()?,
            douyin: DouyinClient::new()?,
            cctv: CctvClient::new()?,
            twitch: TwitchClient::new()?,
        })
    }

    fn provider(&self, source: &str) -> Result<&dyn LiveProvider, String> {
        Ok(match source_platform(source)? {
            SourcePlatform::Huya => &self.huya,
            SourcePlatform::Bilibili => &self.bilibili,
            SourcePlatform::Douyu => &self.douyu,
            SourcePlatform::Douyin => &self.douyin,
            SourcePlatform::Cctv => &self.cctv,
            SourcePlatform::Twitch => &self.twitch,
            SourcePlatform::Iptv => &self.iptv,
        })
    }

    pub async fn resolve(&self, request: ResolveRequest<'_>) -> Result<LiveStream, String> {
        self.provider(request.source)?.resolve_stream(request).await
    }

    pub async fn is_live(&self, source: &str) -> Result<bool, String> {
        self.provider(source)?.live_status(source).await
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum SourcePlatform {
    Huya,
    Bilibili,
    Douyu,
    Douyin,
    Cctv,
    Twitch,
    Iptv,
}

pub(crate) fn source_platform(source: &str) -> Result<SourcePlatform, String> {
    let source = source.trim();
    if source.starts_with("iptv:") {
        iptv::channel_id(source)?;
        return Ok(SourcePlatform::Iptv);
    }
    let normalized = if source.contains("://") {
        source.to_string()
    } else {
        format!("https://{source}")
    };
    let url = Url::parse(&normalized).map_err(|_| "直播间链接格式不正确".to_string())?;
    let host = url.host_str().unwrap_or_default().to_ascii_lowercase();
    if host == "huya.com" || host.ends_with(".huya.com") {
        return Ok(SourcePlatform::Huya);
    }
    if host == "bilibili.com" || host.ends_with(".bilibili.com") {
        return Ok(SourcePlatform::Bilibili);
    }
    if ["douyu.com", "www.douyu.com", "m.douyu.com"].contains(&host.as_str()) {
        return Ok(SourcePlatform::Douyu);
    }
    if ["live.douyin.com", "v.douyin.com"].contains(&host.as_str()) {
        return Ok(SourcePlatform::Douyin);
    }
    if ["tv.cctv.com", "www.cctv.com", "live.cctv.com", "cctv.com"].contains(&host.as_str()) {
        return Ok(SourcePlatform::Cctv);
    }
    if ["twitch.tv", "www.twitch.tv", "m.twitch.tv"].contains(&host.as_str()) {
        return Ok(SourcePlatform::Twitch);
    }
    Err("目前支持虎牙、Bilibili、斗鱼、抖音、央视和 Twitch 直播间链接".to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn routes_supported_live_sources() {
        assert_eq!(
            source_platform("https://www.huya.com/196645").unwrap(),
            SourcePlatform::Huya
        );
        assert_eq!(
            source_platform("https://live.bilibili.com/5050").unwrap(),
            SourcePlatform::Bilibili
        );
        assert_eq!(
            source_platform("https://www.douyu.com/9999").unwrap(),
            SourcePlatform::Douyu
        );
        assert_eq!(
            source_platform("https://live.douyin.com/123456").unwrap(),
            SourcePlatform::Douyin
        );
        assert_eq!(
            source_platform("https://v.douyin.com/AbCd/").unwrap(),
            SourcePlatform::Douyin
        );
        assert_eq!(
            source_platform("https://tv.cctv.com/live/cctv1/").unwrap(),
            SourcePlatform::Cctv
        );
        assert!(source_platform("https://example.com/5050").is_err());
    }

    #[tokio::test]
    async fn routes_iptv_without_probing_or_opening_a_session_for_status() {
        let clients = LiveClients::new(Err("no cache".into())).unwrap();
        let source = "iptv://channel/News.jp";
        assert_eq!(source_platform(source), Ok(SourcePlatform::Iptv));
        assert_eq!(
            clients.is_live(source).await.unwrap_err(),
            "IPTV 频道的直播状态以实际播放为准"
        );
        let request = ResolveRequest {
            source,
            line_index: 2,
            quality: 400,
        };
        assert_eq!(clients.resolve(request).await.unwrap_err(), "no cache");
        for invalid in [
            "iptv://channel/../News",
            "https://huya.com.example.org/1",
            "https://example.org",
        ] {
            let error = clients.is_live(invalid).await.unwrap_err();
            assert_eq!(
                clients
                    .resolve(ResolveRequest {
                        source: invalid,
                        ..request
                    })
                    .await
                    .unwrap_err(),
                error
            );
        }
    }

    #[test]
    fn includes_twitch_mobile_and_bare_hosts() {
        for source in [
            "m.twitch.tv/abc",
            "https://www.twitch.tv/abc",
            "twitch.tv/abc",
        ] {
            assert_eq!(source_platform(source), Ok(SourcePlatform::Twitch));
        }
    }
}
