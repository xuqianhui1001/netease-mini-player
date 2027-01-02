# ncm-plugin —— QuickJS 音源插件宿主

在设置 → 插件与音源管理插件。[宿主](../ncm-service/src/plugin/host.rs)默认关闭，打开总开关后才扫描目录。
插件通过 [FFI](../ncm-ffi/src/api/plugin.rs) 接入[设置页](../../../ui/lib/src/settings/settings_plugins_page.dart)。

实现分层:

| 文件 | 职责 |
|---|---|
| `src/sandbox.rs` | QuickJS `Runtime`/`Context`、`lx.*` 注入、单次调用预算(interrupt + 内存上限) |
| `src/prelude.js` | 注入给脚本的 JS 侧兼容层(`lx.on/request/storage/log/env/utils`、`setTimeout/clearTimeout`、`btoa/atob`、`request` 事件适配, promise -> job queue 泵) |
| `src/transport.rs` | 出站注入面 `Transport` / `TransportError`(带状态码与 `to_provider_error`) + 测试用 `MockTransport`(纯内存); 生产实现在 `ncm-service::plugins` |
| `src/storage.rs` | `Storage` + `MemoryStorage`(进程内) / `FileStorage`(每 namespace 一个 JSON, 0600, tmp+rename 原子替换) |
| `src/convert.rs` | 脚本 JSON -> `ncm-domain` 的 `StreamUrl` / `SearchPage`(纯函数) |
| `src/worker.rs` | `ScriptProvider`: 专属线程 + `oneshot` 桥接,实现既有 `ncm_provider::Provider` |
| `src/error.rs` | `PluginError` -> `ProviderError{kind,retryable,detail}` 映射 |
| `src/manifest.rs` | 插件清单(`manifest.json`)纯数据 + 校验(可读错误, 不 panic); 目录管理在 `ncm-service/src/plugin/manager.rs` |

---

## 1. 契约 v1

### 1.1 脚本形态

ES6+(QuickJS 支持 ES2020 大部分特性), 装载时同步求值; 脚本顶层**注册事件**, 不写返回值。

```js
lx.on('musicUrl', async (source, info, quality) => {
  const res = await lx.request({ url: 'https://example.test/url?id=' + info.id, method: 'POST' });
  const data = JSON.parse(res.body);
  if (!data.url) return null;           // null / 空 url = 取不到直链
  return { url: data.url, type: 'mp3', expireAt: Date.now() + 300000 };
});
```

### 1.2 事件(宿主 -> 脚本)

调用一律是**位置参数**, 返回值经纯 JSON 边界回宿主(不跨沙箱传宿主对象)。

#### `request` —— 上游 LX 单入口(**兼容层**, 切片 3)

真实 LX 社区脚本**只注册这一个事件**(`action ∈ {musicUrl, lyric, pic}`); 脚本没有注册
`musicUrl` 时, 宿主仍按契约 v1 发 `musicUrl(source, musicInfo, quality)`, prelude 负责翻成上游形状:

```js
lx.on('request', ({ source, action, info }) => Promise<string | {url,...}>)
// action = 'musicUrl'; info = { type: <音质代号>, musicInfo: {...} }
```

- `source`: 取脚本 `send('inited', {sources})` 声明里的 `wy`; 没有 `wy` 取第一个 key;
  两者都没有才回落 `wy`。这样多平台脚本的 `apis[source]` 能命中网易云分支。
- `info.musicInfo`: 与下面 `musicUrl` 的 `musicInfo` 同字段, 额外带 `source`。
- 返回值与 `musicUrl` 一致(字符串或对象), 同一条 `convert::stream_url` 收口。
- 两个事件都注册时**优先 `musicUrl`**(契约 v1 显式优先)。
- 只注册 `request` 同时算 `Capability::SongUrl` 与 `Capability::Lyric`(`worker::capabilities_for`),
  产品路由照常命中; 脚本对某个 action 驳回时按 `PluginError` 映射(`Script` -> `Internal`)由路由层回落内置。
- 适配做 `action = musicUrl` 与 `action = lyric`; `pic` 不在本 crate 能力面内(脚本 reject 即可)。

#### `musicUrl` —— 取直链

```js
lx.on('musicUrl', (source, musicInfo, quality) => string | {url,...} | null)
```

