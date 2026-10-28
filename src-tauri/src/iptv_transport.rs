//! Public-network-only transport for untrusted IPTV playlists and media.
use reqwest::{header, Client};
use std::{
    collections::HashMap,
    net::{IpAddr, SocketAddr, ToSocketAddrs},
    sync::{Mutex, OnceLock},
    time::{Duration, Instant},
};
use url::Url;

pub const MAX_RESOURCE: usize = 32 * 1024 * 1024;

pub fn public_ip(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(ip) => {
            let [a, b, c, _] = ip.octets();
            !(a == 0
                || a == 10
                || a == 127
                || a >= 224
                || (a == 100 && (64..=127).contains(&b))
                || (a == 169 && b == 254)
                || (a == 172 && (16..=31).contains(&b))
                || (a == 192 && (b == 168 || b == 0 || (b == 88 && c == 99)))
                || (a == 198 && (b == 18 || b == 19 || (b == 51 && c == 100)))
                || (a == 203 && b == 0 && c == 113))
        }
        IpAddr::V6(ip) => {
            let s = ip.segments();
            (s[0] & 0xe000) == 0x2000
                && s[0] != 0x2002
                && !(s[0] == 0x2001 && (s[1] < 0x200 || s[1] == 0xdb8))
                && !(s[0] == 0x3fff && s[1] < 0x1000)
        }
    }
}

pub fn public_url(raw: &str) -> Result<Url, String> {
    let mut url = Url::parse(raw).map_err(|_| "IPTV 地址无效")?;
    if !matches!(url.scheme(), "http" | "https")
        || !url.username().is_empty()
        || url.password().is_some()
        || raw.len() > 8192
    {
        return Err("IPTV 仅支持无账号信息的 HTTP(S) 公网地址".into());
    }
    let host = url
        .host_str()
        .ok_or("IPTV 地址缺少域名")?
        .trim_matches(['[', ']']);
    if host.eq_ignore_ascii_case("localhost")
        || host.ends_with(".localhost")
        || host.ends_with(".local")
        || !host.contains('.') && !host.contains(':')
        || host.parse::<IpAddr>().is_ok_and(|ip| !public_ip(ip))
    {
        return Err("IPTV 不允许访问本机、内网或保留地址".into());
    }
    url.set_fragment(None);
    Ok(url)
}

pub fn range_header(start: Option<u64>, end: Option<u64>) -> Result<Option<String>, String> {
    match (start, end) {
        (None, None) => Ok(None),
        (Some(start), Some(end)) if end > start && end - start <= MAX_RESOURCE as u64 => {
            Ok(Some(format!("bytes={start}-{}", end - 1)))
        }
        _ => Err("IPTV 分片字节范围无效".into()),
    }
}

pub struct Resource {
    pub url: Url,
    pub bytes: Vec<u8>,
}

type ClientPool = HashMap<String, (Instant, Client)>;
static CLIENT_POOL: OnceLock<Mutex<ClientPool>> = OnceLock::new();

