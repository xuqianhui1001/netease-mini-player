#!/usr/bin/env bash
# 本地、CI 和 Release 共用。用 list 查看子命令，verify 运行离线检查。
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

# Android 目标的 Rust 构建要过构建期 bindgen(rquickjs-sys 无 *-linux-android 预生成 bindings)
# ⇒ 所有 gradle 入口都套这层(否则 cc/bindgen 找不到 NDK 与 libclang)。
ANDROID_ENV="$ROOT/tools/android-bindgen-env.sh"

# 本地直跑时补工具链环境; CI(GitHub runner)严禁 source —— env.sh 会把 JAVA_HOME
# 指到 ~/android-dev/jdk 覆盖 runner 自带的 JDK21, 构建会直接炸。
if [ -z "${GITHUB_ACTIONS:-}" ] && [ -z "${CI:-}" ] && [ -f "$ROOT/tools/env.sh" ]; then
  # shellcheck disable=SC1091
  source "$ROOT/tools/env.sh"
fi

PUBSPEC="$ROOT/ui/pubspec.yaml"
META="$ROOT/ui/lib/src/app_meta.dart"

die() { echo "ERROR: $*" >&2; exit 1; }
run() { echo "+ $*"; "$@"; }

cmd_version() {
  local ver
  ver=$(sed -n 's/^version: \([0-9][0-9.]*\)+.*/\1/p' "$PUBSPEC" | head -1)
  [ -n "$ver" ] || die "读不到 ui/pubspec.yaml 里 X.Y.Z+N 形式的 version"
  printf '%s\n' "$ver"
}