| 参数 | 类型 | 说明 |
|---|---|---|
| `source` | string | v1 传 `"script"`; `request` 事件适配路径已按 `inited.sources` 给真实代号(见上) |
| `musicInfo` | object | `{id, name, singer, albumName, albumId, interval, type, songmid?, hash?}` |
| `quality` | string | LX 代号, 见下「音质映射」 |

`musicInfo` 的真实度取决于上层有没有给上下文(切片 3 起可给):

- 宿主侧 `ncm_provider::SongUrlMeta`(`SongUrlRequest::with_meta`)承载 `name/singer/album_name/album_id/interval/song_mid`;
  `ncm-ffi::song_url(track_id, level, name, singer, album_name, interval)` 把它们透传进来,
  Dart 的三个取链点从 `SongDto` 直接带(预取/播放/下载)。
- 全空时**不带上下文**: `name/singer/albumName` 仍是空串、`interval` 是 0, 字段本身始终存在(脚本不必判空)。
- `interval` 是**秒**(`SongDto.durationMs / 1000`), 与 LX 脚本口径一致。
- `songmid`/`hash` 只在 `SongUrlMeta.song_mid` 有值时出现(网易云曲目一般没有; kw/kg/QQ 系的兼容键)。
- 内置 provider 不看这些字段(网易云接口只吃 trackId), 所以带上下文只影响插件链路。

返回值(三选一):

- `"https://..."`: 直链字符串;
- `{url, type?, br?, size?, expireAt?, md5?, actualLevel?, durationMs?, isTrial?}`:
  `expireAt` 大于 1e12 视为毫秒(脚本惯例 `Date.now()+n`),宿主折算成秒;
- `null` 或 `{url: null}` / 空串: 视为「拿不到直链」-> `ProviderErrorKind::NotFound`(不重试, 由上层换源)。

音质映射(与 Melodia `mapQualityToLx` 实测口径一致):

| `AudioLevel` | LX 代号 |
|---|---|
| `Hires` | `flac24bit` |
| `Lossless` | `flac` |
| `Exhigh` | `320k` |
| `Higher` / `Standard` | `128k` |

#### `lyric` —— 取歌词(宿主事件名; 上游经 `request` 翻译)

宿主侧调用 `ScriptProvider::lyric(track)` 时发 `lyric(source, musicInfo)`:

- 脚本注册了 `request` 时, prelude 翻成上游形状
  `{source, action: 'lyric', info: {type: 'lyric', musicInfo}}`(与 `musicUrl` 同一条通路,
  同一份预算/超时/`lx.request` 计数);
- 脚本直接注册 `lyric` 事件时按位置参数 `(source, musicInfo)` 调用, 返回同上;
- `musicInfo` 与 `musicUrl` 同字段(`{id, name, singer, albumName, albumId, interval}`);
  `lyric` 的 trait 只有 trackId, 无 Song 上下文, 所以 `name/singer/albumName` 是空串、`interval` 是 0,
  真实脚本几乎只读 `musicInfo.id`。

返回值(三种形态, 全部容错):

- `{lyric, tlyric?, rlyric?, lxlyric?}`: `lyric` 是原文 LRC, `tlyric` 是翻译
  (`rlyric/lxlyric` 本切片忽略); 空串/缺字段当"没有这段";
- 纯字符串: 当作原文 LRC(有的源只给这一段);
- `null` / 空对象 / 原文与翻译都没有: `PluginErrorKind::MissingHandler` 或
  `convert::lyric_unsupported()` ⇒ `ProviderErrorKind::Unsupported`(与内置 provider
  "不提供歌词"同义, 路由回落内置); 其它类型(`number/array`)是 `Protocol`。

#### `search` —— 搜索(**本宿主自定义形状**, 见 §5)

```js
lx.on('search', (query) => Song[] | {songs, total?, hasMore?})
```

`query = {keywords, limit, offset}`。
单曲字段宽松匹配(社区脚本常见写法):

| 目标字段 | 接受的来源键 |
|---|---|
| 名称 | `name` / `title` / `songname` / `songName` |
| id | `id` / `songId` / `song_id`(数字或数字字符串; 缺省 0) |
| 歌手 | `artists`(字符串数组或 `{name,id,avatarUrl}` 数组) / `singer` / `singerName` / `artist`(按 `/ 、 , &` 拆分) |
| 专辑 | `album`(对象或字符串) / `albumName` / `album_name`; 封面 `picUrl` |
| 时长 | `interval`(秒, LX 惯例) / `durationMs` / `duration`(毫秒) |

