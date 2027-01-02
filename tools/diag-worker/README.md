# MiniNCM 匿名诊断上传

[客户端](../../ui/lib/src/diag_upload.dart)向 Worker 的 `/diag` 提交用户选择上传的诊断包。[Worker](worker.js)校验字段、大小和身份信息，使用 KV 限流并按 `clientId` 去重，然后在指定仓库创建带标签的 GitHub Issue。**目标仓库公开时，Issue 内容也公开**。字段过滤不能代替上传前的检查。

## 部署自己的实例

在本目录运行命令。需要 Node.js、与其兼容的 Wrangler 和有权管理 Worker 的 Cloudflare 账户。

1. 运行 `npx wrangler login`，再用 `npx wrangler kv namespace create DIAG` 创建自己的命名空间。
2. 在 [wrangler.toml](wrangler.toml) 替换命名空间 ID，保留代码使用的绑定名 `KV`。将 `GH_REPO` 设为实际接收报告的 `owner/repo`，并核对 Worker 名称。配置文件不是线上部署或连通性的证明。
3. 为目标仓库创建仅授予 Issues 读写权限的 fine-grained PAT。通过 `npx wrangler secret put GH_TOKEN` 的交互提示保存或轮换。不要写入源码、客户端或命令行参数。
4. 运行 `npx wrangler deploy`。可在 Cloudflare 中为该 Worker 配置自有域名。将 HTTPS 地址（含 `/diag`）填入 [kDiagUploadEndpoint](../../ui/lib/src/app_meta.dart) 并重新构建客户端。留空时仅生成本地诊断包。

## 验证

- [客户端离线用例](../../ui/test/diag_upload_test.dart)覆盖超时、重试和错误提示。配置了地址不代表服务可用。
- 部署验证使用自己的测试仓和合成数据。成功响应包含 `number`、`url`；同一 `clientId` 命中缓存时返回已有结果。KV 是最终一致的，不保证并发请求严格只建一次单。
- `unexpected_field` 或 `pii_detected` 表示载荷未通过校验；`rate_limited` 表示请求过多；`github_failed` 时检查目标仓库、令牌权限和 GitHub 服务状态。网络不可用时仍可保存本地文件。
