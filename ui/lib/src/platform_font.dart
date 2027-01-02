import 'dart:ffi' show Abi;
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;

/// Linux arm64 使用随包字体覆盖拉丁与 CJK，不依赖引擎能否解析系统字体。
/// 其它平台仍使用默认字体。来源和许可见 assets/fonts/README.md。
const String kBundledCjkFamily = 'MiniNcmCjk';

/// 是否需要在主题里使用 [kBundledCjkFamily]。
///
/// 三条都满足才算: 非 Web、是 Linux、CPU 是 arm64。**用 `Abi` 而不是
/// `Platform.version` 字符串匹配**: 后者受内核/发行版文案影响, 前者由 Dart VM 给出。
bool get needsBundledCjkFallback {
  if (kIsWeb) return false;
  if (!Platform.isLinux) return false;
  return Abi.current() == Abi.linuxArm64;
}

/// 主题要用的 fallback 链: 需要兜底时只有一条(自带的 CJK 家族), 否则为空。
///
/// 与 [bundledCjkPrimary] 一起给: 主字体已经覆盖 CJK, fallback 只是防御
/// (比如将来换成只含 CJK 的字体时不会突然出现豆腐块)。
List<String> get bundledCjkFallback =>
    needsBundledCjkFallback ? const [kBundledCjkFamily] : const [];

/// 主题要用的主字体家族: 需要时用自带字体, 否则 null(= 引擎默认/系统字体)。
String? get bundledCjkPrimary =>
    needsBundledCjkFallback ? kBundledCjkFamily : null;