`total` 缺省 = 本次条目数; `hasMore` 缺省 = `offset + len < total`。

### 1.3 注入 API(宿主 -> 脚本可用面)

| API | 说明 |
|---|---|
| `lx.on(name, handler)` / `lx.off(name)` | 注册/注销事件, 返回 `lx` |
| `lx.EVENT_NAMES` | `{request, inited, musicUrl, search, updateAlert}`(字符串常量, 与 Melodia 的 `lx.EVENT_NAMES` 对齐) |
| `lx.send(name, data)` | 脚本向宿主上报；`inited.sources` 也用于设置页的平台列表 |
| `lx.log(...)` / `console.log/info/warn/error/debug` | 写宿主日志缓冲(`Provider::take_logs`) |
| `lx.request(args)` / `lx.request(url, options?, callback?)` | **唯一**出站通道; 两种签名见下 |
| `setTimeout(fn, ms, ...args)` / `clearTimeout(id)` | 宿主泵循环推进的定时器(精度 = 泵周期, **不建定时线程**); 一次调用结束即丢弃未到期任务 |
| `btoa(str)` / `atob(str)` | 全局 base64(latin1 口径, 与浏览器一致) |
| `lx.env` | `{platform, env}`: 桌面(Linux/Windows) `"desktop"`, Android `"mobile"`(宿主注 `__lxPlatform`) |
| `lx.utils.buffer` | `from / bufToString / toString / concat`, 纯 JS codec(utf-8 / hex / base64 / latin1, 返回 `Uint8Array`) |
| `lx.storage.get/set/remove/keys` | namespace 隔离的键值存储(值走 JSON) |
| `lx.utils.crypto.md5(str)` | 纯 JS 标准 MD5(测试向量 `abc -> 900150983cd24fb0d6963f7d28e17f72`) |
| `lx.utils.stringify(v)` | `JSON.stringify`, `undefined -> "null"` |

`lx.request(args)`:

```js
const res = await lx.request({
  url: 'https://...',                // 必填, 仅 http/https
  method: 'POST',                    // 可选, 默认 GET(大写)
  headers: { 'User-Agent': 'x' },    // 可选, 对象或 [name, value] 数组, 原样透传
  body: 'level=320k',                // 可选, 字符串; 对象/数组按 JSON 文本递交
});
// res = { status, statusCode, headers: [[k,v],...], body }
```

上游回调式(三参)也支持, 语义与 LX 对齐(response 的 `headers` 变成小写键普通对象, 且带最终 URL):

```js
lx.request('https://...', { method: 'POST', body: 'x' }, function (err, resp) {
  // err 非空 = 失败; resp = {statusCode, status, headers: {k: v}, headersArray: [[k,v]], body, url}
});
```

失败(非 http/https、超出次数/体积预算、transport 报错)在 JS 侧表现为**被 reject 的 Promise**
(`throw new Error(message)`), 脚本可以 try/catch 自行降级。

**沙箱里没有**: `require` / `module` / `process` / `fetch` / `XMLHttpRequest` / `Deno` / 文件系统 /
任意 socket / `setInterval`(`lx.utils.sleep` 会明确抛错)。这一点有专项用例断言。

定时器语义的边界: 只在**调用期**的泵间隙被推进; 装载期注册的定时器不会在装载中触发,
调用结束后残留任务随实例丢弃(不跨调用续跑, 也不会有后台线程在跑脚本)。

### 1.4 预算(默认值, `SandboxConfig`)

| 预算 | 默认 | 实现 |
|---|---|---|
| 单次调用硬超时 | **8 s** | QuickJS interrupt handler + 泵循环截止时间 |
| 内存上限 | **32 MB** | `JS_SetMemoryLimit`(QuickJS 自带分配器; 不开 rust-alloc) |
| JS 栈上限 | 512 KB | `JS_SetMaxStackSize` |
| 单次 `lx.request` 次数 | 8 | 宿主计数, 每次调用重置 |
| 单次响应体 | 4 MB | 与 Melodia `RESPONSE_LIMIT` 对齐 |
| 日志条数 | 200 | 超出丢弃 |
| `lx.storage.set` 单值 | 64 KB | 超出拒绝 |
| 插件装载(初始化) | 8 s | `ScriptProvider::load` 的 `recv_timeout`(对齐 Melodia `INIT_TIMEOUT_MS`) |

