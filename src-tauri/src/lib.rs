#[cfg(target_os = "android")]
mod android_context;
mod app_update;
mod bilibili;
mod bilibili_auth;
mod bilibili_danmaku;
mod cctv;
mod huya;
mod huya_danmaku;
mod douyu;
mod douyu_danmaku;
mod douyin;
mod douyin_sign;
mod danmaku;
mod danmaku_feed;
mod danmaku_socket;
mod live_source;
#[cfg(target_os = "macos")]
mod macos_menu;
mod iptv;
mod iptv_transport;
mod huya_wup;
mod patch_hub;
mod player_frame_ratio;
mod providers;
mod search;
mod stream;
mod twitch;
mod twitch_danmaku;

use bilibili_auth::{BilibiliAuthStatus, BilibiliQrLogin, BilibiliQrPoll};
use providers::{source_platform, LiveClients, ResolveRequest, SourcePlatform};
use stream::LiveStream;
use tauri::{Manager, State};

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
    clients.is_live(&source).await
}

#[tauri::command]
async fn search_anchors(query: String) -> Result<Vec<search::AnchorSearchHit>, String> {
    search::search_anchors(&query).await
}

#[tauri::command]
async fn resolve_live_stream(
    clients: State<'_, LiveClients>,
    source: String,
    line_index: usize,
    bitrate: u32,
) -> Result<LiveStream, String> {
    clients.resolve(ResolveRequest {
        source: &source,
        line_index,
        quality: bitrate,
    }).await
}

#[tauri::command]
async fn get_iptv_catalog(clients: State<'_, LiveClients>, refresh: bool) -> Result<iptv::CatalogView, String> {
    clients.iptv.client.catalog(clients.iptv.cache_dir()?, refresh).await
}

#[tauri::command]
async fn read_iptv_resource(clients: State<'_, LiveClients>, session_id: u64, url: String,
    range_start: Option<u64>, range_end: Option<u64>, playlist: bool,
    on_chunk: tauri::ipc::Channel<iptv::MediaChunk>, streaming: bool) -> Result<iptv::MediaResponse, String> {
    clients.iptv.client.read_progress(session_id, &url, range_start, range_end, playlist,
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

#[tauri::command]
fn start_danmaku(feed: State<'_, danmaku_feed::DanmakuFeed>, source: String) -> Result<(), String> {
    feed.start(&source)
}

#[tauri::command]
fn stop_danmaku(feed: State<'_, danmaku_feed::DanmakuFeed>) {
    feed.stop();
}

#[tauri::command]
fn read_danmaku(feed: State<'_, danmaku_feed::DanmakuFeed>) -> danmaku_feed::DanmakuView {
    feed.read()
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let builder = tauri::Builder::default()
        .plugin(tauri_plugin_clipboard_manager::init())
        .plugin(tauri_plugin_opener::init());

    #[cfg(desktop)]
    let builder = builder.plugin(tauri_plugin_updater::Builder::new().build());

    #[cfg(target_os = "macos")]
    let builder = builder.menu(macos_menu::build);

    builder
        .register_uri_scheme_protocol("qiliu-patch", patch_hub::handle_protocol_request)
        .setup(|app| {
            // Android's Activity is not available before Builder::run. Secure
            // storage is optional: report its failure through account commands,
            // rather than aborting the entire player at launch.
            if let Err(error) = initialize_secure_store() {
                eprintln!("Qiliu secure store unavailable: {error}");
            }
            let cache = app.path().app_cache_dir().map_err(|_| "无法取得应用缓存目录".to_string());
            app.manage(LiveClients::new(cache).map_err(std::io::Error::other)?);
            app.manage(danmaku_feed::DanmakuFeed::default());
            app.manage(player_frame_ratio::PlayerFrame::default());
            app.manage(patch_hub::PatchHub::initialize(
                app.handle(),
                app.package_info().version.to_string(),
            ));
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            player_frame_ratio::set_player_frame_ratio,
            player_frame_ratio::set_side_column,
            resolve_live_stream,
            get_iptv_catalog,
            read_iptv_resource,
            resolve_huya_hls_stream,
            renew_huya_hls_lease,
            get_live_status,
            search_anchors,
            playback_log,
            fetch_twitch_playlist,
            get_bilibili_auth_status,
            start_bilibili_qr_login,
            poll_bilibili_qr_login,
            logout_bilibili,
            start_danmaku,
            stop_danmaku,
            read_danmaku,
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
            let stream = LiveClients::new(Err("probe requires a room URL".into())).unwrap()
                .resolve(ResolveRequest { source: &source, line_index: line, quality }).await.unwrap();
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
}
