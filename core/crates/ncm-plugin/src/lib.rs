//! 音源插件宿主：QuickJS 沙箱、LX 兼容层和 `ScriptProvider`。
//!
//! `Core::open` 装配 `PluginHost`，默认不扫描。用户可在设置 → 插件与音源启用。
//! 宿主按插件 ID 路由，提供网络传输实现和 [`FileStorage`] 的数据目录。
//!
//! # 三层结构
//!
//! | 模块 | 职责 |
//! |---|---|
//! | [`manifest`] | 插件清单(`manifest.json`)的纯数据形态与校验(可读错误, 不 panic) |
//! | [`policy`] | 出站域名白名单: 把 `permissions.requestDomains` 变成真判据(越界请求发不出去) |
//! | [`sandbox`] | QuickJS 实例、`lx.*` 注入、单次调用的时间/内存/请求预算 |
//! | [`transport`] / [`storage`] | 宿主注入面: 受控出站 + 命名空间隔离存储(内存/落盘两实现) |
//! | [`worker`] | `ScriptProvider`: 专属线程 + 异步 `Provider` 方法桥接 |
//! | [`convert`] | 脚本 JSON -> `ncm-domain` DTO(纯函数) |
//! | [`error`] | `PluginError` -> `ProviderError{kind,retryable,detail}` 映射 |
//!
//! # 最小用例
//!
//! ```no_run
//! use std::sync::Arc;
//! use ncm_plugin::{MemoryStorage, MockTransport, PluginSpec, ScriptProvider};
//! use ncm_provider::Provider;
//!
//! let transport = Arc::new(MockTransport::new());
//! let storage = Arc::new(MemoryStorage::new());
//! let provider = ScriptProvider::load(PluginSpec::new(
//!     "demo",
//!     "lx.on('musicUrl', async (source, info, type) => 'https://cdn.test/a.mp3')",
//!     transport,
//!     storage,
//! ))
//! .expect("load");
//! assert_eq!(provider.id(), "script");
//! ```

pub mod convert;
pub mod error;
pub mod manifest;
pub mod policy;
pub mod sandbox;
pub mod storage;
pub mod transport;
pub mod worker;

pub use error::{PluginError, PluginErrorKind};
pub use manifest::{
    check_api_version, ManifestError, Permissions, PluginManifest, HOST_API_VERSION, KNOWN_EVENTS,
    LEGACY_API_VERSION, MANIFEST_FILE, SUPPORTED_API_MAX, SUPPORTED_API_MIN,
};
pub use policy::{DomainPolicy, GuardedTransport};
pub use sandbox::{SandboxConfig, ScriptEngine};
pub use storage::{FileStorage, MemoryStorage, Storage};
pub use transport::{
    MockTransport, Transport, TransportError, TransportRequest, TransportResponse,
};
pub use worker::{PluginSpec, ScriptProvider};