超时/内存超限都会**中断**执行, 不会把宿主卡死; 每次调用的计时/计数都是独立的。

### 1.5 错误映射(`PluginError` -> `ProviderError`)

| `PluginErrorKind` | `ProviderErrorKind` | retryable | 触发场景 |
|---|---|---|---|
| `Timeout` | `network` | ✅ | 死循环 / 超时 |
| `Memory` | `internal` | ❌ | 内存炸弹 / OOM |
| `Script` | `internal` | ❌ | 脚本抛错、promise reject、transport 报错/策略拒绝被脚本透传 |
| `Protocol` | `internal` | ❌ | 返回值形状不对 / promise 永不 settle |
| `MissingHandler` | `unsupported` | ❌ | 脚本没注册该事件 |
| `NoUrl` | `notFound` | ❌ | 脚本返回 null / 空 url |
| `Load` | `internal` | ❌ | 语法错误 / 初始化超时 / 线程起不来 |
| `Shutdown` | `internal` | ❌ | worker 线程已退出 |

`Display` 形状是 `[<kind>] <detail>`, 与 `ncm-provider` 既有约定一致(跨桥文本协议, 不要改格式)。

> **没有 `RequestDenied` / `Transport` 两个变体**(分类收敛口径): 策略拒绝(白名单/预算超出)与
transport 层失败在沙箱链路里都只把文案交给脚本, 脚本不捕获就成 `Script` -> `internal` + 不重试;
需要按状态码分档(`401/403 -> Forbidden`、`404 -> NotFound`)时由
`TransportError::to_provider_error()` 直接给 `ProviderError`, 不经过 `PluginError`。
> 理由与判据用例见 `src/error.rs` 模块头。

---

### 1.6 插件清单(`manifest.json`)与目录管理(切片 2 第二步)

清单由本 crate 的 [`manifest`](src/manifest.rs) 定义并校验(**纯数据, 无 I/O**):

```json
{
  "id": "demo",
  "name": "Demo 插件",
  "version": "1.0.0",
  "apiVersion": 1,
  "entry": "index.js",
  "permissions": { "lxEvents": ["musicUrl", "search"], "requestDomains": ["api.example.com"] }
}
```

| 字段 | 规则(违反 -> `ManifestError{field,reason}`, 绝不 panic) |
|---|---|
| `id` | `[a-z0-9][a-z0-9_-]{0,63}`, **必须等于目录名**(不收点号/斜杠/大写: 路径安全 + 大小写不敏感文件系统) |
| `name` | 非空、≤64 字符、无首尾空白/控制字符 |
| `version` | `主.次.修订`(可带 `-预发布`) |
| `apiVersion` | 可选整数; 缺失 = 契约 v1 老清单按 `1` 处理. 必须在宿主支持的 `1..=1` 内, 否则**装载前就拒**, 文案带区间 |
| `entry` | **单层文件名**, 以 `.js` 结尾, 不以点开头, 无分隔符/冒号 |
| `permissions.lxEvents` | 只能取 `KNOWN_EVENTS`(`request/inited/musicUrl/lyric/search`), 不重复, ≤8 个 |
| `permissions.requestDomains` | `host` 或 `*.host`, 不带 scheme/端口/路径, ≤16 个 |

版本协商与失败计数都在 `PluginManager` 之上: `PluginManifest::validate` 里先过
`check_api_version`(不兼容 ⇒ 该目录成为错误行, 原文含 `1..=1`, 不建沙箱不 panic);
装载期失败经 `PluginManager::record_load_failure` 计数(`plugins-state.json` 的 `failures.<id>`,
记录次数/最近原因/时间), 达 `MAX_CONSECUTIVE_FAILURES = 3` 时**同一份原子写**把
`enabled` 置 false 并写明 `disabledReason` / `disabledAtMs`; 装载成功一次即清零
(`record_load_success`, 无记录时不写盘); 用户手动 `enable` = 显式重置; `rescan` 不碰计数.
只数装载期失败, 不数单次取链失败(调用期错误已由 `ProviderError{kind,retryable}` 交上层决策).

目录管理在 `ncm-service::plugins::PluginManager`(`<root>/<plugin-id>/{manifest.json, <entry>}` 扫描;
启停落盘 `<root>/plugins-state.json` 0600 原子写; 每插件自己的 `<root>/<id>/data/` storage 目录 +
自己那份 `SandboxConfig` clone)。判据表见 `manager.rs` 头注释, 逐条用例见 `manager_tests.rs`。
**权限已强制**(不再是"声明性数据"): 插件装载时把宿主 transport 包进 `GuardedTransport`
(每插件一份 `DomainPolicy`), 未声明主机/白名单外的请求在发出去之前就被拒;
拒绝形态与两条消费路径见 `src/policy.rs` 的 `GuardedTransport` 文档。

