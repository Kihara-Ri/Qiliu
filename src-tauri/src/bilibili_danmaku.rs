//! 匿名接收 Bilibili 直播间弹幕。断线、静默和令牌失效都会换服务器重连，不影响播放。

use std::future::Future;
use std::io::Read;
use std::time::Duration;

use flate2::read::ZlibDecoder;
use futures_util::{SinkExt, StreamExt};
use reqwest::Client;
use serde_json::{json, Value};
use tokio::time::{interval_at, sleep, timeout, Instant};
use tokio_tungstenite::{connect_async, tungstenite::Message};

use crate::danmaku::ChatMessage;

const ROOM_API: &str = "https://api.live.bilibili.com/room/v1/Room/get_info";
const SERVER_API: &str = "https://api.live.bilibili.com/xlive/web-room/v1/index/getDanmuInfo";
const NAV_API: &str = "https://api.bilibili.com/x/web-interface/nav";
const DEVICE_API: &str = "https://api.bilibili.com/x/frontend/finger/spi";
const USER_AGENT: &str = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36";

const HEADER_LEN: usize = 16;
const MAX_INFLATED: u64 = 8 * 1024 * 1024;
const OP_HEARTBEAT: u32 = 2;
const OP_MESSAGE: u32 = 5;
const OP_AUTH: u32 = 7;
const OP_AUTH_REPLY: u32 = 8;

/// 网页端对查询参数签名时使用的固定取字顺序。
const WBI_ORDER: [usize; 32] = [
    46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35, 27, 43, 5, 49, 33, 9, 42, 19, 29,
    28, 14, 39, 12, 38, 41, 13,
];

#[derive(Debug, Clone)]
pub struct Server {
    pub urls: Vec<String>,
    pub token: String,
    pub device: String,
}

#[derive(Debug)]
pub enum Event {
    Connected,
    /// 一个 JSON 通知，由 `parse_chat` 挑出弹幕。
    Notice(Value),
    Disconnected { reason: String, retry_in: Duration },
}

#[derive(Debug, Clone, Copy)]
pub struct Timing {
    pub connect: Duration,
    pub heartbeat: Duration,
    /// 心跳每次都有回应，超过这个时间什么都没收到就是断了。
    pub silence: Duration,
    pub retry_min: Duration,
    pub retry_max: Duration,
}

impl Default for Timing {
    fn default() -> Self {
        Self {
            connect: Duration::from_secs(10),
            heartbeat: Duration::from_secs(30),
            silence: Duration::from_secs(70),
            retry_min: Duration::from_secs(1),
            retry_max: Duration::from_secs(60),
        }
    }
}

pub struct Api {
    http: Client,
}

impl Api {
    pub fn new() -> Result<Self, String> {
        Client::builder()
            .user_agent(USER_AGENT)
            .timeout(Duration::from_secs(12))
            .build()
            .map(|http| Self { http })
            .map_err(|error| format!("无法初始化弹幕网络客户端：{error}"))
    }

    /// 链接里可能是短号，弹幕服务器只认真实房间号。
    pub async fn room_id(&self, id: &str) -> Result<u64, String> {
        let data = self.get(ROOM_API, &[("room_id", id.to_string())]).await?;
        data["room_id"].as_u64().ok_or_else(|| "Bilibili 没有返回真实房间号".to_string())
    }

    pub async fn server(&self, room: u64) -> Result<Server, String> {
        let (nav, device) = tokio::join!(self.get(NAV_API, &[]), self.get(DEVICE_API, &[]));
        let nav = nav?;
        let mut query = vec![
            ("id", room.to_string()),
            ("type", "0".to_string()),
            ("web_location", "444.8".to_string()),
        ];
        let now = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map_err(|error| error.to_string())?;
        let key = wbi_key(
            nav["wbi_img"]["img_url"].as_str().unwrap_or_default(),
            nav["wbi_img"]["sub_url"].as_str().unwrap_or_default(),
        )
        .ok_or("Bilibili 没有返回签名密钥")?;
        sign(&mut query, &key, now.as_secs());
        let data = self.get(SERVER_API, &query).await?;
        let urls: Vec<_> = data["host_list"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|host| {
                let name = host["host"].as_str()?;
                name.ends_with(".bilibili.com")
                    .then(|| format!("wss://{name}:{}/sub", host["wss_port"].as_u64().unwrap_or(443)))
            })
            .collect();
        let token = data["token"].as_str().unwrap_or_default().to_string();
        if urls.is_empty() || token.is_empty() {
            return Err("Bilibili 没有返回弹幕服务器".to_string());
        }
        let device = device?["b_3"].as_str().unwrap_or_default().to_string();
        Ok(Server { urls, token, device })
    }

