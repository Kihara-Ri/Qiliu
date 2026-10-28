#[cfg(target_os = "android")]
mod android_context;
mod app_update;
mod bilibili;
mod bilibili_auth;
mod cctv;
mod huya;
mod douyu;
mod douyin;
mod douyin_sign;
mod live_source;
mod iptv;
mod iptv_transport;
mod huya_wup;
mod patch_hub;
mod stream;
mod twitch;

use bilibili::BilibiliClient;
use bilibili_auth::{BilibiliAuthStatus, BilibiliQrLogin, BilibiliQrPoll};
use cctv::CctvClient;
use huya::HuyaClient;
use douyu::DouyuClient;
use douyin::DouyinClient;
use stream::LiveStream;
use twitch::TwitchClient;
use tauri::{Manager, State};
use url::Url;

fn initialize_secure_store() -> Result<(), String> {
    #[cfg(any(target_os = "macos", target_os = "ios"))]
    let store = apple_native_keyring_store::keychain::Store::new()
        .map_err(|error| format!("无法初始化 Apple 钥匙串：{error}"))?;

    #[cfg(target_os = "windows")]
    let store = windows_native_keyring_store::Store::new()
        .map_err(|error| format!("无法初始化 Windows 凭据管理器：{error}"))?;

    #[cfg(target_os = "android")]
    let store = {
        android_context::initialize()?;
        android_native_keyring_store::Store::new()
            .map_err(|error| format!("无法初始化 Android 安全存储：{error}"))?
    };

    #[cfg(any(
        target_os = "macos",
        target_os = "ios",
        target_os = "windows",
        target_os = "android"
    ))]
    keyring_core::set_default_store(store);

    Ok(())
}

struct LiveClients {
    huya: HuyaClient,
    bilibili: BilibiliClient,
    douyu: DouyuClient,
    douyin: DouyinClient,
    cctv: CctvClient,
    twitch: TwitchClient,
}

impl LiveClients {
    fn new() -> Result<Self, String> {
        Ok(Self {
            huya: HuyaClient::new()?,
            bilibili: BilibiliClient::new()?,
            douyu: DouyuClient::new()?,
            douyin: DouyinClient::new()?,
            cctv: CctvClient::new()?,
            twitch: TwitchClient::new()?,
        })
    }

