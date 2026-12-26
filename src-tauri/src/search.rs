use reqwest::Client;
use serde::Serialize;
use serde_json::Value;
use std::collections::HashSet;
use std::sync::{Mutex, OnceLock};
use std::time::Duration;
use url::Url;

const USER_AGENT: &str = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36";

static SEARCH_CLIENT: OnceLock<Client> = OnceLock::new();
static BILI_BUVID3: OnceLock<Mutex<Option<String>>> = OnceLock::new();

#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct AnchorSearchHit {
    pub id: String,
    pub source: String,
    pub name: String,
    pub platform: String,
    pub platform_label: String,
    pub category: String,
    pub avatar_url: String,
    pub live: bool,
}

fn client() -> Result<&'static Client, String> {
    if let Some(existing) = SEARCH_CLIENT.get() {
        return Ok(existing);
    }
    let created = Client::builder()
        .user_agent(USER_AGENT)
        .timeout(Duration::from_secs(8))
        .build()
        .map_err(|error| format!("无法初始化搜索客户端：{error}"))?;
    let _ = SEARCH_CLIENT.set(created);
    Ok(SEARCH_CLIENT.get().expect("search client initialized"))
}

pub async fn search_anchors(query: &str) -> Result<Vec<AnchorSearchHit>, String> {
    let trimmed = query.trim();
    if trimmed.is_empty() {
        return Ok(Vec::new());
    }
    let http = client()?;
    let q_huya = trimmed.to_string();
    let q_bili = trimmed.to_string();
    let q_douyu = trimmed.to_string();
    let huya_task = tauri::async_runtime::spawn(async move { search_huya(http, &q_huya).await });
    let bili_task = tauri::async_runtime::spawn(async move { search_bilibili(http, &q_bili).await });
    let douyu_task = tauri::async_runtime::spawn(async move { search_douyu(http, &q_douyu).await });
    let huya = huya_task.await.unwrap_or_default();
    let bili = bili_task.await.unwrap_or_default();
    let douyu = douyu_task.await.unwrap_or_default();
    let mut combined = Vec::with_capacity(huya.len() + bili.len() + douyu.len());
    combined.extend(huya);
    combined.extend(bili);
    combined.extend(douyu);

    let mut seen = HashSet::new();
    combined.retain(|hit| seen.insert(hit.id.clone()));
    combined.sort_by_key(|hit| !hit.live);
    Ok(combined)
}

async fn search_huya(http: &Client, query: &str) -> Vec<AnchorSearchHit> {
    let Ok(mut url) = Url::parse("https://search.cdn.huya.com/") else {
        return Vec::new();
    };
    url.query_pairs_mut()
        .append_pair("m", "Search")
        .append_pair("do", "getSearchContent")
        .append_pair("q", query)
        .append_pair("v", "4")
        .append_pair("typ", "-5")
        .append_pair("livestate", "0")
        .append_pair("rows", "8")
        .append_pair("start", "0");
    let Ok(response) = http.get(url).send().await else {
        return Vec::new();
    };
    let Ok(json) = response.json::<Value>().await else {
        return Vec::new();
    };
    parse_huya_hits(&json)
}

async fn search_douyu(http: &Client, query: &str) -> Vec<AnchorSearchHit> {
    let Ok(mut url) = Url::parse("https://www.douyu.com/japi/search/api/searchAnchor") else {
        return Vec::new();
    };
    url.query_pairs_mut()
        .append_pair("kw", query)
        .append_pair("page", "1")
        .append_pair("pageSize", "8")
        .append_pair("filterType", "0");
    let Ok(response) = http
        .get(url)
        .header("Referer", "https://www.douyu.com/")
        .send()
        .await
    else {
        return Vec::new();
    };
    let Ok(json) = response.json::<Value>().await else {
        return Vec::new();
    };
    parse_douyu_hits(&json)
}