async fn pinned_client(url: &Url) -> Result<Client, String> {
    let key = url.origin().ascii_serialization();
    let pool = CLIENT_POOL.get_or_init(|| Mutex::new(HashMap::new()));
    if let Some((_, client)) = pool
        .lock()
        .map_err(|_| "IPTV 连接池不可用")?
        .get(&key)
        .filter(|(created, _)| created.elapsed() < Duration::from_secs(60))
    {
        return Ok(client.clone());
    }
    let host = url
        .host_str()
        .ok_or("IPTV 地址缺少域名")?
        .trim_matches(['[', ']'])
        .to_owned();
    let port = url.port_or_known_default().ok_or("IPTV 端口无效")?;
    let lookup_host = host.clone();
    let addresses: Vec<SocketAddr> = tauri::async_runtime::spawn_blocking(move || {
        (lookup_host.as_str(), port)
            .to_socket_addrs()
            .map(|ips| ips.collect::<Vec<_>>())
    })
    .await
    .map_err(|_| "IPTV 域名查询失败")?
    .map_err(|_| "IPTV 域名无法解析")?;
    if addresses.is_empty() || addresses.iter().any(|addr| !public_ip(addr.ip())) {
        return Err("IPTV 域名指向内网或保留地址，已拒绝连接".into());
    }
    let http = Client::builder()
        .no_proxy()
        .redirect(reqwest::redirect::Policy::none())
        .resolve_to_addrs(&host, &addresses)
        .connect_timeout(Duration::from_secs(8))
        .timeout(Duration::from_secs(60))
        .build()
        .map_err(|_| "无法初始化 IPTV 连接")?;

    let mut clients = pool.lock().map_err(|_| "IPTV 连接池不可用")?;
    clients.retain(|_, (created, _)| created.elapsed() < Duration::from_secs(60));
    if clients.len() >= 64 {
        clients.clear();
    }
    clients.insert(key, (Instant::now(), http.clone()));
    Ok(http)
}

pub type ChunkSink<'a> = dyn Fn(&[u8], usize, Option<u64>) -> Result<(), String> + Send + Sync + 'a;

/// Every redirect uses a public-DNS-validated client whose connections are pinned.
/// Reusing that client avoids a new DNS/TLS handshake for every media fragment.
pub async fn fetch(
    raw: &str,
    referer: Option<&str>,
    agent: Option<&str>,
    range: Option<&str>,
) -> Result<Resource, String> {
    fetch_with_progress(raw, referer, agent, range, None).await
}

pub async fn fetch_with_progress(
    raw: &str,
    referer: Option<&str>,
    agent: Option<&str>,
    range: Option<&str>,
    on_chunk: Option<&ChunkSink<'_>>,
) -> Result<Resource, String> {
    let mut url = public_url(raw)?;
    for _ in 0..6 {
        let http = pinned_client(&url).await?;
        let mut request = http.get(url.clone()).header(
            header::USER_AGENT,
            agent.unwrap_or(crate::live_source::USER_AGENT),
        );
        if let Some(referer) = referer {
            request = request.header(header::REFERER, referer);
        }
        if let Some(range) = range {
            request = request.header(header::RANGE, range);
        }
        let timeout = if on_chunk.is_some() { 60 } else { 20 };
        let mut response = request
            .timeout(Duration::from_secs(timeout))
            .send()
            .await
            .map_err(|_| "IPTV 连接失败或超时")?;
        if response.status().is_redirection() {
            let next = response
                .headers()
                .get(header::LOCATION)
                .and_then(|v| v.to_str().ok())
                .ok_or("IPTV 重定向缺少有效地址")?;
            url = public_url(url.join(next).map_err(|_| "IPTV 重定向地址无效")?.as_str())?;
            continue;
        }
        if !response.status().is_success() {
            return Err(format!(
                "IPTV HTTP {}：源可能失效或受地区限制",
                response.status().as_u16()
            ));
        }
        if range.is_some() && response.status() != reqwest::StatusCode::PARTIAL_CONTENT {
            return Err("IPTV 源未正确响应分片字节范围".into());
        }
        if response
            .content_length()
            .is_some_and(|n| n > MAX_RESOURCE as u64)
        {
            return Err("IPTV 响应超过大小限制".into());
        }
        let total = response.content_length();
        let mut bytes = Vec::new();
        let mut emitted = 0;
        while let Some(chunk) = response.chunk().await.map_err(|_| "IPTV 数据读取失败")? {
            if bytes.len() + chunk.len() > MAX_RESOURCE {
                return Err("IPTV 响应超过大小限制".into());
            }
            bytes.extend_from_slice(&chunk);
            if let Some(send) = on_chunk {
                while bytes.len() - emitted >= 128 * 1024 {
                    let next = emitted + 128 * 1024;
                    send(&bytes[emitted..next], next, total)?;
                    emitted = next;
                }
            }
        }
        if let Some(send) = on_chunk {
            if emitted < bytes.len() {
                send(&bytes[emitted..], bytes.len(), total)?;
            }
        }
        return Ok(Resource { url, bytes });
    }
    Err("IPTV 重定向次数过多".into())
}

