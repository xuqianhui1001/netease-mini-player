//! 缓存域: 只读响应缓存(端点白名单 + TTL)与「我喜欢的音乐」曲目层缓存.
//!
//! 本模块管理响应缓存，并为 `ncm-ffi` 和 `ncm-cli` 重导出 `media::audio_cache` 的音频缓存接口。

pub(crate) mod liked_cache;
pub(crate) mod read_cache;

pub use crate::media::audio_cache::*;