async fn search_bilibili(http: &Client, query: &str) -> Vec<AnchorSearchHit> {
    let Ok(mut url) = Url::parse("https://api.bilibili.com/x/web-interface/search/type") else {
        return Vec::new();
    };
    url.query_pairs_mut()
        .append_pair("search_type", "live_user")
        .append_pair("keyword", query)
        .append_pair("page", "1");

    let cached = BILI_BUVID3
        .get_or_init(|| Mutex::new(None))
        .lock()
        .ok()
        .and_then(|guard| guard.clone());
    let buvid3 = match cached {
        Some(value) => value,
        None => {
            let fetched = fetch_bili_buvid3(http).await.unwrap_or_default();
            if !fetched.is_empty() {
                if let Ok(mut guard) = BILI_BUVID3.get_or_init(|| Mutex::new(None)).lock() {
                    *guard = Some(fetched.clone());
                }
            }
            fetched
        }
    };

    let mut req = http
        .get(url)
        .header("Referer", "https://search.bilibili.com/");
    if !buvid3.is_empty() {
        req = req.header("Cookie", format!("buvid3={buvid3}"));
    }
    let Ok(response) = req.send().await else {
        return Vec::new();
    };
    let Ok(json) = response.json::<Value>().await else {
        return Vec::new();
    };
    parse_bilibili_hits(&json)
}

async fn fetch_bili_buvid3(http: &Client) -> Option<String> {
    let response = http
        .get("https://api.bilibili.com/x/frontend/finger/spi")
        .send()
        .await
        .ok()?;
    let json = response.json::<Value>().await.ok()?;
    json.pointer("/data/b_3")
        .and_then(Value::as_str)
        .map(str::to_string)
}

fn parse_huya_hits(json: &Value) -> Vec<AnchorSearchHit> {
    let Some(docs) = json.pointer("/response/1/docs").and_then(Value::as_array) else {
        return Vec::new();
    };
    docs.iter()
        .filter_map(|doc| {
            let room_id = value_as_string(doc.get("room_id")?);
            let name = strip_html_tags(&value_as_string(doc.get("game_nick")?));
            if room_id.is_empty() || room_id == "0" || name.is_empty() {
                return None;
            }
            let live = doc
                .get("gameLiveOn")
                .and_then(|v| v.as_bool().or_else(|| Some(value_as_string(v) == "1")))
                .unwrap_or(false);
            let category = doc
                .get("game_name")
                .map(value_as_string)
                .map(|s| strip_html_tags(&s))
                .unwrap_or_default();
            let avatar_url = doc
                .get("game_avatarUrl180")
                .or_else(|| doc.get("game_avatarUrl52"))
                .map(value_as_string)
                .map(|s| normalize_image_url(&s))
                .unwrap_or_default();
            let source = format!("https://www.huya.com/{room_id}");
            Some(AnchorSearchHit {
                id: format!("huya:{room_id}"),
                source,
                name,
                platform: "huya".to_string(),
                platform_label: "虎牙".to_string(),
                category,
                avatar_url,
                live,
            })
        })
        .collect()
}

fn parse_douyu_hits(json: &Value) -> Vec<AnchorSearchHit> {
    let Some(rows) = json.pointer("/data/relateAnchor").and_then(Value::as_array) else {
        return Vec::new();
    };
    rows.iter()
        .filter_map(|row| {
            let rid = value_as_string(row.get("rid")?);
            let name = strip_html_tags(&value_as_string(row.get("nickName")?));
            if rid.is_empty() || rid == "0" || name.is_empty() {
                return None;
            }
            let live = row
                .get("isLive")
                .map(|v| v.as_bool() == Some(true) || value_as_string(v) == "1")
                .unwrap_or(false);
            let category = row
                .get("cateName")
                .map(value_as_string)
                .map(|s| strip_html_tags(&s))
                .unwrap_or_default();
            let avatar_url = row
                .get("avatar")
                .map(value_as_string)
                .map(|s| normalize_image_url(&s))
                .unwrap_or_default();
            let source = format!("https://www.douyu.com/{rid}");
            Some(AnchorSearchHit {
                id: format!("douyu:{rid}"),
                source,
                name,
                platform: "douyu".to_string(),
                platform_label: "斗鱼".to_string(),
                category,
                avatar_url,
                live,
            })
        })
        .collect()
}