pub fn playlist_children(text: &str, base: &Url) -> Result<Vec<String>, String> {
    if !text
        .trim_start_matches('\u{feff}')
        .trim_start()
        .starts_with("#EXTM3U")
    {
        return Err("IPTV 源未返回有效的 HLS 清单".into());
    }
    let uri = regex::Regex::new(r#"URI="([^"]+)""#).expect("static URI regex");
    let mut urls = Vec::new();
    for line in text.lines().map(str::trim).filter(|line| !line.is_empty()) {
        if line.starts_with("#EXT-X-KEY:") || line.starts_with("#EXT-X-SESSION-KEY:") {
            if line.contains("METHOD=")
                && !line.contains("METHOD=AES-128")
                && !line.contains("METHOD=NONE")
                || line.contains("KEYFORMAT=") && !line.contains("KEYFORMAT=\"identity\"")
            {
                return Err("IPTV 暂不支持此频道的 DRM 或加密格式".into());
            }
        }
        let references: Vec<&str> = if line.starts_with('#') {
            uri.captures_iter(line)
                .filter_map(|c| c.get(1).map(|m| m.as_str()))
                .collect()
        } else {
            vec![line]
        };
        for raw in references {
            let child = base.join(raw).map_err(|_| "IPTV 清单中的资源地址无效")?;
            urls.push(public_url(child.as_str())?.to_string());
        }
    }
    Ok(urls)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn iptv_rejects_private_reserved_and_credential_urls() {
        for value in [
            "http://localhost/a",
            "http://127.0.0.1/a",
            "http://10.0.0.1/a",
            "http://[::1]/a",
            "http://[::ffff:127.0.0.1]/a",
            "http://100.64.0.1/a",
            "file:///etc/passwd",
            "https://u:p@example.com/a",
        ] {
            assert!(public_url(value).is_err(), "{value}");
        }
        assert!(public_url("http://example.com:8080/a").is_ok());
        assert!(public_ip("8.8.8.8".parse().unwrap()));
        assert!(!public_ip("169.254.169.254".parse().unwrap()));
        assert!(!public_ip("192.0.2.1".parse().unwrap()));
        assert!(public_ip("2606:4700:4700::1111".parse().unwrap()));
    }

    #[test]
    fn iptv_hls_discovers_children_keys_and_maps_from_final_url() {
        let base = public_url("https://cdn.example.com/redirected/live/index.m3u8").unwrap();
        let urls = playlist_children("#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"../key\"\n#EXT-X-MAP:URI=\"init.mp4\"\n#EXTINF:4,\nseg.ts\n", &base).unwrap();
        assert!(urls.contains(&"https://cdn.example.com/redirected/key".to_string()));
        assert!(urls.contains(&"https://cdn.example.com/redirected/live/init.mp4".to_string()));
        assert!(urls.contains(&"https://cdn.example.com/redirected/live/seg.ts".to_string()));
        assert!(playlist_children("#EXTM3U\nhttp://127.0.0.1/private.ts", &base).is_err());
        assert!(
            playlist_children("#EXTM3U\n#EXT-X-KEY:METHOD=SAMPLE-AES,URI=\"key\"", &base).is_err()
        );
        assert!(playlist_children("<html>error</html>", &base).is_err());
    }

    #[test]
    fn iptv_byte_ranges_are_bounded_and_use_exclusive_end() {
        assert_eq!(
            range_header(Some(4), Some(8)).unwrap(),
            Some("bytes=4-7".into())
        );
        assert_eq!(range_header(None, None).unwrap(), None);
        assert!(range_header(Some(8), Some(4)).is_err());
        assert!(range_header(Some(0), Some(100_000_000)).is_err());
    }
}