---

## 2. 线程与生命周期

- `ScriptEngine` 是 **`!Send`**(rquickjs 未开 `parallel` feature), 只在一个线程里用;
- `ScriptProvider::load` 起一条专属线程持有 `ScriptEngine`, 外层只留 `mpsc::Sender`;
- 异步 `Provider` 方法经 `futures::channel::oneshot` 回传结果, 不阻塞调用方 executor(不引入 tokio);
- `Drop` 只发 `Shutdown`、**不 join**: 若有一次调用正在跑, join 会把析构阻塞到超时预算结束;
- 字段声明顺序是 `Context` 在 `Runtime` 之前 —— 反过来会在 `JS_FreeRuntime` 断言 `gc_obj_list` 非空并 SIGABRT。

---

## 3. 测试与实证

```bash
cargo test -p ncm-plugin --manifest-path core/Cargo.toml --offline
# 落盘 storage 的专项用例(tests/storage_file.rs): 命名空间隔离 / 原子替换 / 0600 /
# 坏 JSON 当空 / 沙箱 8 请求预算在落盘后端下仍生效
```

- `tests/sandbox.rs`(20 例): 事件分发、request 注入(method/headers/body 原样)、
  **LX `request` 事件适配 + 回调式 `lx.request` + `setTimeout` 泵**(切片 3)、transport 报错、
  **超时中断**、**内存上限**、storage 命名空间隔离与跨调用保持、请求次数/响应体/协议白名单预算、
  逃逸面(`require/process/fetch/XMLHttpRequest/Deno/module` 全 undefined)、MD5 向量、缺处理器、脚本抛错映射;
- `tests/provider.rs`(16 例): `songUrl`/`search`/`lyric` 走既有 `Provider`、能力声明由注册事件决定
  (含「只注册 `request` ⇒ SongUrl + Lyric」)、**歌词三形态**(对象 `{lyric,tlyric}` / 纯字符串 / 空 payload)
  与「发出的是 `action:'lyric'` 而不是 musicUrl」、不支持能力 -> `unsupported`、语法错误 -> `Load`、
  `null` 直链 -> `notFound`;
- **Android 设备侧冒烟**: `examples/android_smoke.rs`(独立二进制, 不起 App 不联网)—— 在模拟器/真机上跑一遍
  「装载 + `request` 适配 + 回调式 `lx.request` + `setTimeout` / 死循环 interrupt 超时 / 32MB 内存炸弹」,
  末行 `SMOKE_PASS`。构建/推送命令见私有仓的 Android 交叉编译审计记录 §3.5 与构建笔记(均已迁私有仓)。
- JS fixture 在 `tests/fixtures/`(music_url / search / storage / budget / escape / md5 / loop / memory_bomb /
  lx_request_event / lx_lyric / lx_lyric_plain / lx_lyric_empty / lx_timer / lx_timer_hang)。

## 4. 应用内管理与路由

- [管理器](../ncm-service/src/plugin/manager.rs)支持粘贴脚本、本地文件和 HTTPS 导入。安装后手动启用；覆盖安装保留数据，卸载会删除该插件的数据。
- [路由](../ncm-service/src/plugin/route.rs)按清单 ID 和请求能力选择插件。自动模式下只有一个符合条件的插件时使用它；没有或有多个候选时使用内置源。也可以显式选择。
- 设置页显示启停状态、装载失败、平台声明和路由判定。拉取日志会取走当前批次，不重复显示。Android 和桌面使用同一套管理接口。
- QuickJS 在进程内的独立线程运行，不是独立进程。

## 5. LX 兼容性

1. **`search` 事件在 LX 上游的调用形状**: 私有仓的 LX 插件调研记录 §7 记录 Melodia 沙箱(已迁私有仓)
   「只有 `musicUrl` 动作; 搜索/歌词走宿主自己的实现」——即上游 LX 的 `search` 契约未在本仓核实。
   本 crate 的 `{keywords, limit, offset}` -> `Song[] | {songs,...}` 是**本主机 v1 自定义形状**,
   与社区脚本的 `lx.on('search', (keyword, page, limit) => ...)` 之类写法可能不一致, 接入前要拿真实脚本对表。
