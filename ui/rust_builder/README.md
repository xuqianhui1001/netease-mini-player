# Rust 构建桥

Flutter 构建通过 [Cargokit](cargokit/) 编译并打包 [ncm_ffi](../../core/crates/ncm-ffi/Cargo.toml)。平台入口包括 [Linux](linux/CMakeLists.txt) 和 [Windows](windows/CMakeLists.txt) 的 CMake 配置。Dart 绑定在 [lib/src/rust](../lib/src/rust/)。
