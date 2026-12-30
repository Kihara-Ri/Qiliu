//! 把连续的弹幕整理成一份能读的短记录：去掉噪声，合并重复内容，只留最近几分钟。
//! 与平台无关，只在内存里保存。

use std::collections::{BTreeMap, VecDeque};
use std::time::{Duration, Instant};

const WINDOW: Duration = Duration::from_secs(180);
/// 同一内容在这段时间内合并成一条，之后再出现就另起一条，保证时间分组准确。
const MERGE_SPAN: Duration = Duration::from_secs(60);
/// 每一小段结束时定下留哪几条，之后不再变，读的时候列表就不会来回跳。
const SLICE: Duration = Duration::from_secs(20);
const LINES_PER_SLICE: usize = 4;
/// 极端刷屏时，一小段内最多比较这么多种不同的话。
const MAX_CANDIDATES: usize = 500;
/// 记住的表情图上限；一个直播间常用的远少于这个数。
const MAX_EMOTES: usize = 500;

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ChatMessage {
    pub text: String,
    /// 平台标明的表情贴图、抽奖口令等，不是观众打的字。
    pub automatic: bool,
    /// 正文里的表情代码（如“[dog]”）对应的图片地址。
    pub emotes: BTreeMap<String, String>,
}

#[derive(Debug, Clone)]
pub struct Line {
    pub id: u64,
    pub text: String,
    pub count: u32,
    pub first_seen: Instant,
    key: String,
}

impl Line {
    /// 重复多的和说得具体的优先。
    fn weight(&self) -> f32 {
        let length = self.key.chars().count().min(20) as f32;
        let question = self.text.contains(['?', '？']) && length >= 4.0;
        (self.count as f32).ln() * 2.0 + length / 10.0 + if question { 0.5 } else { 0.0 }
    }

    /// 两条只是同一句短口号的变体，例如“牛逼”和“太牛逼了”。
    fn echoes(&self, other: &Line) -> bool {
        let (short, long) = if self.key.len() < other.key.len() { (self, other) } else { (other, self) };
        short.key.chars().count() >= 2 && long.key.chars().count() <= 8 && long.key.contains(&short.key)
    }
}

#[derive(Default)]
pub struct Digest {
    /// 已经定下来的行，按时间排列。
    settled: VecDeque<Line>,
    /// 当前这一小段里出现过的所有不同的话。
    current: Vec<Line>,
    slice_start: Option<Instant>,
    next_id: u64,
    /// 正在进行的抽奖口令。
    muted: Option<String>,
    emotes: BTreeMap<String, String>,
}

impl Digest {
    /// 抽奖口令往往在刷屏之后才查得到，所以连已经记下的一起去掉。`None` 表示抽奖结束。
    pub fn mute(&mut self, password: Option<&str>) {
        self.muted = password.map(merge_key).filter(|key| !key.is_empty());
        if let Some(muted) = &self.muted {
            self.settled.retain(|line| &line.key != muted);
            self.current.retain(|line| &line.key != muted);
        }
    }

    /// 返回 `false` 表示这条被当作噪声丢弃。
    pub fn push(&mut self, message: &ChatMessage, now: Instant) -> bool {
        self.settle(now);
        let key = merge_key(&message.text);
        if key.is_empty() || message.automatic || self.muted.as_ref() == Some(&key) {
            return false;
        }
        for (code, url) in &message.emotes {
            if self.emotes.len() < MAX_EMOTES {
                self.emotes.insert(code.clone(), url.clone());
            }
        }
        let existing = self
            .settled
            .iter_mut()
            .rev()
            .take_while(|line| now.duration_since(line.first_seen) < MERGE_SPAN)
            .chain(self.current.iter_mut())
            .find(|line| line.key == key);
        if let Some(line) = existing {
            line.count += 1;
            return true;
        }
        self.slice_start.get_or_insert(now);
        if self.current.len() < MAX_CANDIDATES {
            self.current.push(Line {
                id: self.next_id,
                text: message.text.trim().to_string(),
                count: 1,
                first_seen: now,
                key,
            });
            self.next_id += 1;
        }
        true
    }

    /// 这段文字里能换成图片的表情代码。
    pub fn emotes_in<'a>(&'a self, text: &'a str) -> impl Iterator<Item = (&'a String, &'a String)> + 'a {
        self.emotes.iter().filter(move |(code, _)| text.contains(code.as_str()))
    }

    pub fn lines(&mut self, now: Instant) -> Vec<&Line> {
        self.settle(now);
        let latest = self.pick();
        self.settled.iter().chain(latest.into_iter().map(|index| &self.current[index])).collect()
    }