    async fn get(&self, url: &str, query: &[(&str, String)]) -> Result<Value, String> {
        let mut payload = self
            .http
            .get(url)
            .header("Referer", "https://live.bilibili.com/")
            .query(query)
            .send()
            .await
            .and_then(|response| response.error_for_status())
            .map_err(|error| format!("连接 Bilibili 失败：{}", error.without_url()))?
            .json::<Value>()
            .await
            .map_err(|error| format!("Bilibili 返回了无法识别的数据：{}", error.without_url()))?;
        // nav 在未登录时返回 -101，但仍带有签名密钥。
        match payload["code"].as_i64() {
            Some(0) => {}
            Some(-101) if url == NAV_API => {}
            code => return Err(format!("Bilibili 拒绝了弹幕请求（状态 {}）", code.unwrap_or(-1))),
        }
        Ok(payload["data"].take())
    }
}

/// 一直运行到调用方丢弃这个 future。
pub async fn receive<F, Fut>(room: u64, timing: Timing, mut find_server: F, mut emit: impl FnMut(Event))
where
    F: FnMut() -> Fut,
    Fut: Future<Output = Result<Server, String>>,
{
    let mut failures = 0u32;
    let mut attempt = 0usize;
    loop {
        let mut connected = false;
        let reason = match find_server().await {
            Err(reason) => reason,
            Ok(server) => {
                let url = &server.urls[attempt % server.urls.len()];
                attempt += 1;
                session(room, url, &server, timing, |event| {
                    connected |= matches!(event, Event::Connected);
                    emit(event);
                })
                .await
            }
        };
        failures = if connected { 0 } else { failures + 1 };
        let retry_in = (timing.retry_min * 2u32.pow(failures.min(6))).min(timing.retry_max);
        emit(Event::Disconnected { reason, retry_in });
        sleep(retry_in).await;
    }
}

/// 跑完一次连接，返回断开原因。
async fn session(room: u64, url: &str, server: &Server, timing: Timing, mut emit: impl FnMut(Event)) -> String {
    let socket = match timeout(timing.connect, connect_async(url)).await {
        Ok(Ok((socket, _))) => socket,
        Ok(Err(error)) => return format!("无法连接弹幕服务器：{error}"),
        Err(_) => return "连接弹幕服务器超时".to_string(),
    };
    let (mut writer, mut reader) = socket.split();
    let auth = json!({
        "uid": 0, "roomid": room, "protover": 2, "platform": "web", "type": 2,
        "buvid": server.device, "key": server.token,
    });
    if let Err(error) = writer.send(Message::binary(encode(OP_AUTH, auth.to_string().as_bytes()))).await {
        return format!("弹幕认证发送失败：{error}");
    }
    let mut heartbeat = interval_at(Instant::now() + timing.heartbeat, timing.heartbeat);
    let mut last_frame = Instant::now();
    loop {
        let frame = tokio::select! {
            _ = heartbeat.tick() => {
                if let Err(error) = writer.send(Message::binary(encode(OP_HEARTBEAT, b""))).await {
                    return format!("弹幕心跳发送失败：{error}");
                }
                continue;
            }
            _ = tokio::time::sleep_until(last_frame + timing.silence) => return "弹幕服务器没有响应".to_string(),
            frame = reader.next() => frame,
        };
        last_frame = Instant::now();
        let bytes = match frame {
            Some(Ok(Message::Binary(bytes))) => bytes,
            Some(Ok(Message::Close(_))) | None => return "弹幕服务器关闭了连接".to_string(),
            Some(Ok(_)) => continue,
            Some(Err(error)) => return format!("弹幕连接中断：{error}"),
        };
        let packets = match decode(&bytes) {
            Ok(packets) => packets,
            Err(error) => return error,
        };
        for (operation, body) in packets {
            match operation {
                OP_AUTH_REPLY => {
                    let code = serde_json::from_slice::<Value>(&body).ok().and_then(|reply| reply["code"].as_i64());
                    if code != Some(0) {
                        return format!("弹幕认证未通过（状态 {}）", code.unwrap_or(-1));
                    }
                    emit(Event::Connected);
                }
                OP_MESSAGE => {
                    if let Ok(notice) = serde_json::from_slice(&body) {
                        emit(Event::Notice(notice));
                    }
                }
                _ => {}
            }
        }
    }
}