2. **`musicUrl` 的位置参数**沿用 Melodia 源码读出的 `(source, musicInfo, quality)`
   (`resolveMusicUrl`); v1 的 `musicUrl` 事件仍传 `"script"`, 只有 `request` 适配路径会按
   `inited.sources` 给真实代号(`wy` 优先)。实测依据: 私有仓的 LX 脚本兼容审计记录(已迁私有仓)。
3. **`lx.utils.crypto`**: 上游只有 `md5`(Melodia 实测), 本 crate 也只实现 md5;
   `aesEncrypt / rsaEncrypt / randomBytes / zlib` 的上游语义未验证, 暂不提供;
   `lx.utils.buffer` + 全局 `btoa/atob` 已按社区脚本实测用法补齐(切片 3)。
4. **`lx.send('inited', {sources})` 握手**: ✅ 已回传(2026-11-21): `ScriptEngine::declared_sources()` 读 `__lxSends()` 的
   `inited.data.sources` key(去重 + 字典序) → `ScriptProvider::declared_sources()` → `PluginHost::sources()` →
   `PluginSummaryDto.sources` → 插件页显示「平台: kw, wy / 未声明」。`request` 适配也用它挑 `source`(优先 `wy`)。
   **只做展示与诊断**: 路由判定仍只看 `capabilities`(脚本乱声明不改路由)。
5. **LX 脚本元信息头**(`@name/@description/@version/@capabilities/@apiVersion`)解析:
   **仍未做**(元信息一律取自 `manifest.json`)。`apiVersion` 的协商与拒绝文案已在**清单**侧落地
   (见 §1.6 与 `manifest::check_api_version`), 脚本头里的 `@apiVersion` 不作数。
6. **`expireAt` 单位**: 按社区惯例当毫秒处理并折算成秒; 是否有脚本给秒级时间戳未统计。
7. **静默降级 / 试听片段**: 上游 `freeTrialInfo` 非空 = 试听, 这属于网易云协议层(vendor)而不是
   插件契约; 宿主透传脚本提供的 `isTrial`。

---

## 6. 用法

```rust
use std::sync::Arc;
use ncm_plugin::{MemoryStorage, MockTransport, PluginSpec, SandboxConfig, ScriptProvider};
use ncm_provider::{AudioLevel, Provider, ReadProvider, SongUrlRequest};
use ncm_domain::TrackId;

let transport = Arc::new(MockTransport::new()
    .on("example.test", Ok(ncm_plugin::TransportResponse {
        status: 200,
        headers: vec![],
        body: r#"{"url":"https://cdn.test/a.mp3"}"#.to_string(),
    })));
let storage = Arc::new(MemoryStorage::new());
let provider = ScriptProvider::load(
    PluginSpec::new("demo", include_str!("demo.js"), transport, storage)
        .with_config(SandboxConfig::default()),
)
.expect("load");

assert!(provider.supports(ncm_provider::Capability::SongUrl));
let stream = futures::executor::block_on(provider.song_url(&SongUrlRequest {
    track: TrackId(42),
    level: AudioLevel::Exhigh,
}))
.expect("url");
println!("{:?}", stream.url);
```

---

## 7. 实现坑(给后来者)

- **native 闭包不许捕获 `Ctx`**: 实测会在 `JS_FreeRuntime` 断言 `gc_obj_list` 非空 -> SIGABRT。
  宿主失败改用 `{"__error": "..."}` 信封 + JS 侧 `throw`, 语义相同且异常栈落在脚本侧。
- **eval 传参必须是 JSON 字符串字面量**: `__lxCall(event, <args>)` 里的 `<args>` 要
  `serde_json::to_string(&args_json)` 再拼, 否则 `JSON.parse([])` 拿到的就是空串。
- **`Context` 必须先于 `Runtime` 释放**(字段顺序)。
- **`set_memory_limit` 只在不开 `rust-alloc`/`allocator` 特性时生效**: 所以 `Cargo.toml` 里
  rquickjs 用 `default-features = false, features = ["std"]`。
- **`await` 需要手动泵 job queue**: 本宿主不引 async 运行时, `lx.request` 是同步实现 +
  `Promise` 包装, 由 `Runtime::execute_pending_job()` 循环推进; 永不 settle 的 promise 会被判 `Protocol`。
