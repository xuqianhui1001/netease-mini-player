#!/usr/bin/env bash
# 本地离线检查、vendor 联网 smoke 和双端构建。
set -euo pipefail
cd "$(dirname "$0")/.."
source tools/env.sh

( cd ui && flutter pub get )
bash tools/ci-gates.sh verify

# ---- vendor 匿名联网 smoke(CI 不跑: 需要出口网络, 且允许抖动) ----
echo "== rust tests (vendor 匿名联网 smoke)"
# vendor(ncm-api-rs) 的 tests/integration.rs 是 4 例匿名真实联网 smoke, 高频繁跑会被上游
# 风控/公网抖动弹回非 200(与改动无关, 2026-11-07 实测: 同一轮内不同用例随机挂)。
# 所以它只是"允许抖动"的 smoke, 不阻塞收口; 严格核验公网链路用 NCM_VENDOR_SMOKE_STRICT=1。
smoke_ok=0
for i in 1 2 3; do
  if cargo test --manifest-path core/Cargo.toml -p ncm-api-rs --test integration; then
    smoke_ok=1
    break
  fi
  echo "   vendor smoke 第 $i 次失败(匿名接口抖动), 重试..."
done
if [ "$smoke_ok" != 1 ]; then
  if [ "${NCM_VENDOR_SMOKE_STRICT:-0}" = "1" ]; then
    echo "vendor smoke 连续 3 次失败且 NCM_VENDOR_SMOKE_STRICT=1" >&2
    exit 1
  fi
  echo "WARN: vendor 匿名联网 smoke 连续 3 次失败(已知上游风控/公网抖动, 不阻塞); 复核: NCM_VENDOR_SMOKE_STRICT=1 tools/ci.sh"
fi

echo "== build linux"
( cd ui && flutter build linux --debug )

echo "== build android"
bash tools/build-android.sh

echo "CI OK"