cmd_check_version() {
  local tag=${1:-}
  [ -n "$tag" ] || die "用法: $0 check-version <tag 或版本号>"
  tag=${tag#v}
  local pub meta
  pub=$(cmd_version)
  meta=$(sed -n "s/.*kAppVersion = '\([^']*\)'.*/\1/p" "$META" | head -1)
  [ -n "$meta" ] || die "读不到 ui/lib/src/app_meta.dart 的 kAppVersion"
  echo "tag=$tag pubspec=$pub kAppVersion=$meta"
  if [ "$tag" != "$pub" ] || [ "$pub" != "$meta" ]; then
    die "版本号不一致(tag/pubspec/kAppVersion), 请用 tools/bump-version.sh 后重新打 tag"
  fi
  echo "版本号一致: $pub"
}

# ncm-plugin 不再 --exclude(2026-11-20 切片 2 第一步): `ncm-service` 现在依赖它
# (plugins::ReqwestTransport 实现 ncm-plugin 的 Transport), 它已经是产品依赖图的一部分,
# 所以 rust-lint / rust-test 都按 workspace 全量跑; 原来的独立门 `rust-plugin` 已删除
# (同一口径只留一种实现, 不留双门)。
cmd_rust_lint() {
  run cargo fmt --manifest-path core/Cargo.toml --all -- --check
  run cargo clippy --manifest-path core/Cargo.toml --workspace --all-targets --locked -- -D warnings
}

cmd_rust_test() {
  # --exclude ncm-api-rs: vendor 的 tests/integration.rs 是匿名真实联网 smoke, 会被上游
  # 风控/公网抖动弹回非 200(与改动无关), 本地另跑(见 tools/ci.sh)。
  run cargo test --manifest-path core/Cargo.toml --workspace --exclude ncm-api-rs --locked
}

cmd_dart_format() {
  ( cd ui && run dart format --output=none --set-exit-if-changed lib test )
}

# 最优线(golden line): 不新增质量判据, 只把已有的质量资产数一遍并对基线判红/绿 ——
# ① 接线完整性: 门禁子命令必须有真调用方; FFI 导出要么有 UI 调用点、要么白名单带理由
# ② 视觉基线、接口覆盖与例外对比；源码里的测试声明数只看趋势和缺失。
cmd_golden_line() {
  echo "+ python3 tools/golden-line.py selftest"
  python3 "$ROOT/tools/golden-line.py" selftest
  run python3 "$ROOT/tools/test_api_coverage.py"
  echo "+ python3 tools/golden-line.py check"
  python3 "$ROOT/tools/golden-line.py" check
}

cmd_dart_analyze() {
  ( cd ui && run dart analyze )
}

cmd_write_guard() {
  echo "+ python3 tools/check-write-guard.py"
  python3 "$ROOT/tools/check-write-guard.py"
}

cmd_lock_poison() {
  echo "+ bash tools/check-lock-poison.sh"
  bash "$ROOT/tools/check-lock-poison.sh"
}

cmd_tokens() {
  echo "+ bash tools/check-tokens.sh --strict"
  bash "$ROOT/tools/check-tokens.sh" --strict
}

# 浮层入口门(U-03): 业务代码里不许再直连 showModalBottomSheet / showDialog,
# 只许走 ui/lib/src/app_sheet.dart 的 showAppSheet / showAppDialog。
cmd_sheet_entry() {
  echo "+ bash tools/check-sheet-entry.sh"
  bash "$ROOT/tools/check-sheet-entry.sh"
}

# 全局槽位门(审计 7.6): 进程级 ValueNotifier(顶格声明)只许在"声明它的文件"与
# home/home_wiring.dart 里赋值, 其余地方一律走声明方的 publish* 入口(见脚本头注释)。
cmd_global_slots() {
  echo "+ bash tools/check-global-slots.sh"
  bash "$ROOT/tools/check-global-slots.sh"
}

# 静态不变量门(回归考古 G 类, 2026-12-14): 三条「只在对的机器上才错」的判据, 只读 grep 级。
#   ① R1 static 遮蔽: 同 crate 里子模块再声明祖先已有的 static 名 ⇒ 引用静默改指向
#      (b0a8778 的 DATA_DIR, arm64 平板 "core not initialized", 潜伏 4 天);
#   ② R2 `gtk_window_maximize` 只许在 first_frame_cb 里(未映射就最大化 ⇒ phosh/phoc 永不出首帧);
#   ③ R3 每条 `flutter build apk` 都要带 --split-per-abi + --target-platform(versionCode 偏移分叉,
#      老用户升不上来)。
# 为什么是门而不是脚本(365b067 的教训): 静态判据躺着没人调 = 不存在; 见 check-static-invariants.sh 头。
cmd_static_invariants() {
  echo "+ bash tools/check-static-invariants.sh"
  bash "$ROOT/tools/check-static-invariants.sh"
}

# i18n-live 门(回归考古: i18n 切语言不生效, 2026-12-08 两次同型事故 5d97879 / 1588adf):
# tr()/trArgs() 查的是进程级可变语言; 顶层 final 与 static final 只惰性求值一次, 会把
# 首次访问时的语言钉到进程结束(切英文后分享水印/设置下拉/更新公告/榜单周期等仍是旧语言)。
# 判据: 顶层 final / static final 的初始化语句(含多行集合与 ${…} 插值)不许调 tr()/trArgs();
# 只读源码(排除生成代码 ui/lib/src/rust/), Python 标准库秒级, 与 i18n_coverage_test 互补。
cmd_i18n_live() {
  echo "+ python3 tools/check-i18n-live.py"
  python3 "$ROOT/tools/check-i18n-live.py" "$@"
}

cmd_docs() {
  run python3 "$ROOT/tools/test_docs.py"
  run bash "$ROOT/tools/check-docs.sh" "$@"
}

cmd_row_padding() {
  echo "+ bash tools/check-row-padding.sh --strict"
  bash "$ROOT/tools/check-row-padding.sh" --strict
}

cmd_flutter_test() {
  # cargo test 不会替 Flutter 生成可加载的 cdylib；缺库会跳过整组真实跨桥测试。
  if [ "$(uname -s)" = Linux ]; then
    ( cd core && run cargo build --locked -p ncm_ffi --target-dir target )
    [ -s core/target/debug/libncm_ffi.so ] || die "flutter-test: 缺少 libncm_ffi.so"
  fi
  # golden 在内: 缺 CJK 字体会整组 skip(= 没测), 所以跑这条之前必须装 fonts-noto-cjk
  # (CI 见 .github/workflows/*.yml 的 "System deps (fonts-noto-cjk ...)" 步骤)。
  ( cd ui && run flutter test --exclude-tags network "$@" )
}

# ---- Android(JVM 侧: 单测 + lint) ----
# 这两条要一份可用的 Android 工程, 而它依赖两个**不入库**的文件(ui/android/.gitignore 里
# 明确忽略): local.properties(flutter.sdk/sdk.dir) 与 gradlew + gradle-wrapper.jar。
# 新克隆里 ./gradlew 根本不存在, 所以先 bootstrap 再用。
cmd_android_prepare() {
  # gradle 必须跑在带 javac 的 JDK21 上: 本机默认 java 可能只有 JRE(java-25), 会报
  # "does not provide the required capabilities: [JAVA_COMPILER]"。
  if [ -z "${JAVA_HOME:-}" ] || [ ! -x "${JAVA_HOME:-}/bin/javac" ]; then
    [ -x "$HOME/android-dev/jdk/bin/javac" ] \
      || die "Android 门需要带 javac 的 JDK21: 请设 JAVA_HOME(本地 source tools/env.sh, CI 用 actions/setup-java 21)"
    export JAVA_HOME="$HOME/android-dev/jdk"
  fi
  command -v flutter >/dev/null \
    || die "Android 门需要 flutter 在 PATH 上(--config-only 由它生成 local.properties/gradlew)"
  if [ ! -x ui/android/gradlew ] || [ ! -f ui/android/local.properties ]; then
    # --config-only: 只生成工程文件(local.properties / gradlew / wrapper jar), 不编译产物。
    # 唯一实现交给 flutter —— 手写 local.properties 会把不存在的路径写进去, 拷别处的
    # wrapper 又会漏版本对齐(本机实测 0.3s, 且不会改动 gradle-wrapper.properties)。
    echo "+ (cd ui && flutter build apk --debug --config-only)  # 生成 local.properties + gradlew"
    ( cd ui && flutter build apk --debug --config-only )
  fi
}

# Android gradle 任务 + “镜像真的进了 :app 解析链”的机检。
# 背景(2026-12-13 第 6 次 429): 镜像脚本装进 init.d 了, 但 ui/android/build.gradle.kts 的
# `allprojects { repositories {} }` + repositoriesMode=PREFER_PROJECT 把 settings 级镜像全屏蔽,
# 日志里只有 `Could not GET repo.maven.apache.org → 429`, 看上去像“网络抖”而查不出原因。
# init 脚本现在会打一行 `ci-gradle-mirror: :app repositories = …`(纯本地, 不触网);
# CI 上这行必须出现且含镜像 URL, 否则镜像再次白装 ⇒ 当场报红(本机未装 init 脚本时跳过断言)。
android_gradle_with_mirror_assert() {
  local log
  log=$(mktemp)
  ( cd ui/android && run "$ANDROID_ENV" ./gradlew "$@" --console=plain ) 2>&1 | tee "$log"
  local rc=${PIPESTATUS[0]}
  if [ "${GITHUB_ACTIONS:-}" = "true" ]; then
    # 断言的不只是“出现了”, 而是“**排第一**”: 之前的半成品修法把镜像追在了 maven central
    # 后面(日志里同样有这行, 429 照旧) ⇒ 只看存在就等于假绿。
    if ! grep -qE '^ci-gradle-mirror: :app repositories = https://maven-central\.storage-download\.googleapis\.com/maven2/ \|' "$log"; then
      rm -f "$log"
      die "Maven 镜像没进 :app 的解析链(日志缺自证行) ⇒ 429 会再犯; 见 tools/ci-gradle-mirror.sh 文件头"
    fi
    echo "OK: Maven 镜像已在 :app 解析链首位($(grep -m1 -oE '^ci-gradle-mirror: :app repositories = .*' "$log" | cut -c1-120)…)"
  fi
  rm -f "$log"
  return "$rc"
}

cmd_android_unit() {
  cmd_android_prepare
  # CI 侧 Maven Central 429 的缓解: 只加 GCS 镜像 + 重试次数, 不改仓库顺序(本机 no-op)
  bash tools/ci-gradle-mirror.sh install
  # JVM 单测不编译 androidTest，通知测试曾在服务接口改动后一直缺参。只编译，不上机。
  android_gradle_with_mirror_assert :app:testDebugUnitTest :app:compileDebugAndroidTestKotlin
}

cmd_android_lint() {
  cmd_android_prepare
  bash tools/ci-gradle-mirror.sh install
  android_gradle_with_mirror_assert :app:lintDebug
}

# ---- Android(设备侧: instrumented test) ----
# Subshell: lease re-entry must not replace the rest of verify.
cmd_android_instrumented() (
  command -v adb >/dev/null || {
    echo "SKIP android-instrumented: PATH 里没有 adb"
    exit 0
  }
  source "$ROOT/tools/devui/lease.sh"
  ncm_lease exclusive "$ROOT/tools/ci-gates.sh" android-instrumented "$@"
  if ! ncm_online; then
    echo "SKIP android-instrumented: $ANDROID_SERIAL 不在线"
    exit 0
  fi
  cmd_android_prepare
  run bash tools/devui/androidtest "$@"
)

cmd_desktop_smoke() {
  echo "+ bash tools/smoke-desktop-headless(含交互级断言, 本机 ≈60s)"
  local rc=0
  local t0=$(date +%s)
  bash "$ROOT/tools/smoke-desktop-headless" || rc=$?
  echo "desktop-smoke 耗时 $(( $(date +%s) - t0 ))s(rc=$rc)"
  case $rc in
    0) : ;;
    3) echo "SKIP desktop-smoke: 缺 bundle 或 vscreen(ncm-ui)/dbus(不是失败)" ;;
    *) die "desktop-smoke 失败(rc=$rc)" ;;
  esac
}