fn encode(operation: u32, body: &[u8]) -> Vec<u8> {
    let mut packet = Vec::with_capacity(HEADER_LEN + body.len());
    packet.extend(((HEADER_LEN + body.len()) as u32).to_be_bytes());
    packet.extend((HEADER_LEN as u16).to_be_bytes());
    packet.extend(1u16.to_be_bytes());
    packet.extend(operation.to_be_bytes());
    packet.extend(1u32.to_be_bytes());
    packet.extend(body);
    packet
}

/// 一帧里可能连着多个包，压缩包解开后又是一串包。
fn decode(frame: &[u8]) -> Result<Vec<(u32, Vec<u8>)>, String> {
    let mut packets = Vec::new();
    split_packets(frame, true, &mut packets)?;
    Ok(packets)
}

fn split_packets(mut rest: &[u8], may_inflate: bool, packets: &mut Vec<(u32, Vec<u8>)>) -> Result<(), String> {
    let broken = || "弹幕数据包格式不正确".to_string();
    while !rest.is_empty() {
        let header = rest.get(..HEADER_LEN).ok_or_else(broken)?;
        let total = u32::from_be_bytes([header[0], header[1], header[2], header[3]]) as usize;
        let head = u16::from_be_bytes([header[4], header[5]]) as usize;
        let version = u16::from_be_bytes([header[6], header[7]]);
        let operation = u32::from_be_bytes([header[8], header[9], header[10], header[11]]);
        if head < HEADER_LEN {
            return Err(broken());
        }
        let body = rest.get(head..total).ok_or_else(broken)?;
        match version {
            2 if may_inflate => {
                let mut inflated = Vec::new();
                ZlibDecoder::new(body).take(MAX_INFLATED).read_to_end(&mut inflated).map_err(|_| broken())?;
                split_packets(&inflated, false, packets)?;
            }
            0 | 1 => packets.push((operation, body.to_vec())),
            _ => return Err(format!("不支持的弹幕压缩方式（{version}）")),
        }
        rest = &rest[total..];
    }
    Ok(())
}

/// 从通知里取出观众打的字和醒目留言，其他通知（礼物、进场等）返回 `None`。
pub fn parse_chat(notice: &Value) -> Option<ChatMessage> {
    let command = notice["cmd"].as_str()?;
    if command.split(':').next() == Some("DANMU_MSG") {
        let info = &notice["info"];
        let positive = |index: usize| info[0][index].as_i64().unwrap_or(0) > 0;
        return Some(ChatMessage {
            text: info[1].as_str()?.to_string(),
            // 9：抽奖等自动发送；12：整条是一张表情贴图。
            automatic: positive(9) || positive(12),
        });
    }
    if command == "SUPER_CHAT_MESSAGE" {
        return Some(ChatMessage {
            text: notice["data"]["message"].as_str()?.to_string(),
            automatic: false,
        });
    }
    None
}

fn wbi_key(img_url: &str, sub_url: &str) -> Option<String> {
    let stem = |url: &str| Some(url.rsplit('/').next()?.split('.').next()?.to_string());
    let raw = (stem(img_url)? + &stem(sub_url)?).into_bytes();
    WBI_ORDER.iter().map(|&index| raw.get(index).map(|&byte| byte as char)).collect()
}

