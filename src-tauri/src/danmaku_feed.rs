//! 播放期间在后台收弹幕。界面只在面板打开时来读，平时不产生前后端通信。

use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant};

use serde::Serialize;
use tauri::async_runtime::JoinHandle;

use crate::bilibili::parse_room_id;
use crate::bilibili_danmaku::{parse_chat, receive, Api, Event, Timing};
use crate::danmaku::Digest;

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
        let room = parse_room_id(source)?;
        let api = Api::new()?;
        let record = Arc::new(Mutex::new(Record::default()));
        let task = tauri::async_runtime::spawn(run(api, room, record.clone()));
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
        DanmakuView {
            status: record.status,
            lines: record
                .digest
                .lines(now)
                .into_iter()
                .map(|line| LineView {
                    id: line.id,
                    text: line.text.clone(),
                    count: line.count,
                    age_seconds: now.duration_since(line.first_seen).as_secs(),
                })
                .collect(),
        }
    }
}

async fn run(api: Api, room: String, record: Arc<Mutex<Record>>) {
    let room = loop {
        match api.room_id(&room).await {
            Ok(room) => break room,
            Err(_) => {
                lock(&record).status = FeedStatus::Interrupted;
                tokio::time::sleep(Duration::from_secs(10)).await;
            }
        }
    };
    receive(room, Timing::default(), || api.server(room), |event| {
        let mut record = lock(&record);
        match event {
            Event::Connected => record.status = FeedStatus::Connected,
            Event::Disconnected { reason, retry_in } => {
                eprintln!("Qiliu danmaku: {reason}; retry in {retry_in:?}");
                record.status = FeedStatus::Interrupted;
            }
            Event::Notice(notice) => {
                if let Some(message) = parse_chat(&notice) {
                    record.digest.push(&message, Instant::now());
                }
            }
        }
    })
    .await;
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
        };
        assert_eq!(
            serde_json::to_value(view).unwrap(),
            serde_json::json!({
                "status": "connected",
                "lines": [{"id": 3, "text": "加油", "count": 2, "ageSeconds": 61}],
            })
        );
    }

    #[test]
    fn only_accepts_bilibili_rooms_and_is_empty_when_stopped() {
        let feed = DanmakuFeed::default();
        assert!(feed.start("https://www.huya.com/123").is_err());
        feed.stop();
        assert!(feed.read().lines.is_empty());
    }
}
