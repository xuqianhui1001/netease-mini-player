# 渐进播放时跳转

[播放引擎](src/lib.rs)在缓存未完成时登记跳转位置，下载完成后重建解码器。Windows 使用完整文件起播。

新增的语义分层:

```
SourceStatus = Seekable | Growing | GrowingComplete(path) | GrowingFailed
        ↑ resolve_source_status(&PlaySource): File⇒Seekable; Growing 看 done + 完整文件是否存在

SeekPlanner::request(status, target):
    Seekable        ⇒ SeekAction::Direct(target)     // 老路径: rodio try_seek
    Growing         ⇒ SeekAction::Queue(target)      // 登记待跳, 回 SeekOutcome::Queued
    GrowingComplete ⇒ SeekAction::Rebuild(target)    // 换源重建后再跳
    GrowingFailed   ⇒ Err(Unsupported)               // 只有这时才如实报错
```

播放线程(`backend::run`)新增:

- `current: Option<CurrentTrack>` 记住当前曲目的**来源**(路径 / `final_path` / `done`), 换曲或
  stop 时清空;
- `planner: SeekPlanner` 保存待跳位置, 每个 tick 检查一次: 下载完成 → `apply_rebuild` 应用;
  每条待跳**只尝试一次**(失败写 `seek_error` 后清掉, 避免每个 tick 反复重建变成爆音源);
- `pos_base_ms`: 换源时新解码器是**先 seek 到目标再追加**的, rodio 的相对位置从 0 开始,
  所以基准由这里补回。其它路径(开播 / 直接 seek)基准恒为 0, 让 rodio 自己算。

换源(`upgrade_to_complete`)的顺序是刻意的:

1. **先**在旁路上验证"完整文件能打开 + 能 seek 到目标", 失败直接返回, 正在播的源一个字节都不动;
2. 记下播放/暂停态, `player.clear()`(它顺带会 pause), 追加新源后恢复;
3. 新源用 **25ms 淡入** 盖住波形不连续(消爆音);
4. 位置/时长/音量/EQ 链沿用: 位置 = 待跳位置, 时长改用完整文件算出的真值,
   音量在 rodio 的 controls 上(不受 clear 影响), EQ 链按新源的采样率/声道重建;
5. 成功后把 `current.source` 升级成 `PlaySource::File(完整文件)` —— 后续 seek 直接 `try_seek`,
   **同一首歌下载完成后不再需要重播一次才能 seek**。

[播放桥接](../ncm-ffi/src/api/playback.rs)与[播放条](../../../ui/lib/src/player_bar.dart)：

- `PlayerState::pending_seek_ms` / `PlayerStateDto.pending_seek_ms`(Option<u64>): 已排队的待跳位置,
  `null` = 没有挂起的跳转。非空时播放条显示「已排队」和目标时间，滑块停在目标位置。
- `Player::seek` 返回值从 `Result<(), _>` 变成 `Result<SeekOutcome, _>`, `SeekOutcome = Applied | Queued`。
- `Player::play_stream` 多一个 `final_path` 参数(`ncm-ffi` 传 `ProgressiveFetch.final_path`)。

## 离线测试

| 验收点 | 测试 |
|---|---|
| ① 待跳登记后"已排队"而非失败 | `tests::seek_planner_queues_growing_and_directs_seekable` |
| ② 下载完成切换后位置 == pending | `backend::growing_tests::upgrade_applies_pending_position_and_keeps_playing`(还断言换源后**立刻有声**, 证明解码器真从待跳位置开始) |
| ③ 切换不丢播放状态 | 同上 + `upgrade_preserves_paused_state` |
| ④ 无 pending 时行为不变 | planner 的 `Seekable ⇒ Direct` 分支 + `resolve_source_status` 对 `PlaySource::File` 恒 `Seekable` |
| 换源失败不打断当前播放 | `upgrade_keeps_current_source_when_complete_file_is_unusable` |
| 下载失败不能假装排队 | `seek_planner_...` 的 `GrowingFailed ⇒ Unsupported` |