# 各 SDK 在子 shell 中独立构建。只清理待验的最终产物, 不清其他 target 的编译缓存。
apple_build_target() (
  local triple=$1 sdk=$2 lib="$ROOT/core/target/$1/debug/libncm_ffi.a"
  SDKROOT=$(xcrun --sdk "$sdk" --show-sdk-path)
  [ -d "$SDKROOT" ] || die "$triple: 找不到 $sdk SDK"
  export SDKROOT
  if [ "$sdk" = macosx ]; then
    unset IPHONEOS_DEPLOYMENT_TARGET
    export MACOSX_DEPLOYMENT_TARGET=12.0
  else
    unset MACOSX_DEPLOYMENT_TARGET
    export IPHONEOS_DEPLOYMENT_TARGET=15.0
    # bindgen 从 Cargo TARGET 取得对应的 clang triple, 再指定设备或模拟器 SDK。
    printf -v BINDGEN_EXTRA_CLANG_ARGS -- '-isysroot %q' "$SDKROOT"
    export BINDGEN_EXTRA_CLANG_ARGS
  fi
  run rustup target add "$triple"
  rm -f "$lib"
  run cargo build --manifest-path core/Cargo.toml --locked -p ncm_ffi \
    --target "$triple" --target-dir "$ROOT/core/target"
  [ -s "$lib" ] || die "$triple: 本次未生成 $lib"
  run xcrun lipo "$lib" -verify_arch arm64
  "$apple_nm" --extern-only --defined-only "$lib" | ruby "$ROOT/tools/check-apple-pods.rb" --check-archive-symbols \
    || die "$triple: FFI 导出符号异常"
  echo "PASS apple-ffi: $triple (arm64, FRB)"
)

