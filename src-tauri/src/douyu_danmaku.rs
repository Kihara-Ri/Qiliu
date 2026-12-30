//! 匿名接收斗鱼直播间弹幕。报文是 STT 文本：`键@=值/`，外面套长度头。

use tokio_tungstenite::tungstenite::Message;

use crate::danmaku::ChatMessage;
use crate::danmaku_socket::{Incoming, Session};

const SERVERS: [&str; 3] = [
    "wss://danmuproxy.douyu.com:8506/",
    "wss://danmuproxy.douyu.com:8505/",
    "wss://danmuproxy.douyu.com:8504/",
];
const HEADER_LEN: usize = 12;
const FROM_CLIENT: u16 = 689;

/// 房间号只含数字，不需要转义。登录和进组可以连着发。
pub fn session(room: &str, attempt: usize) -> Session {
    Session {
        url: SERVERS[attempt % SERVERS.len()].to_string(),
        hello: vec![
            packet(&format!("type@=loginreq/roomid@={room}/")),
            packet(&format!("type@=joingroup/rid@={room}/gid@=-9999/")),
        ],
        heartbeat: packet("type@=mrkl/"),
        decode: read_frame,
    }
}

fn packet(body: &str) -> Message {
    let length = (body.len() + 9) as u32;
    let mut bytes = Vec::with_capacity(body.len() + HEADER_LEN + 1);
    bytes.extend(length.to_le_bytes());
    bytes.extend(length.to_le_bytes());
    bytes.extend(FROM_CLIENT.to_le_bytes());
    bytes.extend([0, 0]);
    bytes.extend(body.as_bytes());
    bytes.push(0);
    Message::binary(bytes)
}

fn read_frame(message: &Message) -> Result<Vec<Incoming>, String> {
    let Message::Binary(bytes) = message else { return Ok(Vec::new()) };
    let broken = || "弹幕数据包格式不正确".to_string();
    let mut rest: &[u8] = bytes;
    let mut incoming = Vec::new();
    while !rest.is_empty() {
        let header = rest.get(..4).ok_or_else(broken)?;
        // 长度不含开头这 4 个字节。
        let total = u32::from_le_bytes([header[0], header[1], header[2], header[3]]) as usize;
        let end = total.checked_add(4).filter(|_| total >= HEADER_LEN - 4).ok_or_else(broken)?;
        let body = rest.get(HEADER_LEN..end).ok_or_else(broken)?;
        let body = String::from_utf8_lossy(body.strip_suffix(&[0]).unwrap_or(body));
        match field(&body, "type").as_deref() {
            Some("loginres") => incoming.push(Incoming::Connected),
            Some("chatmsg") => {
                if let Some(text) = field(&body, "txt") {
                    incoming.push(Incoming::Chat(ChatMessage { text, automatic: false, ..Default::default() }));
                }
            }
            Some("error") => return Err(format!("斗鱼弹幕服务器拒绝了请求（{}）", field(&body, "code").unwrap_or_default())),
            _ => {}
        }
        rest = &rest[end..];
    }
    Ok(incoming)
}

fn field(body: &str, name: &str) -> Option<String> {
    body.split('/')
        .find_map(|pair| pair.strip_prefix(name)?.strip_prefix("@="))
        .map(|value| value.replace("@S", "/").replace("@A", "@"))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn frame(bodies: &[&str]) -> Message {
        Message::binary(bodies.iter().flat_map(|body| packet(body).into_data().to_vec()).collect::<Vec<_>>())
    }

    #[test]
    fn reads_chat_from_packets_sharing_a_frame() {
        let read = read_frame(&frame(&[
            "type@=loginres/userid@=1/",
            "type@=dgb/gfid@=1/",
            "type@=chatmsg/rid@=1/nn@=观众/txt@=比分 2@S1 @A主播/",
        ]))
        .unwrap();
        let chat = ChatMessage { text: "比分 2/1 @主播".into(), automatic: false, ..Default::default() };
        assert_eq!(read, [Incoming::Connected, Incoming::Chat(chat)]);
    }

    #[test]
    fn rejects_truncated_packets_without_panicking() {
        let whole = packet("type@=chatmsg/txt@=好/").into_data();
        for bytes in [whole[..3].to_vec(), whole[..10].to_vec(), vec![0; 12], vec![0xff; 12]] {
            assert!(read_frame(&Message::binary(bytes)).is_err());
        }
    }
}
