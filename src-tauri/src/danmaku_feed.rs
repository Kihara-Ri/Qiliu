//! 播放期间在后台收弹幕。界面只在面板打开时来读，平时不产生前后端通信。

use std::collections::BTreeMap;
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant};

use serde::Serialize;
use tauri::async_runtime::JoinHandle;

use crate::bilibili::parse_room_id;
use crate::bilibili_danmaku::Api;
use crate::danmaku::Digest;
use crate::danmaku_socket::{receive, Event, Session, Timing};
use crate::douyu::DouyuClient;
use crate::huya::HuyaClient;
use crate::providers::{source_platform, SourcePlatform};
use crate::twitch::TwitchClient;
use crate::{douyu_danmaku, huya_danmaku, twitch_danmaku};

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum FeedStatus {
    #[default]
    Connecting,
    Connected,
    Interrupted,
}

#[derive(Debug, Default, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DanmakuView {
    status: FeedStatus,
    lines: Vec<LineView>,
    /// 表情代码到图片地址。
    emotes: BTreeMap<String, String>,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
struct LineView {
    id: u64,
    text: String,
    count: u32,
    age_seconds: u64,
}

#[derive(Default)]
struct Record {
    status: FeedStatus,
    digest: Digest,
}

#[derive(Default)]
pub struct DanmakuFeed {
    running: Mutex<Option<Running>>,
}

struct Running {
    record: Arc<Mutex<Record>>,
    task: JoinHandle<()>,
}

impl Drop for Running {
    fn drop(&mut self) {
        self.task.abort();
    }
}

impl DanmakuFeed {
    /// 换直播间会丢掉上一间的记录。
    pub fn start(&self, source: &str) -> Result<(), String> {
        let room = Room::new(source)?;
        let record = Arc::new(Mutex::new(Record::default()));
        let task = tauri::async_runtime::spawn(run(room, record.clone()));
        *lock(&self.running) = Some(Running { record, task });
        Ok(())
    }

    pub fn stop(&self) {
        *lock(&self.running) = None;
    }

    pub fn read(&self) -> DanmakuView {
        let running = lock(&self.running);
        let Some(running) = running.as_ref() else {
            return DanmakuView::default();
        };
        let now = Instant::now();
        let mut record = lock(&running.record);
        let status = record.status;
        let lines: Vec<_> = record
            .digest
            .lines(now)
            .into_iter()
            .map(|line| LineView {
                id: line.id,
                text: line.text.clone(),
                count: line.count,
                age_seconds: now.duration_since(line.first_seen).as_secs(),
            })
            .collect();
        let emotes = lines
            .iter()
            .flat_map(|line| record.digest.emotes_in(&line.text).map(|(code, url)| (code.clone(), url.clone())).collect::<Vec<_>>())
            .collect();
        DanmakuView { status, lines, emotes }
    }
}

/// 各平台查房间号的方式不同；查到后记住，重连时不再重复查。
enum Room {
    Bilibili { api: Api, source: String, id: Option<u64> },
    Douyu { client: DouyuClient, source: String, id: Option<String> },
    Huya { client: HuyaClient, source: String, uid: Option<u64> },
    Twitch { login: String },
}

impl Room {
    fn new(source: &str) -> Result<Self, String> {
        let source = source.trim();
        Ok(match source_platform(source)? {
            SourcePlatform::Bilibili => Self::Bilibili { api: Api::new()?, source: parse_room_id(source)?, id: None },
            SourcePlatform::Douyu => Self::Douyu { client: DouyuClient::new()?, source: source.into(), id: None },
            SourcePlatform::Huya => Self::Huya { client: HuyaClient::new()?, source: source.into(), uid: None },
            SourcePlatform::Twitch => Self::Twitch { login: TwitchClient::channel(source)? },
            _ => return Err("这个平台暂时没有弹幕记录".to_string()),
        })
    }

    /// 只有斗鱼需要另外查抽奖口令；其他平台在弹幕里就有标记。外层 `None` 表示这次没查到结果。
    async fn password(&mut self) -> Option<Option<String>> {
        let Self::Douyu { client, source, id } = self else { return None };
        if id.is_none() {
            *id = client.room_id(source).await.ok();
        }
        client.lottery_password(id.as_deref()?).await.ok()
    }

    async fn session(&mut self, attempt: usize) -> Result<Session, String> {
        Ok(match self {
            Self::Bilibili { api, source, id } => {
                let room = match *id {
                    Some(room) => room,
                    None => *id.insert(api.room_id(source).await?),
                };
                // 每次重连都换新令牌。
                api.server(room).await?.session(room, attempt)
            }
            Self::Douyu { client, source, id } => {
                if id.is_none() {
                    *id = Some(client.room_id(source).await?);
                }
                douyu_danmaku::session(id.as_deref().unwrap_or_default(), attempt)
            }
            Self::Huya { client, source, uid } => {
                let found = match *uid {
                    Some(found) => found,
                    None => *uid.insert(client.presenter_uid(source).await?),
                };
                huya_danmaku::session(found)
            }
            Self::Twitch { login } => twitch_danmaku::session(login),
        })
    }
}

const PASSWORD_REFRESH: Duration = Duration::from_secs(30);

/// 一直运行，由调用方丢弃。
async fn watch_password(room: &tokio::sync::Mutex<Room>, mut apply: impl FnMut(Option<String>)) {
    if !matches!(*room.lock().await, Room::Douyu { .. }) {
        return;
    }
    loop {
        if let Some(password) = room.lock().await.password().await {
            apply(password);
        }
        tokio::time::sleep(PASSWORD_REFRESH).await;
    }
}