cmd_apple_ffi() {
  if [ "$#" -gt 1 ] || { [ "$#" -eq 1 ] && [ "$1" != --required ]; }; then
    die "用法: $0 apple-ffi [--required]"
  fi
  if [ "$(uname -s)" != Darwin ]; then
    [ "$#" -eq 0 ] || die "apple-ffi 需要 macOS + Xcode"
    echo "SKIP apple-ffi: 需要 macOS + Xcode"
    return 0
  fi
  run ruby tools/check-apple-pods.rb
  # Xcode nm 的 LLVM 可能早于 rustc, 无法读取 std 归档中的新 bitcode 属性。
  run rustup component add llvm-tools-preview
  local host apple_nm
  host=$(rustc -vV | awk '/^host:/ {print $2}')
  apple_nm="$(rustc --print sysroot)/lib/rustlib/$host/bin/llvm-nm"
  [ -x "$apple_nm" ] || die "找不到 rustc 配套的 llvm-nm"
  apple_build_target aarch64-apple-darwin macosx
  apple_build_target aarch64-apple-ios iphoneos
  apple_build_target aarch64-apple-ios-sim iphonesimulator
}

# 无签名 Apple Runner 构建门: 只编 debug/无签名(不碰签名凭据), 并核对实际 Pod
# 静态库与最终 app 二进制里的架构和 FRB 导出符号(证明 -force_load 真进了 app 镜像)。
apple_host_verify() {
  local label=$1 sdk=$2 arch=$3 app=$4 archive=$5 bundle_id=$6
  [ -d "$app" ] || die "$label: 未找到 app 产物 $app"
  [ -s "$archive" ] || die "$label: 未找到 Pod 静态库 $archive"
  local layout="$app" exe bin image plist actual_id
  if [ "$sdk" = macosx ]; then layout="$app/Contents"; fi
  plist="$layout/Info.plist"
  exe=$(plutil -extract CFBundleExecutable raw -o - "$plist")
  actual_id=$(plutil -extract CFBundleIdentifier raw -o - "$plist")
  [ "$actual_id" = "$bundle_id" ] || die "$label: bundle ID 与构建配置不符"
  if [ "$sdk" = macosx ]; then bin="$layout/MacOS/$exe"; else bin="$layout/$exe"; fi
  [ -x "$bin" ] || die "$label: 未找到可执行文件 $bin"
  # Xcode 16+ 可把 Debug 入口放进同名 dylib，主程序只剩启动桩。
  image="$bin"
  if [ "$label" != ios-device ] && [ -s "$bin.debug.dylib" ]; then image="$bin.debug.dylib"; fi
  run xcrun lipo "$archive" -verify_arch "$arch"
  run xcrun lipo "$bin" -verify_arch "$arch"
  if [ "$image" != "$bin" ]; then run xcrun lipo "$image" -verify_arch "$arch"; fi
  local artifact check
  for artifact in "$archive" "$image"; do
    check=--check-host-symbols
    if [ "$artifact" = "$archive" ]; then
      check=--check-archive-symbols
    elif [ "$label" = ios-device ]; then
      # Release 的入口可能被逐个裁剪。只验 hash 不能证明调用与回调仍在。
      check=--check-runner-symbols
    fi
    "$apple_nm" --arch="$arch" --extern-only --defined-only "$artifact" | ruby "$ROOT/tools/check-apple-pods.rb" "$check" \
      || die "$label: $arch 导出符号异常"
  done
  echo "PASS apple-host: $label ($arch, Pod archive + app binary FRB linked, bundle=$bundle_id)"
}

