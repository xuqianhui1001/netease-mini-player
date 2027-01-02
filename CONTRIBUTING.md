# 贡献指南(Contributing)

欢迎 issue / PR。这个项目的取舍很明确:**极简、可长期维护**,所以"少加代码"通常比"多加功能"更受欢迎。

## 构建与自测

从仓库根目录运行：

```bash
source tools/env.sh
(cd ui && flutter pub get)
bash tools/ci-gates.sh list    # 当前可用检查和参数
bash tools/ci-gates.sh verify  # 离线全量，含 golden，不含 network
```

按改动选择[单项检查](tools/ci-gates.sh)，如 `bash tools/ci-gates.sh flutter-test test/home_race_test.dart`。`git config core.hooksPath .githooks` 可启用[推送前检查](.githooks/pre-push)。格式化时只指定改动文件。

- [Linux 构建](tools/build-linux.sh) · [Android 构建](tools/build-android.sh) · [真机安装](tools/install-android.sh) · [设备工具](tools/devui/README.md) · [Windows 工作流](.github/workflows/windows.yml)
- [Flutter 与 Rust 绑定](ui/README.md) · [含联网 smoke 和构建的本地 CI](tools/ci.sh)

### 怎样排查 API 漏接和重复实现

1. **找没有消费者的接口。** 用 [覆盖报告](tools/api-coverage.sh)（`bash tools/api-coverage.sh --json`）从 vendor 查到 service、从 FFI 导出反查 UI。`unused` 保留全部未调用接口，`intentional_unused` 列出有意未接入的理由，优先核对 `unclassified_unused`。`golden-line` 对照[基线与例外理由](tools/golden-line.baseline.json)拦新增的无入口导出。注释、字符串示例和 DTO 构造不计；有调用点不代表用户能触发。
2. **查有没有绕开公共入口。** [写入门](tools/check-write-guard.py)从生成桥接收集 `Future<bool>`，新增返回 ID、DTO 等的远端写入要登记到 `OTHER`，补正反例。统一 `as rust`；测试注入假实现，不直接引用写接口。产品写入不套读重试，不丢弃确认值；通用失败走 [requireApplied / friendlyWriteError](ui/lib/src/net_retry.dart)，有部分成功的分步处理。资源分享走 [showResourceShareSheet](ui/lib/src/detail/detail_shared.dart)。
3. **从真实入口验结果。** 静态门只看直接引用，不推断回调和异步时序。可参考[写入契约用例](ui/test/home_race_test.dart)，核对目标 ID、账号、次数、成功后的可见状态；再让请求返回 false、抛错或切号后才完成，断言不重复写、不误报成功、不改新页面。用例随全量 Flutter 测试运行。

## Apple 平台（开发预览）

`ui/ios` 与 `ui/macos` 复用共享 Flutter UI 与 Rust 核心。个人试用见 [Apple 安装教程](docs/apple-self-sign.md)。[iOS Personal Build](.github/workflows/ios-personal.yml) 仅手动触发，在 Fork 中才提供未签名 IPA 下载；主仓 CI 与 Release 不分发 Apple 安装包。

[Apple 工作流](.github/workflows/apple.yml)给出实际目标和调用参数。非 macOS 可运行 `ruby tools/check-apple-pods.rb` 验证构建脚本；原生检查加 `--required` 可在缺少环境时明确失败。无签名构建、模拟器和冷启动测试不代表系统 Keychain、真机或签名分发已验证。

## 代码约定

- **协议/风控/加解密只用 `core/vendor/ncm-api`**,不要自己重写加密或猜接口;
  需要新接口时先在 `ncm-service` 里包装,并补单测。
- 跨层只传 `ncm-domain` 里可序列化的类型;UI 不直接吃 `serde_json::Value`。
- provider 的外部错误统一转 `ProviderError{kind, retryable, detail}`,UI 按 `kind` 决策。
- 通过[平台能力](ui/lib/src/platform_capabilities.dart)和对应的播放、文件、窗口等适配器处理平台差异。
- 身份纪律:`device_id` 首启生成后永久复用,设备 cookie 必须持久化,禁止每进程随机。
- 已有原生能力通过 MethodChannel 接入，例如 `ncm/player`、`ncm/auth` 和 `ncm/files`。
- 提交信息用 Conventional Commits(`feat(ui): …` / `fix(core): …` / `docs: …`)。

## 不要提交的东西

凭据(`identity.json`、cookie、token)、`key.properties`、keystore、`dist/` 产物、
`screenshots/` 临时走查图。发现凭据泄露请直接开 issue 说明,不要在 PR 里贴。

## 许可

提交即表示你同意以本项目的 **MIT** 许可发布你的贡献;
依赖与第三方组件的许可见 `THIRD_PARTY_NOTICES.md`。