    async fn resolve(
        &self,
        source: &str,
        line_index: usize,
        bitrate: u32,
    ) -> Result<LiveStream, String> {
        match source_platform(source)? {
            SourcePlatform::Huya => self.huya.resolve(source, line_index, bitrate).await,
            SourcePlatform::Bilibili => self.bilibili.resolve(source, line_index, bitrate).await,
            SourcePlatform::Douyu => self.douyu.resolve(source, line_index, bitrate).await,
            SourcePlatform::Douyin => self.douyin.resolve(source, line_index, bitrate).await,
            SourcePlatform::Cctv => self.cctv.resolve(source, line_index, bitrate).await,
            SourcePlatform::Twitch => self.twitch.resolve(source, line_index, bitrate).await,
            SourcePlatform::Iptv => Err("IPTV 需要使用频道解析入口".into()),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum SourcePlatform {
    Huya,
    Bilibili,
    Douyu,
    Douyin,
    Cctv,
    Twitch,
    Iptv,
}

fn source_platform(source: &str) -> Result<SourcePlatform, String> {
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
    if ["douyu.com", "www.douyu.com", "m.douyu.com"].contains(&host.as_str()) { return Ok(SourcePlatform::Douyu); }
    if ["live.douyin.com", "v.douyin.com"].contains(&host.as_str()) { return Ok(SourcePlatform::Douyin); }
    if ["tv.cctv.com", "www.cctv.com", "live.cctv.com", "cctv.com"].contains(&host.as_str()) { return Ok(SourcePlatform::Cctv); }
    if ["twitch.tv", "www.twitch.tv", "m.twitch.tv"].contains(&host.as_str()) { return Ok(SourcePlatform::Twitch); }
    Err("目前支持虎牙、Bilibili、斗鱼、抖音、央视和 Twitch 直播间链接".to_string())
}

/// Appends one playback diagnostic line to `playback.log` (trimmed at 512 KiB).
#[tauri::command]
fn playback_log(app: tauri::AppHandle, line: String) -> Result<(), String> {
    use std::io::Write;
    let dir = app.path().app_data_dir().map_err(|e| e.to_string())?;
    std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let path = dir.join("playback.log");
    if std::fs::metadata(&path).map(|m| m.len() > 512 * 1024).unwrap_or(false) {
        let _ = std::fs::rename(&path, dir.join("playback.log.old"));
    }
    let mut file = std::fs::OpenOptions::new()
        .create(true)
        .append(true)
        .open(path)
        .map_err(|e| e.to_string())?;
    writeln!(file, "{}", line.chars().take(600).collect::<String>()).map_err(|e| e.to_string())
}

/// Text-only HLS playlist fetch for Twitch (see `twitch::fetch_playlist`).
#[tauri::command]
async fn fetch_twitch_playlist(url: String) -> Result<String, String> {
    twitch::fetch_playlist(&url).await
}

#[tauri::command]
async fn get_live_status(clients: State<'_, LiveClients>, source: String) -> Result<bool, String> {
    match source_platform(&source)? {
        SourcePlatform::Huya => clients.huya.is_live(&source).await,
        SourcePlatform::Bilibili => clients.bilibili.is_live(&source).await,
        SourcePlatform::Douyu => clients.douyu.is_live(&source).await,
        SourcePlatform::Douyin => clients.douyin.is_live(&source).await,
        SourcePlatform::Cctv => clients.cctv.is_live(&source).await,
        SourcePlatform::Twitch => clients.twitch.is_live(&source).await,
        SourcePlatform::Iptv => Err("IPTV 频道的直播状态以实际播放为准".into()),
    }
}

#[tauri::command]
async fn resolve_live_stream(
    app: tauri::AppHandle,
    iptv: State<'_, iptv::IptvClient>,
    clients: State<'_, LiveClients>,
    source: String,
    line_index: usize,
    bitrate: u32,
) -> Result<LiveStream, String> {
    if source_platform(&source)? == SourcePlatform::Iptv {
        let cache = app.path().app_cache_dir().map_err(|_| "无法取得应用缓存目录")?;
        return iptv.resolve(&cache, &source, line_index).await;
    }
    clients.resolve(&source, line_index, bitrate).await
}

#[tauri::command]
async fn get_iptv_catalog(app: tauri::AppHandle, iptv: State<'_, iptv::IptvClient>, refresh: bool) -> Result<iptv::CatalogView, String> {
    let cache = app.path().app_cache_dir().map_err(|_| "无法取得应用缓存目录")?;
    iptv.catalog(&cache, refresh).await
}

#[tauri::command]
async fn read_iptv_resource(iptv: State<'_, iptv::IptvClient>, session_id: u64, url: String,
    range_start: Option<u64>, range_end: Option<u64>, playlist: bool,
    on_chunk: tauri::ipc::Channel<iptv::MediaChunk>, streaming: bool) -> Result<iptv::MediaResponse, String> {
    iptv.read_progress(session_id, &url, range_start, range_end, playlist,
        if streaming && !playlist { Some(on_chunk) } else { None }).await
}

#[tauri::command]
async fn resolve_huya_hls_stream(
    clients: State<'_, LiveClients>,
    source: String,
    line_index: usize,
    bitrate: u32,
) -> Result<LiveStream, String> {
    if source_platform(&source)? != SourcePlatform::Huya {
        return Err("只允许虎牙直播使用 HLS 续签入口".to_string());
    }
    clients.huya.resolve_hls(&source, line_index, bitrate).await
}

#[tauri::command]
async fn renew_huya_hls_lease(
    clients: State<'_, LiveClients>,
    source: String,
    cdn_type: String,
    bitrate: u32,
) -> Result<String, String> {
    if source_platform(&source)? != SourcePlatform::Huya {
        return Err("只允许续签虎牙 HLS 直播地址".to_string());
    }
    clients.huya.renew_hls(&source, &cdn_type, bitrate).await
}

#[tauri::command]
async fn get_bilibili_auth_status(
    clients: State<'_, LiveClients>,
) -> Result<BilibiliAuthStatus, String> {
    clients.bilibili.auth_status().await
}

#[tauri::command]
async fn start_bilibili_qr_login(
    clients: State<'_, LiveClients>,
) -> Result<BilibiliQrLogin, String> {
    clients.bilibili.start_qr_login().await
}

#[tauri::command]
async fn poll_bilibili_qr_login(clients: State<'_, LiveClients>) -> Result<BilibiliQrPoll, String> {
    clients.bilibili.poll_qr_login().await
}

#[tauri::command]
async fn logout_bilibili(clients: State<'_, LiveClients>) -> Result<BilibiliAuthStatus, String> {
    clients.bilibili.logout()
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let live_clients = LiveClients::new().expect("failed to initialize live-source HTTP clients");
    let builder = tauri::Builder::default()
        .plugin(tauri_plugin_clipboard_manager::init())
        .plugin(tauri_plugin_opener::init());

    #[cfg(desktop)]
    let builder = builder.plugin(tauri_plugin_updater::Builder::new().build());

    #[cfg(target_os = "macos")]
    let builder = builder.enable_macos_default_menu(false);

    builder
        .register_uri_scheme_protocol("qiliu-patch", patch_hub::handle_protocol_request)
        .setup(|app| {
            // Android's Activity is not available before Builder::run. Secure
            // storage is optional: report its failure through account commands,
            // rather than aborting the entire player at launch.
            if let Err(error) = initialize_secure_store() {
                eprintln!("Qiliu secure store unavailable: {error}");
            }
            app.manage(patch_hub::PatchHub::initialize(
                app.handle(),
                app.package_info().version.to_string(),
            ));
            Ok(())
        })
        .manage(live_clients)
        .manage(iptv::IptvClient::new())
        .invoke_handler(tauri::generate_handler![
            resolve_live_stream,
            get_iptv_catalog,
            read_iptv_resource,
            resolve_huya_hls_stream,
            renew_huya_hls_lease,
            get_live_status,
            playback_log,
            fetch_twitch_playlist,
            get_bilibili_auth_status,
            start_bilibili_qr_login,
            poll_bilibili_qr_login,
            logout_bilibili,
            patch_hub::get_patch_state,
            patch_hub::check_patches,
            patch_hub::set_patch_enabled,
            patch_hub::rollback_patch,
            patch_hub::report_patch_health,
            app_update::check_app_update,
            app_update::install_app_update,
            app_update::open_release_page
        ])
        .run(tauri::generate_context!())
        .expect("error while running Qiliu");
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    #[ignore = "requires QILIU_LIVE_PROBE and access to the real live platform"]
    fn probe_live_source() {
        let source = std::env::var("QILIU_LIVE_PROBE").expect("set QILIU_LIVE_PROBE to a public live room URL");
        tauri::async_runtime::block_on(async {
            let line = std::env::var("QILIU_PROBE_LINE").ok().and_then(|s| s.parse().ok()).unwrap_or(0);
            let quality = std::env::var("QILIU_PROBE_QUALITY").ok().and_then(|s| s.parse().ok()).unwrap_or(0);
            let stream = LiveClients::new().unwrap().resolve(&source, line, quality).await.unwrap();
            println!("platform={} room={} live={} quality={} lines={}", stream.platform, stream.room_id, stream.is_live, stream.quality_label, stream.line_count);
            if let Some(url) = stream.url {
                let http = live_source::client(&stream.source_url).unwrap();
                let mut response = http.get(url).header("Origin", "http://tauri.localhost").send().await.unwrap().error_for_status().unwrap();
                println!("media type={:?} cors={:?}", response.headers().get("content-type"), response.headers().get("access-control-allow-origin"));
                let first = response.chunk().await.unwrap().expect("stream must return bytes");
                assert!(!first.is_empty());
                if first.len() >= 7 {
                    assert!(first.starts_with(b"FLV") || first.starts_with(b"#EXTM3U"), "expected FLV or HLS media, not an HTML error page");
                }
                println!("received {} initial bytes", first.len());
            }
        });
    }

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
        assert_eq!(source_platform("https://www.douyu.com/9999").unwrap(), SourcePlatform::Douyu);
        assert_eq!(source_platform("https://live.douyin.com/123456").unwrap(), SourcePlatform::Douyin);
        assert_eq!(source_platform("https://v.douyin.com/AbCd/").unwrap(), SourcePlatform::Douyin);
        assert_eq!(
            source_platform("https://tv.cctv.com/live/cctv1/").unwrap(),
            SourcePlatform::Cctv
        );
        assert!(source_platform("https://example.com/5050").is_err());
    }
}