apple_host_build() {
  local target=$1
  case "$target" in
    ios-device)
      run flutter build ios --no-codesign
      apple_host_verify ios-device iphoneos arm64 \
        "$ROOT/ui/build/ios/Release-iphoneos/Runner.app" \
        "$ROOT/ui/build/ios/Release-iphoneos/rust_lib_minincm/libncm_ffi.a" \
        io.github.xiaquwan1001.minincm.ios
      ;;
    ios-simulator)
      run flutter build ios --simulator --debug
      apple_host_verify ios-simulator iphonesimulator arm64 \
        "$ROOT/ui/build/ios/Debug-iphonesimulator/Runner.app" \
        "$ROOT/ui/build/ios/Debug-iphonesimulator/rust_lib_minincm/libncm_ffi.a" \
        io.github.xiaquwan1001.minincm.ios.dev
      ;;
    macos)
      run flutter build macos --debug
      apple_host_verify macos macosx arm64 \
        "$ROOT/ui/build/macos/Build/Products/Debug/MiniNCM.app" \
        "$ROOT/ui/build/macos/Build/Products/Debug/rust_lib_minincm/libncm_ffi.a" \
        io.github.xiaquwan1001.minincm.macos.dev
      ;;
    *) die "未知 apple-host 目标: $target" ;;
  esac
}