async fn run(room: Room, record: Arc<Mutex<Record>>) {
    let room = tokio::sync::Mutex::new(room);
    let passwords = watch_password(&room, |password| lock(&record).digest.mute(password.as_deref()));
    let chat = receive(
        Timing::default(),
        |attempt| {
            let room = &room;
            async move { room.lock().await.session(attempt).await }
        },
        |event| {
            let mut record = lock(&record);
            match event {
                Event::Connected => record.status = FeedStatus::Connected,
                Event::Disconnected { reason, retry_in } => {
                    eprintln!("Qiliu danmaku: {reason}; retry in {retry_in:?}");
                    record.status = FeedStatus::Interrupted;
                }
                Event::Chat(message) => {
                    record.digest.push(&message, Instant::now());
                }
            }
        },
    );
    tokio::join!(passwords, chat);
}

/// 弹幕只是辅助信息：即使某次处理出错，也不让后续读取跟着失败。
fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn describes_lines_the_way_the_panel_expects() {
        let view = DanmakuView {
            status: FeedStatus::Connected,
            lines: vec![LineView { id: 3, text: "加油".into(), count: 2, age_seconds: 61 }],
            emotes: BTreeMap::new(),
        };
        assert_eq!(
            serde_json::to_value(view).unwrap(),
            serde_json::json!({
                "status": "connected",
                "emotes": {},
                "lines": [{"id": 3, "text": "加油", "count": 2, "ageSeconds": 61}],
            })
        );
    }

    #[test]
    fn only_accepts_platforms_with_chat_and_is_empty_when_stopped() {
        for source in [
            "https://live.bilibili.com/5050",
            "https://www.huya.com/998",
            "www.douyu.com/9999",
            "https://www.twitch.tv/abc",
        ] {
            assert!(Room::new(source).is_ok(), "{source}");
        }
        for source in ["https://live.douyin.com/1", "iptv://channel/News.jp", "https://example.com/1"] {
            assert!(Room::new(source).is_err(), "{source}");
        }
        let feed = DanmakuFeed::default();
        assert!(feed.start("https://live.douyin.com/1").is_err());
        feed.stop();
        assert!(feed.read().lines.is_empty());
    }

    /// QILIU_DANMAKU_ROOMS=直播间链接,链接 QILIU_DANMAKU_SECONDS=300 cargo test live_rooms -- --ignored --nocapture
    /// 设置 QILIU_DANMAKU_DUMP=目录 会保存弹幕文字，不含用户名。
    #[tokio::test]
    #[ignore = "requires currently live public rooms and network access"]
    async fn receives_live_rooms() {
        let rooms = std::env::var("QILIU_DANMAKU_ROOMS").expect("QILIU_DANMAKU_ROOMS");
        let seconds = std::env::var("QILIU_DANMAKU_SECONDS").ok().and_then(|value| value.parse().ok()).unwrap_or(60);
        let results = futures_util::future::join_all(
            rooms.split(',').enumerate().map(|(index, room)| probe(index, room, Duration::from_secs(seconds))),
        )
        .await;
        for (room, result) in rooms.split(',').zip(&results) {
            match result {
                Ok(report) => println!("{report}\n"),
                Err(error) => println!("{room}：{error}\n"),
            }
        }
        assert!(results.iter().all(Result::is_ok));
    }

    async fn probe(index: usize, source: &str, length: Duration) -> Result<String, String> {
        let room = tokio::sync::Mutex::new(Room::new(source)?);
        let started = Instant::now();
        let digest = Mutex::new(Digest::default());
        let mut passwords = Vec::new();
        let (mut chats, mut dropped, mut connects) = (0u32, 0u32, 0u32);
        let (mut log, mut dump) = (String::new(), String::new());
        let feed = receive(
            Timing::default(),
            |attempt| {
                let room = &room;
                async move { room.lock().await.session(attempt).await }
            },
            |event| match event {
                Event::Connected => {
                    connects += 1;
                    log += &format!("\n  {:>4}s 已连接", started.elapsed().as_secs());
                }
                Event::Disconnected { reason, retry_in } => {
                    log += &format!("\n  {:>4}s 断开：{reason}，{retry_in:?} 后重连", started.elapsed().as_secs());
                }
                Event::Chat(chat) => {
                    chats += 1;
                    let kept = lock(&digest).push(&chat, Instant::now());
                    dropped += u32::from(!kept);
                    dump += &format!("{}\n", serde_json::json!({"ms": started.elapsed().as_millis() as u64, "text": chat.text, "kept": kept, "flags": [u8::from(chat.automatic)]}));
                }
            },
        );
        let watch = watch_password(&room, |password| {
            lock(&digest).mute(password.as_deref());
            passwords.push(password);
        });
        let _ = tokio::time::timeout(length, async { tokio::join!(watch, feed) }).await;
        let mut digest = lock(&digest);
        let shown: Vec<_> = digest.lines(Instant::now()).into_iter().map(|line| format!("{} ×{}", line.text, line.count)).collect();
        if let Ok(directory) = std::env::var("QILIU_DANMAKU_DUMP") {
            std::fs::write(format!("{directory}/{index}.jsonl"), dump).map_err(|error| error.to_string())?;
        }
        let sample = shown.iter().rev().take(8).rev().cloned().collect::<Vec<_>>().join("\n    ");
        if connects == 0 {
            return Err(format!("没有连上{log}"));
        }
        Ok(format!(
            "{source} {}s\n  连接 {connects} 次{log}\n  弹幕 {chats} 条（丢弃 {dropped}），显示 {} 行，抽奖口令查询 {passwords:?}\n    {sample}",
            length.as_secs(),
            shown.len(),
        ))
    }
}