    /// 当前这一小段里值得留下的几条，返回按时间排列的下标。人少时全部留下。
    fn pick(&self) -> Vec<usize> {
        let mut order: Vec<_> = (0..self.current.len()).collect();
        if order.len() <= LINES_PER_SLICE {
            return order;
        }
        order.sort_by(|&a, &b| self.current[b].weight().total_cmp(&self.current[a].weight()));
        let mut picked: Vec<usize> = Vec::new();
        for index in order {
            let line = &self.current[index];
            let repeated = picked.iter().any(|&other| self.current[other].echoes(line))
                || self
                    .settled
                    .iter()
                    .rev()
                    .take_while(|other| line.first_seen.duration_since(other.first_seen) < MERGE_SPAN)
                    .any(|other| other.echoes(line));
            if !repeated {
                picked.push(index);
            }
            if picked.len() == LINES_PER_SLICE {
                break;
            }
        }
        picked.sort_unstable();
        picked
    }

    fn settle(&mut self, now: Instant) {
        if self.slice_start.is_some_and(|start| now.duration_since(start) >= SLICE) {
            let picked = self.pick();
            let mut index = 0;
            self.current.retain(|_| {
                index += 1;
                picked.contains(&(index - 1))
            });
            self.settled.extend(self.current.drain(..));
            self.slice_start = None;
        }
        while self.settled.front().is_some_and(|line| now.duration_since(line.first_seen) >= WINDOW) {
            self.settled.pop_front();
        }
    }
}