cmd_apple_test() (
  if [ "$#" -gt 1 ] || { [ "$#" -eq 1 ] && [ "$1" != --required ]; }; then
    die "用法: $0 apple-test [--required]"
  fi
  if [ "$(uname -s)" != Darwin ]; then
    [ "$#" -eq 0 ] || die "apple-test 需要 macOS"
    echo "SKIP apple-test: 需要 macOS"
    exit 0
  fi
  # 身份测试由 Rust 的测试构建隔离 Keychain；临时目录仅隔离文件。
  local scratch
  scratch=$(mktemp -d "${TMPDIR:-/tmp}/minincm-test.XXXXXXXX")
  trap 'rm -rf -- "$scratch"' EXIT
  export TMPDIR="$scratch"
  export CARGO_TARGET_DIR="$ROOT/core/target"
  (
    cd core
    # 断言失败的原始文本可能含合成身份，只报告测试名和计数。
    echo '+ cargo test --locked -p ncm-service -p ncm_ffi -p ncm-playback'
    if ! cargo test --locked -p ncm-service -p ncm_ffi -p ncm-playback >"$scratch/results"; then
      grep -E '^(test [[:alnum:]_:]+ [.]{3} FAILED|test result:)' "$scratch/results" >&2 || true
      die "apple-test: Rust 测试失败"
    fi
    grep '^test result:' "$scratch/results"
    run cargo build --locked -p ncm_ffi
    [ -s target/debug/libncm_ffi.dylib ] || die "apple-test: 缺少 libncm_ffi.dylib"
  )
  # Linux 字体 golden 仍由 verify 全跑。这里只测沙盒、启动回执与 FRB 纯函数；
  # 需要联网的 frb_smoke 不在此运行，真实 init 另由两端 apple-smoke 验证。
  cd ui
  run flutter pub get
  run flutter test --no-pub --exclude-tags network --reporter expanded \
    test/apple_data_dir_test.dart test/apple_startup_probe_test.dart \
    test/lyric_source_rust_parity_test.dart
  echo "PASS apple-test: Darwin shared regressions"
)

cmd_apple_smoke() {
  bash "$ROOT/tools/apple-smoke.sh" "$@"
}

# Apple 发布就绪判定(默认 deny): 只吃显式证据参数, 不读密钥/环境秘密, 不构建/签名/上传。
# 任何一项不满足都输出固定原因并退 1; 满足也只输出 readiness, 不代表已签名或可上传。
apple_release_gate() {
  local platform="" tag="" sha="" approved_sha=""
  local env_auth_ios=0 m3_ios=missing cred_ios=missing
  local env_auth_macos=0 m3_macos=missing cred_macos=missing
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --platform) [ "$#" -ge 2 ] || die "apple-release-gate: --platform 缺值"; platform=$2; shift 2 ;;
      --tag) [ "$#" -ge 2 ] || die "apple-release-gate: --tag 缺值"; tag=$2; shift 2 ;;
      --sha) [ "$#" -ge 2 ] || die "apple-release-gate: --sha 缺值"; sha=$2; shift 2 ;;
      --approved-sha) [ "$#" -ge 2 ] || die "apple-release-gate: --approved-sha 缺值"; approved_sha=$2; shift 2 ;;
      --env-authorized-ios) [ "$#" -ge 2 ] || die "apple-release-gate: --env-authorized-ios 缺值"; env_auth_ios=$2; shift 2 ;;
      --env-authorized-macos) [ "$#" -ge 2 ] || die "apple-release-gate: --env-authorized-macos 缺值"; env_auth_macos=$2; shift 2 ;;
      --m3-ios) [ "$#" -ge 2 ] || die "apple-release-gate: --m3-ios 缺值"; m3_ios=$2; shift 2 ;;
      --m3-macos) [ "$#" -ge 2 ] || die "apple-release-gate: --m3-macos 缺值"; m3_macos=$2; shift 2 ;;
      --credentials-ios) [ "$#" -ge 2 ] || die "apple-release-gate: --credentials-ios 缺值"; cred_ios=$2; shift 2 ;;
      --credentials-macos) [ "$#" -ge 2 ] || die "apple-release-gate: --credentials-macos 缺值"; cred_macos=$2; shift 2 ;;
      *) die "用法: $0 apple-release-gate --platform ios|macos|all --tag vX.Y.Z --sha <40hex> --approved-sha <40hex> [证据参数]" ;;
    esac
  done
  case "$platform" in
    ios|macos|all) : ;;
    *) die "用法: $0 apple-release-gate --platform ios|macos|all --tag vX.Y.Z --sha <40hex> --approved-sha <40hex> [证据参数]" ;;
  esac
  local bad_sha=0
  case "$sha" in ""|*[!0-9a-f]*) bad_sha=1 ;; esac
  case "$approved_sha" in ""|*[!0-9a-f]*) bad_sha=1 ;; esac
  [ "${#sha}" -eq 40 ] || bad_sha=1
  [ "${#approved_sha}" -eq 40 ] || bad_sha=1
  if [ "$bad_sha" -eq 1 ] || [ "$sha" != "$approved_sha" ]; then
    echo "DENY apple-release: sha-mismatch"
    return 1
  fi
  if [ -z "$tag" ] || ! ( cmd_check_version "$tag" ) >/dev/null 2>&1; then
    echo "DENY apple-release: version-mismatch"
    return 1
  fi
  local failed=0 p env_auth m3 cred platforms=()
  if [ "$platform" = all ]; then platforms=(ios macos); else platforms=("$platform"); fi
  for p in "${platforms[@]}"; do
    if [ "$p" = ios ]; then
      env_auth=$env_auth_ios; m3=$m3_ios; cred=$cred_ios
    else
      env_auth=$env_auth_macos; m3=$m3_macos; cred=$cred_macos
    fi
    if [ "$env_auth" != 1 ]; then
      echo "DENY apple-release: $p no-environment-authorization"; failed=1; continue
    fi
    if [ "$m3" != pass ]; then
      echo "DENY apple-release: $p m3-missing"; failed=1; continue
    fi
    if [ "$cred" != present ]; then
      echo "DENY apple-release: $p credentials-missing"; failed=1; continue
    fi
    echo "ALLOW apple-release readiness: $p (decision only; no build/sign/upload)"
  done
  [ "$failed" -eq 0 ]
}

