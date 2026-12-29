//! 各平台弹幕共用的 WebSocket 接收：认证、心跳、静默判定和重连。协议差异由 `Session` 描述。

use std::future::Future;
use std::time::Duration;

use futures_util::{SinkExt, StreamExt};
use tokio::time::{interval_at, sleep, timeout, Instant};
use tokio_tungstenite::{connect_async, tungstenite::Message};

use crate::danmaku::ChatMessage;

/// 一次连接要用到的全部信息。
pub struct Session {
    pub url: String,
    /// 连上后依次发出。
    pub hello: Vec<Message>,
    pub heartbeat: Message,
    pub decode: fn(&Message) -> Result<Vec<Incoming>, String>,
}

/// 解开一帧后要做的事。
#[derive(Debug, Clone, PartialEq)]
pub enum Incoming {
    Connected,
    Chat(ChatMessage),
    /// 协议要求立即回复，例如 Twitch 的 PONG。
    Reply(Message),
}

#[derive(Debug)]
pub enum Event {
    Connected,
    Chat(ChatMessage),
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

/// 一直运行到调用方丢弃这个 future。参数是第几次尝试，用来轮换服务器。
pub async fn receive<F, Fut>(timing: Timing, mut find_session: F, mut emit: impl FnMut(Event))
where
    F: FnMut(usize) -> Fut,
    Fut: Future<Output = Result<Session, String>>,
{
    let mut failures = 0u32;
    let mut attempt = 0usize;
    loop {
        let mut connected = false;
        let reason = match find_session(attempt).await {
            Err(reason) => reason,
            Ok(session) => {
                attempt += 1;
                run(session, timing, |event| {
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
async fn run(session: Session, timing: Timing, mut emit: impl FnMut(Event)) -> String {
    let socket = match timeout(timing.connect, connect_async(&session.url)).await {
        Ok(Ok((socket, _))) => socket,
        Ok(Err(error)) => return format!("无法连接弹幕服务器：{error}"),
        Err(_) => return "连接弹幕服务器超时".to_string(),
    };
    let (mut writer, mut reader) = socket.split();
    for message in session.hello {
        if let Err(error) = writer.send(message).await {
            return format!("弹幕认证发送失败：{error}");
        }
    }
    let mut heartbeat = interval_at(Instant::now() + timing.heartbeat, timing.heartbeat);
    let mut last_frame = Instant::now();
    loop {
        let frame = tokio::select! {
            _ = heartbeat.tick() => {
                if let Err(error) = writer.send(session.heartbeat.clone()).await {
                    return format!("弹幕心跳发送失败：{error}");
                }
                continue;
            }
            _ = tokio::time::sleep_until(last_frame + timing.silence) => return "弹幕服务器没有响应".to_string(),
            frame = reader.next() => frame,
        };
        last_frame = Instant::now();
        let message = match frame {
            Some(Ok(Message::Close(_))) | None => return "弹幕服务器关闭了连接".to_string(),
            Some(Ok(message)) => message,
            Some(Err(error)) => return format!("弹幕连接中断：{error}"),
        };
        let incoming = match (session.decode)(&message) {
            Ok(incoming) => incoming,
            Err(error) => return error,
        };
        for item in incoming {
            match item {
                Incoming::Connected => emit(Event::Connected),
                Incoming::Chat(chat) => emit(Event::Chat(chat)),
                Incoming::Reply(reply) => {
                    if let Err(error) = writer.send(reply).await {
                        return format!("弹幕回复发送失败：{error}");
                    }
                }
            }
        }
    }
}
