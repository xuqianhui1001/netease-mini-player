# ui/assets/fonts

[pubspec.yaml](../../pubspec.yaml) 注册的 `MiniNcmCjk` 同时覆盖拉丁与 CJK。为避免依赖引擎查找系统字体，[平台选择](../../lib/src/platform_font.dart)只在 Linux arm64 将它设为主字体和回退字体；其他平台沿用系统字体。[导航标签测试](../../test/nav_rail_label_test.dart)也加载这份字体。

## 字体与许可

`WenQuanYiMicroHei.ttf` —— 文泉驿微米黑(WenQuanYi Micro Hei 0.2.0-beta),
从 Debian/Ubuntu 的 `fonts-wqy-microhei` 包的 `wqy-microhei.ttc` 里抽出第 0 号字面
(用 fontTools 存成单字面 ttf, 免得 Flutter 对 .ttc 支持不稳)。

- 版权: Digitized data copyright © 2007 Google Corporation;
  Copyright © 2008-2009 WenQuanYi Board of Trustees (http://wenq.org/) and Qianqian Fang
- 许可: **Apache License 2.0**(http://www.apache.org/licenses/LICENSE-2.0) —— 可随应用再分发,
  需保留上面的版权声明(即本文件)。