/// 用来判断两条弹幕是不是同一句话。空字符串表示没有可读内容。
fn merge_key(text: &str) -> String {
    let mut kept = Vec::new();
    let mut question = false;
    let mut rest = text;
    while let Some(ch) = rest.chars().next() {
        // “[赞]”“[某某表情包_开心]”这类表情代码；其他较长的方括号内容当作正文。
        if ch == '[' {
            if let Some(end) = rest.find(']') {
                let name = &rest[1..end];
                if name.contains('_') || name.chars().count() <= 12 {
                    rest = &rest[end + 1..];
                    continue;
                }
            }
        }
        rest = &rest[ch.len_utf8()..];
        let ch = match ch {
            '\u{ff01}'..='\u{ff5e}' => char::from_u32(ch as u32 - 0xfee0).unwrap_or(ch),
            _ => ch,
        };
        question |= ch == '?';
        if ch.is_alphanumeric() {
            kept.extend(ch.to_lowercase());
        }
    }
    if kept.is_empty() {
        // 一串问号也是观众的反应，保留；其他纯标点和 emoji 丢弃。
        return if question { "?".to_string() } else { String::new() };
    }
    let unit = (1..=kept.len() / 2)
        .find(|&size| {
            kept.len() % size == 0 && kept.iter().zip(&kept[size..]).all(|(a, b)| a == b)
        })
        .unwrap_or(kept.len());
    kept.truncate(unit);
    kept.into_iter().collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn say(text: &str) -> ChatMessage {
        ChatMessage { text: text.to_string(), ..Default::default() }
    }

    fn after(start: Instant, seconds: u64) -> Instant {
        start + Duration::from_secs(seconds)
    }

    fn shown(digest: &mut Digest, now: Instant) -> Vec<(String, u32)> {
        digest.lines(now).into_iter().map(|line| (line.text.clone(), line.count)).collect()
    }

    fn texts(digest: &mut Digest, now: Instant) -> Vec<String> {
        digest.lines(now).into_iter().map(|line| line.text.clone()).collect()
    }

    #[test]
    fn merges_spam_written_in_different_ways() {
        let now = Instant::now();
        let mut digest = Digest::default();
        for text in ["666", "66666", "６６６", "加油", "加油加油！", "加油 [赞]", "有声音了", "有声音了！！"] {
            assert!(digest.push(&say(text), now));
        }
        assert_eq!(shown(&mut digest, now), [("666".into(), 3), ("加油".into(), 3), ("有声音了".into(), 2)]);
    }

    #[test]
    fn keeps_distinct_sentences_apart() {
        let now = Instant::now();
        let mut digest = Digest::default();
        for text in ["比分 2:1", "比分 1:2", "[这是一段放在方括号里的完整说明文字]"] {
            digest.push(&say(text), now);
        }
        assert_eq!(digest.lines(now).len(), 3);
    }

    #[test]
    fn remembers_the_pictures_behind_emote_codes() {
        let now = Instant::now();
        let mut digest = Digest::default();
        let emotes = BTreeMap::from([("[dog]".to_string(), "https://i0.hdslb.com/dog.png".to_string())]);
        digest.push(&ChatMessage { emotes, ..say("好耶[dog]") }, now);
        assert_eq!(digest.emotes_in("好耶[dog]").count(), 1);
        assert_eq!(digest.emotes_in("好耶").count(), 0);
    }

    #[test]
    fn drops_messages_without_readable_content() {
        let now = Instant::now();
        let mut digest = Digest::default();
        for text in ["", "  ", "[赞][赞]", "[2026某某音律联觉昔时我见_托腮微笑]", "。。。", "😂😂"] {
            assert!(!digest.push(&say(text), now), "{text}");
        }
        let lottery = ChatMessage { automatic: true, ..say("抽奖口令") };
        assert!(!digest.push(&lottery, now));
        assert!(digest.push(&say("？？？"), now));
    }

    #[test]
    fn removes_a_lottery_password_already_collected_until_the_lottery_ends() {
        let now = Instant::now();
        let mut digest = Digest::default();
        for text in ["好运来", "晚上好", "好运来！"] {
            digest.push(&say(text), now);
        }
        digest.mute(Some("好运来"));
        assert!(!digest.push(&say("好运来"), now));
        assert_eq!(texts(&mut digest, now), ["晚上好"]);
        digest.mute(None);
        assert!(digest.push(&say("好运来"), now));
    }

    #[test]
    fn a_quiet_room_is_shown_in_full_and_a_busy_one_is_trimmed() {
        let now = Instant::now();
        let mut digest = Digest::default();
        for text in ["好", "行"] {
            digest.push(&say(text), now);
        }
        assert_eq!(texts(&mut digest, now), ["好", "行"]);
        for text in ["牛逼", "牛逼", "牛逼", "太牛逼了", "刚才为什么突然没有声音了？", "左下角那颗电容鼓包了", "下一台修录音机", "啊", "哦"] {
            digest.push(&say(text), now);
        }
        assert_eq!(texts(&mut digest, now), ["牛逼", "刚才为什么突然没有声音了？", "左下角那颗电容鼓包了", "下一台修录音机"]);
    }

    #[test]
    fn settled_lines_never_change_places() {
        let start = Instant::now();
        let mut digest = Digest::default();
        for text in ["一一二", "二二三", "三三四", "四四五", "五五六七"] {
            digest.push(&say(text), start);
        }
        let before = texts(&mut digest, after(start, 20));
        assert_eq!(before.len(), LINES_PER_SLICE);
        // 没留下的那条后来又被人说起，只会作为新的一条出现在末尾。
        for text in ["一一二", "二二三", "三三四", "四四五", "五五六七", "五五六七"] {
            digest.push(&say(text), after(start, 21));
        }
        let later = texts(&mut digest, after(start, 45));
        assert_eq!(later[..LINES_PER_SLICE], before);
        assert_eq!(later.len(), LINES_PER_SLICE + 1);
    }

    #[test]
    fn starts_a_new_line_each_minute_and_forgets_after_the_window() {
        let start = Instant::now();
        let mut digest = Digest::default();
        for seconds in [0, 59, 61] {
            digest.push(&say("加油"), after(start, seconds));
        }
        assert_eq!(shown(&mut digest, after(start, 62)), [("加油".into(), 2), ("加油".into(), 1)]);
        assert_eq!(digest.lines(start + WINDOW).len(), 1);
        assert!(digest.lines(after(start, 241)).is_empty());
    }

    /// QILIU_DANMAKU_DUMP=目录 cargo test replays_a_recording -- --ignored --nocapture
    #[test]
    #[ignore = "replays recordings made by receives_live_rooms"]
    fn replays_a_recording() {
        let directory = std::env::var("QILIU_DANMAKU_DUMP").expect("QILIU_DANMAKU_DUMP");
        for entry in std::fs::read_dir(directory).unwrap() {
            let path = entry.unwrap().path();
            let start = Instant::now();
            let mut digest = Digest::default();
            let (mut next, mut raw, mut sizes) = (WINDOW, 0, Vec::new());
            let mut last = Vec::new();
            for record in std::fs::read_to_string(&path).unwrap().lines() {
                let record: serde_json::Value = serde_json::from_str(record).unwrap();
                let at = Duration::from_millis(record["ms"].as_u64().unwrap());
                while at >= next {
                    last = shown(&mut digest, start + next);
                    sizes.push((raw, last.len()));
                    (next, raw) = (next + WINDOW, 0);
                }
                raw += 1;
                let automatic = record["flags"].as_array().unwrap().iter().any(|flag| flag.as_i64() > Some(0));
                digest.push(&ChatMessage { automatic, ..say(record["text"].as_str().unwrap()) }, start + at);
            }
            println!("\n{}：每 3 分钟（原始, 显示）{sizes:?}", path.display());
            for (text, count) in last {
                println!("  {text} ×{count}");
            }
        }
    }
}