cmd_apple_host() {
  local required=0 targets=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --required) required=1 ;;
      ios-device|ios-simulator|macos) targets+=("$1") ;;
      *) die "用法: $0 apple-host [--required] [ios-device|ios-simulator|macos ...]" ;;
    esac
    shift
  done
  if [ "$(uname -s)" != Darwin ]; then
    [ "$required" -eq 0 ] || die "apple-host 需要 macOS + Xcode/Flutter/CocoaPods"
    echo "SKIP apple-host: 需要 macOS + Xcode/Flutter/CocoaPods"
    return 0
  fi
  command -v flutter >/dev/null || die "apple-host: 找不到 flutter"
  command -v xcrun >/dev/null || die "apple-host: 找不到 xcrun"
  run rustup component add llvm-tools-preview
  local host apple_nm
  host=$(rustc -vV | awk '/^host:/ {print $2}')
  apple_nm="$(rustc --print sysroot)/lib/rustlib/$host/bin/llvm-nm"
  [ -x "$apple_nm" ] || die "找不到 rustc 配套的 llvm-nm"
  [ "${#targets[@]}" -gt 0 ] || targets=(ios-device ios-simulator macos)
  cd "$ROOT/ui"
  run flutter pub get
  local t
  for t in "${targets[@]}"; do
    apple_host_build "$t"
  done
}

# 应用图标复现门(2026-12-02): 图标不是手拖进仓库的 PNG, 而是 tools/gen-icon.py 的产物。
# `--check` 在内存里重画一遍再逐字节比对 ⇒ 有人手工改图标/脚本漂移会当场红。
cmd_icons() {
  echo "+ python3 tools/gen-icon.py --check"
  python3 "$ROOT/tools/gen-icon.py" --check
}

# CI 口径: 只比尺寸 + 解码像素。理由: PNG 的压缩字节取决于 zlib 版本, 本机与
# runner 的 zlib 不同就会"字节不同但图形完全一样"—— 那不是漂移, 不该红。
cmd_icons_pixels() {
  echo "+ python3 tools/gen-icon.py --check-pixels"
  python3 "$ROOT/tools/gen-icon.py" --check-pixels
}

cmd_verify() {
  cmd_rust_lint
  cmd_rust_test
  cmd_dart_format
  cmd_dart_analyze
  cmd_golden_line
  cmd_write_guard
  cmd_lock_poison
  cmd_tokens
  cmd_icons
  cmd_row_padding
  cmd_sheet_entry
  cmd_global_slots
  cmd_static_invariants
  cmd_i18n_live
  cmd_docs
  cmd_flutter_test
  cmd_android_unit
  cmd_android_lint
  # 设备级案例默认不跑(要在线设备 + 5~10 分钟); 显式 NCM_INSTRUMENTED=1 才带上。
  if [ "${NCM_INSTRUMENTED:-0}" = "1" ]; then
    cmd_android_instrumented
  fi
  # 桌面无头冒烟同理: 需要现成 release bundle, 显式 NCM_DESKTOP_SMOKE=1 才带上。
  if [ "${NCM_DESKTOP_SMOKE:-0}" = "1" ]; then
    cmd_desktop_smoke
  fi
  echo "ALL GATES OK"
}