/// 参数值都由本模块给出，只含数字和点，不需要转义。
fn sign(query: &mut Vec<(&str, String)>, key: &str, timestamp: u64) {
    query.push(("wts", timestamp.to_string()));
    query.sort_by_key(|(name, _)| *name);
    let joined = query.iter().map(|(name, value)| format!("{name}={value}")).collect::<Vec<_>>().join("&");
    query.push(("w_rid", format!("{:x}", md5::compute(joined + key))));
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::danmaku::Digest;
    use std::cell::{Cell, RefCell};
    use std::collections::BTreeMap;
    use std::io::Write;
    use tokio::net::TcpListener;
    use tokio_tungstenite::accept_async;

    fn notice(text: &str) -> Vec<u8> {
        json!({"cmd": "DANMU_MSG", "info": [[0, 1, 25, 0, 0, 0, 0, "", 0, 0, 0, "", 0], text, [7, "观众"]]})
            .to_string()
            .into_bytes()
    }

    fn compressed(packets: &[u8]) -> Vec<u8> {
        let mut encoder = flate2::write::ZlibEncoder::new(Vec::new(), flate2::Compression::fast());
        encoder.write_all(packets).unwrap();
        let mut frame = encode(OP_MESSAGE, &encoder.finish().unwrap());
        frame[7] = 2;
        frame
    }

    #[test]
    fn unpacks_several_messages_from_one_compressed_frame() {
        let inner = [encode(OP_MESSAGE, &notice("一")), encode(OP_MESSAGE, &notice("二"))].concat();
        let texts: Vec<_> = decode(&compressed(&inner))
            .unwrap()
            .iter()
            .map(|(_, body)| parse_chat(&serde_json::from_slice(body).unwrap()).unwrap().text)
            .collect();
        assert_eq!(texts, ["一", "二"]);
    }

    #[test]
    fn rejects_malformed_frames_without_panicking() {
        let mut short_head = encode(OP_MESSAGE, b"{}");
        short_head[5] = 0;
        let mut long_total = encode(OP_MESSAGE, b"{}");
        long_total[0] = 0xff;
        let nested = compressed(&compressed(&encode(OP_MESSAGE, b"{}")));
        let mut garbage = encode(OP_MESSAGE, b"not zlib");
        garbage[7] = 2;
        for frame in [vec![0; 5], vec![0; 16], short_head, long_total, nested, garbage] {
            assert!(decode(&frame).is_err());
        }
    }

    #[test]
    fn separates_typed_messages_from_everything_else() {
        let typed = json!({"cmd": "DANMU_MSG:4:0:2:2:2:0", "info": [[0, 1, 25, 0, 0, 0, 0, "", 0, 0, 0, "", 0], "你好", [42, "x"]]});
        assert_eq!(
            parse_chat(&typed),
            Some(ChatMessage { text: "你好".into(), automatic: false })
        );
        let mut sticker = typed;
        sticker["info"][0][12] = json!(1);
        assert!(parse_chat(&sticker).unwrap().automatic);
        assert_eq!(parse_chat(&json!({"cmd": "SEND_GIFT", "data": {}})), None);
        let paid = json!({"cmd": "SUPER_CHAT_MESSAGE", "data": {"uid": 1, "message": "问个问题"}});
        assert_eq!(parse_chat(&paid).unwrap().text, "问个问题");
    }

    #[test]
    fn signs_queries_like_the_web_player() {
        let key = wbi_key(
            "https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png",
            "https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png",
        )
        .unwrap();
        assert_eq!(key, "ea1db124af3c7062474693fa704f4ff8");
        let mut query = vec![("foo", "114".to_string()), ("bar", "514".to_string()), ("zab", "1919810".to_string())];
        sign(&mut query, &key, 1_702_204_169);
        assert_eq!(query.last().unwrap().1, "8f6f2b5b3d485fe1886cec6a0be8c5d4");
    }

    /// 本地假服务器：第一次发一条就断，第二次认证后不再说话，第三次又发一条。
    #[tokio::test]
    async fn reconnects_after_a_drop_and_after_silence() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let url = format!("ws://{}/sub", listener.local_addr().unwrap());
        let server = async {
            let mut open = Vec::new();
            for round in 0.. {
                let mut socket = accept_async(listener.accept().await.unwrap().0).await.unwrap();
                let login = socket.next().await.unwrap().unwrap().into_data();
                assert_eq!(decode(&login).unwrap()[0].0, OP_AUTH);
                socket.send(Message::binary(encode(OP_AUTH_REPLY, br#"{"code":0}"#))).await.unwrap();
                if round != 1 {
                    let text = notice(&format!("第{round}次"));
                    socket.send(Message::binary(compressed(&encode(OP_MESSAGE, &text)))).await.unwrap();
                }
                if round > 0 {
                    open.push(socket);
                }
            }
        };
        let timing = Timing {
            heartbeat: Duration::from_millis(50),
            silence: Duration::from_millis(200),
            retry_min: Duration::from_millis(5),
            ..Timing::default()
        };
        let (texts, drops) = (RefCell::new(Vec::new()), RefCell::new(Vec::new()));
        let lookups = Cell::new(0);
        let client = receive(
            1,
            timing,
            || {
                lookups.set(lookups.get() + 1);
                let found = Server { urls: vec![url.clone()], token: "t".into(), device: "d".into() };
                async { Ok(found) }
            },
            |event| match event {
                Event::Notice(value) => texts.borrow_mut().push(parse_chat(&value).unwrap().text),
                Event::Disconnected { reason, .. } => drops.borrow_mut().push(reason),
                Event::Connected => {}
            },
        );
        let done = async {
            while texts.borrow().len() < 2 {
                sleep(Duration::from_millis(5)).await;
            }
        };
        tokio::select! {
            _ = server => {}
            _ = client => {}
            result = timeout(Duration::from_secs(5), done) => result.expect("没有重新连上"),
        }
        assert_eq!(*texts.borrow(), ["第0次", "第2次"]);
        assert_eq!(drops.borrow().len(), 2);
        assert_eq!(drops.borrow()[1], "弹幕服务器没有响应");
        assert_eq!(lookups.get(), 3, "每次重连都要换新令牌");
    }

    /// QILIU_DANMAKU_ROOMS=房间号,房间号 QILIU_DANMAKU_SECONDS=300 cargo test live_rooms -- --ignored --nocapture
    /// 设置 QILIU_DANMAKU_DUMP=目录 会保存弹幕文字和字段统计，不含用户名。
    #[tokio::test]
    #[ignore = "requires currently live public Bilibili rooms and network access"]
    async fn receives_live_rooms() {
        let rooms = std::env::var("QILIU_DANMAKU_ROOMS").expect("QILIU_DANMAKU_ROOMS");
        let seconds = std::env::var("QILIU_DANMAKU_SECONDS").ok().and_then(|value| value.parse().ok()).unwrap_or(60);
        let results = futures_util::future::join_all(
            rooms.split(',').map(|room| probe(room, Duration::from_secs(seconds))),
        )
        .await;
        for (room, result) in rooms.split(',').zip(&results) {
            match result {
                Ok(report) => println!("{report}\n"),
                Err(error) => println!("房间 {room}：{error}\n"),
            }
        }
        assert!(results.iter().all(Result::is_ok));
    }

    async fn probe(id: &str, length: Duration) -> Result<String, String> {
        let api = Api::new()?;
        let room = api.room_id(id).await?;
        let started = Instant::now();
        let mut digest = Digest::default();
        let mut commands = BTreeMap::<String, u32>::new();
        let (mut chats, mut dropped, mut connects) = (0u32, 0u32, 0u32);
        let (mut first, mut last, mut gap) = (None, None::<Instant>, Duration::ZERO);
        let mut log = String::new();
        let mut dump = String::new();
        let feed = receive(room, Timing::default(), || api.server(room), |event| match event {
            Event::Connected => {
                connects += 1;
                log += &format!("\n  {:>4}s 已连接", started.elapsed().as_secs());
            }
            Event::Disconnected { reason, retry_in } => {
                log += &format!("\n  {:>4}s 断开：{reason}，{retry_in:?} 后重连", started.elapsed().as_secs());
            }
            Event::Notice(value) => {
                let command = value["cmd"].as_str().unwrap_or("?").to_string();
                let Some(chat) = parse_chat(&value) else {
                    *commands.entry(command).or_default() += 1;
                    return;
                };
                *commands.entry(command).or_default() += 1;
                let now = Instant::now();
                first.get_or_insert(now - started);
                gap = gap.max(last.map_or(Duration::ZERO, |at| now - at));
                last = Some(now);
                chats += 1;
                let kept = digest.push(&chat, now.into_std());
                dropped += u32::from(!kept);
                let flags = [&value["info"][0][9], &value["info"][0][12]].map(|flag| flag.as_i64().unwrap_or(0));
                dump += &format!("{}\n", json!({"ms": (now - started).as_millis() as u64, "text": chat.text, "kept": kept, "flags": flags}));
            }
        });
        let _ = timeout(length, feed).await;
        let shown = digest.lines(std::time::Instant::now()).len();
        if let Ok(directory) = std::env::var("QILIU_DANMAKU_DUMP") {
            std::fs::write(format!("{directory}/{id}.jsonl"), dump).map_err(|error| error.to_string())?;
        }
        commands.retain(|_, count| *count > 1);
        Ok(format!(
            "房间 {id} {}s\n  连接 {connects} 次{log}\n  弹幕 {chats} 条（丢弃 {dropped}），首条 {:?}，最长间隔 {:.1}s\n  最近 3 分钟显示 {shown} 行\n  通知 {commands:?}",
            length.as_secs(),
            first,
            gap.as_secs_f32(),
        ))
    }
}
