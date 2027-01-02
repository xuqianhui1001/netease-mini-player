# MiniNCM 的 Flutter 客户端

[应用入口](lib/main.dart)启动 Rust 桥并挂载应用。Android、Linux 和 Windows 发布版与 iOS、macOS 开发预览共用此代码。

| 入口 | 作用 |
|---|---|
| [首页](lib/src/home/home_page.dart) | 页签、搜索、导航与播放操作 |
| [平台能力](lib/src/platform_capabilities.dart) | 平台功能的可用性；原生实现在各平台目录 |
| [播放桥](lib/src/playback_bridge.dart) | 对接播放器；共享播放逻辑在 [ncm-playback](../core/crates/ncm-playback/) |
| [生成绑定](lib/src/rust/) | 从 [Rust API](../core/crates/ncm-ffi/src/api.rs) 生成；[rust_builder](rust_builder/) 在构建时打包 Rust 库 |
| [测试](test/) | 单元、组件、像素基线和 FFI 回归 |

从仓库根目录运行：

```bash
source tools/env.sh
(cd ui && flutter pub get && dart analyze)
bash tools/ci-gates.sh flutter-test
```

Linux 上最后一步会先构建本地 FFI 库，再运行含 golden 的离线测试。更多平台命令见[贡献指南](../CONTRIBUTING.md)。
