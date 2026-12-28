//! CCTV web links are recognised only to explain why they cannot be played.
//!
//! The public web-player streams (CCTV-1 and CCTV-13) carry clear audio, but the
//! broadcaster scrambles the picture, so a standard decoder shows nothing usable.
//! The other channels have no public stream. Nothing is requested here.

const MESSAGE: &str = "央视官方直播的画面经过加密，无法播放；可在“电视”里搜索同名频道，试试其他线路";

pub struct CctvClient;

impl CctvClient {
    pub async fn is_live(&self, _source: &str) -> Result<bool, String> {
        Err(MESSAGE.into())
    }

    pub async fn resolve(
        &self,
        _source: &str,
        _line: usize,
        _quality: u32,
    ) -> Result<crate::stream::LiveStream, String> {
        Err(MESSAGE.into())
    }
}