# 从实际分发分支读取命令名；行尾注释只补参数和用途。
cmd_list() {
  awk '
    /^case "\$sub" in$/ { dispatch = 1; next }
    /^esac$/ { dispatch = 0 }
    dispatch && /^[[:space:]]*[a-z][a-z0-9|-]*\)/ {
      name = $1
      sub(/[|)].*/, "", name)
      help = index($0, "# ")
      print "  " name (help ? " " substr($0, help + 2) : "")
    }
  ' "$ROOT/tools/ci-gates.sh"
}

sub=${1:-}
[ $# -gt 0 ] && shift
case "$sub" in
  version)       cmd_version ;;  # — 当前版本
  check-version) cmd_check_version "$@" ;;  # <tag>  核对 tag、pubspec 和 kAppVersion
  rust-lint)     cmd_rust_lint ;;  # — fmt + clippy
  rust-test)     cmd_rust_test ;;  # — workspace 测试（排除 vendor 网络测试）
  dart-format)   cmd_dart_format ;;  # — 检查 lib 和 test 格式
  dart-analyze)  cmd_dart_analyze ;;  # — Dart 静态分析
  golden-line)   cmd_golden_line ;;  # — 检查接线和回归基线
  write-guard)   cmd_write_guard ;;  # — 写接口接线和测试隔离
  lock-poison)   cmd_lock_poison ;;  # — 生产代码锁错误处理
  tokens)        cmd_tokens ;;  # — 设计 token
  icons)         cmd_icons ;;  # — 按字节复核生成图标
  icons-pixels)  cmd_icons_pixels ;;  # — 按尺寸和像素复核图标
  row-padding)   cmd_row_padding ;;  # — 行留白
  sheet-entry)   cmd_sheet_entry ;;  # — 弹层入口
  global-slots)  cmd_global_slots ;;  # — 全局状态写入
  static-invariants) cmd_static_invariants ;;  # — 跨端静态不变量
  i18n-live)     cmd_i18n_live ;;  # — 切换语言时文案能否刷新
  docs|doc)      cmd_docs "$@" ;;  # [--fix-index]  Markdown 相对链接；可预览索引行
  flutter-test)  cmd_flutter_test "$@" ;;  # [参数…]  离线测试含 golden，Linux 自动构建 FFI
  android-unit)  cmd_android_unit ;;  # — JVM 单测和真机用例编译
  android-instrumented) cmd_android_instrumented "$@" ;;  # [参数…]  Android 真机测试
  desktop-smoke) cmd_desktop_smoke ;;  # — 桌面无头冒烟
  apple-ffi)     cmd_apple_ffi "$@" ;;  # [--required]  Apple 静态库与导出符号
  apple-test)    cmd_apple_test "$@" ;;  # [--required]  Darwin 共享测试
  apple-host)    cmd_apple_host "$@" ;;  # [--required] [ios-device|ios-simulator|macos ...]  无签名构建
  apple-native)  bash "$ROOT/tools/apple-native.sh" "$@" ;;  # [--required] <ios-simulator|macos>  RunnerTests
  apple-smoke)   cmd_apple_smoke "$@" ;;  # [--required] [ios-simulator|macos ...]  冷启动
  apple-release-gate) apple_release_gate "$@" ;;  # --platform ios|macos|all --tag <tag> --sha <sha> --approved-sha <sha> [证据参数]  只读就绪判定
  android-lint)  cmd_android_lint ;;  # — Android lint
  verify)        cmd_verify ;;  # — 离线全量检查；真机和桌面冒烟按环境开关启用
  list)          cmd_list ;;  # — 列出检查和命令
  *)
    echo "用法: $0 <子命令>; 子命令见 $0 list" >&2
    exit 2
    ;;
esac