fn parse_bilibili_hits(json: &Value) -> Vec<AnchorSearchHit> {
    let Some(rows) = json.pointer("/data/result").and_then(Value::as_array) else {
        return Vec::new();
    };
    rows.iter()
        .take(8)
        .filter_map(|row| {
            let room_id = value_as_string(row.get("roomid")?);
            let name = strip_html_tags(&value_as_string(row.get("uname")?));
            if room_id.is_empty() || room_id == "0" || name.is_empty() {
                return None;
            }
            let live = row
                .get("is_live")
                .and_then(Value::as_bool)
                .unwrap_or_else(|| row.get("live_status").map(value_as_string).as_deref() == Some("1"));
            let category = row
                .get("cate_name")
                .map(value_as_string)
                .map(|s| strip_html_tags(&s))
                .unwrap_or_default();
            let avatar_url = row
                .get("uface")
                .map(value_as_string)
                .map(|s| normalize_image_url(&s))
                .unwrap_or_default();
            let source = format!("https://live.bilibili.com/{room_id}");
            Some(AnchorSearchHit {
                id: format!("bilibili:{room_id}"),
                source,
                name,
                platform: "bilibili".to_string(),
                platform_label: "Bilibili".to_string(),
                category,
                avatar_url,
                live,
            })
        })
        .collect()
}

fn value_as_string(value: &Value) -> String {
    match value {
        Value::String(s) => s.clone(),
        Value::Number(n) => n.to_string(),
        _ => String::new(),
    }
}

fn normalize_image_url(raw: &str) -> String {
    let trimmed = raw.trim();
    if let Some(rest) = trimmed.strip_prefix("//") {
        format!("https://{rest}")
    } else if let Some(rest) = trimmed.strip_prefix("http://") {
        format!("https://{rest}")
    } else if trimmed.starts_with("https://") {
        trimmed.to_string()
    } else {
        String::new()
    }
}

fn strip_html_tags(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    let mut in_tag = false;
    for ch in input.chars() {
        match ch {
            '<' => in_tag = true,
            '>' => in_tag = false,
            _ if !in_tag => out.push(ch),
            _ => {}
        }
    }
    out.trim().to_string()
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn strips_bilibili_highlight_tags_and_normalizes_avatar() {
        let payload = json!({
            "data": {
                "result": [{
                    "roomid": 5472071,
                    "uname": "<em class=\"keyword\">英雄联盟</em>官方",
                    "cate_name": "英雄联盟",
                    "is_live": true,
                    "uface": "//i1.hdslb.com/bfs/face/example.jpg"
                }]
            }
        });
        let hits = parse_bilibili_hits(&payload);
        assert_eq!(hits.len(), 1);
        assert_eq!(hits[0].name, "英雄联盟官方");
        assert_eq!(hits[0].avatar_url, "https://i1.hdslb.com/bfs/face/example.jpg");
        assert!(hits[0].live);
        assert_eq!(hits[0].source, "https://live.bilibili.com/5472071");
    }

    #[test]
    fn parses_huya_and_douyu_hits() {
        let huya = parse_huya_hits(&json!({
            "response": { "1": { "docs": [{
                "room_id": 660000,
                "game_nick": "虎牙赛事",
                "game_name": "英雄联盟",
                "gameLiveOn": true,
                "game_avatarUrl180": "http://huyaimg.msstatic.com/a.jpg"
            }]}}
        }));
        assert_eq!(huya.len(), 1);
        assert_eq!(huya[0].source, "https://www.huya.com/660000");
        assert_eq!(huya[0].avatar_url, "https://huyaimg.msstatic.com/a.jpg");

        let douyu = parse_douyu_hits(&json!({
            "data": { "relateAnchor": [{
                "rid": 252140,
                "nickName": "doinb",
                "cateName": "英雄联盟",
                "isLive": 1,
                "avatar": "https://apic.douyucdn.cn/a.jpg"
            }]}
        }));
        assert_eq!(douyu.len(), 1);
        assert_eq!(douyu[0].source, "https://www.douyu.com/252140");
        assert!(douyu[0].live);
    }
}
