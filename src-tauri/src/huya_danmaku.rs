//! 匿名接收虎牙直播间弹幕：按主播 ID 订阅推送分组，数据用 Tars 编码。

use tokio_tungstenite::tungstenite::Message;

use crate::danmaku::ChatMessage;
use crate::danmaku_socket::{Incoming, Session};
use crate::huya_wup::{TarsReader, TarsWriter};

const SERVER: &str = "wss://cdnws.api.huya.com/";
const CMD_PUSH: i64 = 7;
const CMD_REGISTER_GROUP: i64 = 16;
const CMD_REGISTER_GROUP_REPLY: i64 = 17;
const CMD_HEARTBEAT: i64 = 20;
const CMD_PUSH_GROUP: i64 = 22;
/// 观众发言。
const URI_CHAT: i64 = 1400;

pub fn session(presenter_uid: u64) -> Session {
    let mut request = TarsWriter::default();
    request.write_list(0, 2, |list| {
        list.write_string(&format!("live:{presenter_uid}"), 0);
        list.write_string(&format!("chat:{presenter_uid}"), 0);
    });
    request.write_string("", 1);
    Session {
        url: SERVER.to_string(),
        hello: vec![command(CMD_REGISTER_GROUP, &request.bytes)],
        heartbeat: command(CMD_HEARTBEAT, &[]),
        decode: read_frame,
    }
}

fn command(kind: i64, data: &[u8]) -> Message {
    let mut writer = TarsWriter::default();
    writer.write_integer(kind, 0);
    writer.write_bytes(data, 1);
    Message::binary(writer.bytes)
}

fn read_frame(message: &Message) -> Result<Vec<Incoming>, String> {
    let Message::Binary(bytes) = message else { return Ok(Vec::new()) };
    let mut reader = TarsReader::new(bytes);
    let kind = reader.read_integer(0)?.unwrap_or_default();
    let data = reader.read_bytes(1)?.unwrap_or_default();
    let mut data = TarsReader::new(data);
    let mut incoming = Vec::new();
    match kind {
        CMD_REGISTER_GROUP_REPLY => match data.read_integer(0)?.unwrap_or_default() {
            0 => incoming.push(Incoming::Connected),
            code => return Err(format!("虎牙弹幕订阅未通过（状态 {code}）")),
        },
        CMD_PUSH => {
            let uri = data.read_integer(1)?.unwrap_or_default();
            if let Some(body) = data.read_bytes(2)? {
                push_chat(uri, body, &mut incoming);
            }
        }
        CMD_PUSH_GROUP => {
            for _ in 0..data.read_list_len(1)?.unwrap_or_default() {
                data.read_struct_begin(0)?;
                let uri = data.read_integer(0)?.unwrap_or_default();
                if let Some(body) = data.read_bytes(1)? {
                    push_chat(uri, body, &mut incoming);
                }
                data.finish_struct()?;
            }
        }
        _ => {}
    }
    Ok(incoming)
}

/// 单条内容解不开就跳过，不因此断开连接。
fn push_chat(uri: i64, body: &[u8], incoming: &mut Vec<Incoming>) {
    if uri != URI_CHAT {
        return;
    }
    if let Ok(Some(content)) = TarsReader::new(body).read_string(3) {
        // 抽奖口令由平台以“系统消息”代发，发送者 ID 是 0。
        let automatic = sender(body) == Some(0);
        incoming.push(Incoming::Chat(ChatMessage { text: strip_emotes(&content), automatic, ..Default::default() }));
    }
}

fn sender(body: &[u8]) -> Option<i64> {
    let mut reader = TarsReader::new(body);
    reader.read_struct_begin(0).ok()?;
    reader.read_integer(0).ok()?
}

/// 虎牙表情写作 `/{` 加两个字符，不是观众打的字。
fn strip_emotes(text: &str) -> String {
    let mut parts = text.split("/{");
    let mut kept = parts.next().unwrap_or_default().to_string();
    for part in parts {
        kept.extend(part.chars().skip(2));
    }
    kept
}

#[cfg(test)]
mod tests {
    use super::*;

    fn chat(text: &str) -> Vec<u8> {
        let mut body = TarsWriter::default();
        body.write_struct(0, |user| user.write_integer(42, 0));
        body.write_string(text, 3);
        body.bytes
    }

    fn texts(message: Message) -> Vec<String> {
        read_frame(&message)
            .unwrap()
            .into_iter()
            .map(|item| match item {
                Incoming::Chat(chat) => chat.text,
                other => panic!("{other:?}"),
            })
            .collect()
    }

    #[test]
    fn reads_single_and_grouped_pushes() {
        let mut single = TarsWriter::default();
        single.write_integer(5, 0);
        single.write_integer(URI_CHAT, 1);
        single.write_bytes(&chat("你好/{dx"), 2);
        assert_eq!(texts(command(CMD_PUSH, &single.bytes)), ["你好"]);

        let mut group = TarsWriter::default();
        group.write_string("chat:1", 0);
        group.write_list(1, 3, |list| {
            for (uri, text) in [(URI_CHAT, "一"), (6501, "礼物"), (URI_CHAT, "二")] {
                list.write_struct(0, |item| {
                    item.write_integer(uri, 0);
                    item.write_bytes(&chat(text), 1);
                    item.write_integer(9, 2);
                });
            }
        });
        assert_eq!(texts(command(CMD_PUSH_GROUP, &group.bytes)), ["一", "二"]);
    }

    #[test]
    fn marks_messages_the_platform_sends_for_a_lottery() {
        for (uid, automatic) in [(0, true), (42, false)] {
            let mut body = TarsWriter::default();
            body.write_struct(0, |user| user.write_integer(uid, 0));
            body.write_string("我抽到了顺利签", 3);
            let mut incoming = Vec::new();
            push_chat(URI_CHAT, &body.bytes, &mut incoming);
            assert_eq!(incoming, [Incoming::Chat(ChatMessage { text: "我抽到了顺利签".into(), automatic, ..Default::default() })]);
        }
    }

    #[test]
    fn reports_the_subscription_result() {
        let reply = |code| {
            let mut data = TarsWriter::default();
            data.write_integer(code, 0);
            read_frame(&command(CMD_REGISTER_GROUP_REPLY, &data.bytes))
        };
        assert_eq!(reply(0).unwrap(), [Incoming::Connected]);
        assert!(reply(1).is_err());
        assert!(read_frame(&Message::binary(vec![0xff])).is_err());
    }
}
