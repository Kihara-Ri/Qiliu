//! 匿名接收 Twitch 频道聊天：网页端使用的 IRC over WebSocket，只读账号不需要登录。

use tokio_tungstenite::tungstenite::Message;

use crate::danmaku::ChatMessage;
use crate::danmaku_socket::{Incoming, Session};

const SERVER: &str = "wss://irc-ws.chat.twitch.tv:443";

/// `login` 已由 `TwitchClient::channel` 校验过，只含字母、数字和下划线。
pub fn session(login: &str) -> Session {
    Session {
        url: SERVER.to_string(),
        hello: ["CAP REQ :twitch.tv/tags twitch.tv/commands", "NICK justinfan12345", &format!("JOIN #{login}")]
            .map(|line| Message::text(line.to_string()))
            .to_vec(),
        heartbeat: Message::text("PING :qiliu"),
        decode: read_frame,
    }
}

fn read_frame(message: &Message) -> Result<Vec<Incoming>, String> {
    let Message::Text(text) = message else { return Ok(Vec::new()) };
    let mut incoming = Vec::new();
    for line in text.as_str().lines() {
        let (tags, line) = match line.strip_prefix('@').and_then(|line| line.split_once(' ')) {
            Some((tags, line)) => (tags, line),
            None => ("", line),
        };
        let line = match line.strip_prefix(':').and_then(|line| line.split_once(' ')) {
            Some((_, line)) => line,
            None => line,
        };
        let (command, rest) = line.split_once(' ').unwrap_or((line, ""));
        match command {
            "PING" => incoming.push(Incoming::Reply(Message::text(format!("PONG {rest}")))),
            // 进入频道后服务器会先发房间设置。
            "ROOMSTATE" => incoming.push(Incoming::Connected),
            "RECONNECT" => return Err("Twitch 聊天服务器要求重新连接".to_string()),
            "PRIVMSG" => {
                if let Some((_, said)) = rest.split_once(" :") {
                    incoming.push(Incoming::Chat(chat(tags, said)));
                }
            }
            _ => {}
        }
    }
    Ok(incoming)
}

fn chat(tags: &str, said: &str) -> ChatMessage {
    // `/me` 发言包在 CTCP ACTION 里。
    let said = said.strip_prefix("\u{1}ACTION ").and_then(|said| said.strip_suffix('\u{1}')).unwrap_or(said);
    let typed = without_emotes(tags, said);
    ChatMessage {
        // `!` 开头的是给机器人的指令。
        automatic: typed.trim().is_empty() || said.starts_with('!'),
        text: said.to_string(),
        ..Default::default()
    }
}

/// `emotes` 标签按字符位置标出官方表情：`id:起-止,起-止/id:起-止`。
fn without_emotes(tags: &str, said: &str) -> String {
    let ranges: Vec<(usize, usize)> = tags
        .split(';')
        .find_map(|tag| tag.strip_prefix("emotes="))
        .unwrap_or_default()
        .split(['/', ','])
        .filter_map(|part| {
            let (from, to) = part.rsplit(':').next()?.split_once('-')?;
            Some((from.parse().ok()?, to.parse().ok()?))
        })
        .collect();
    said.chars()
        .enumerate()
        .filter(|(index, _)| !ranges.iter().any(|&(from, to)| (from..=to).contains(index)))
        .map(|(_, ch)| ch)
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn said(line: &str) -> ChatMessage {
        match read_frame(&Message::text(line.to_string())).unwrap().remove(0) {
            Incoming::Chat(chat) => chat,
            other => panic!("{other:?}"),
        }
    }

    #[test]
    fn reads_chat_and_marks_emotes_and_commands_as_automatic() {
        let line = |tags: &str, text: &str| format!("@{tags} :a!a@a.tmi.twitch.tv PRIVMSG #abc :{text}\r\n");
        assert_eq!(said(&line("emotes=", "nice : one")), ChatMessage { text: "nice : one".into(), automatic: false, ..Default::default() });
        assert!(said(&line("emotes=25:0-4,6-10", "Kappa Kappa")).automatic);
        assert!(!said(&line("emotes=25:0-4", "Kappa what")).automatic);
        assert!(said(&line("emotes=", "!uptime")).automatic);
        assert_eq!(said(&line("emotes=", "\u{1}ACTION waves\u{1}")).text, "waves");
    }

    #[test]
    fn answers_pings_and_notices_joining() {
        let read = read_frame(&Message::text("PING :tmi.twitch.tv\r\n@room-id=1 :tmi.twitch.tv ROOMSTATE #abc\r\n")).unwrap();
        assert_eq!(read, [Incoming::Reply(Message::text("PONG :tmi.twitch.tv")), Incoming::Connected]);
        assert!(read_frame(&Message::text(":tmi.twitch.tv RECONNECT")).is_err());
    }
}
