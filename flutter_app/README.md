# EveryoneNAS Flutter 客户端（`lanvault_app`）

EveryoneNAS 的跨平台客户端（Windows / Android），通过 FFI 直连 Rust 内核 `lanvault-ffi`。

完整的架构说明、API 契约与服务端构建方式请见仓库根目录 [README.md](../README.md)。

## 前置条件

- Flutter `3.24+`（Dart SDK `>=3.5.0 <4.0.0`）
- Rust `stable`（用于编译原生动态库 `lanvault_ffi.dll` / `liblanvault_ffi.so`）
- Windows：Visual Studio C++ 构建工具（桌面 Release 构建）
- Android：JDK 17 与 Android NDK（交叉编译 `arm64-v8a` 原生库）

## 常用命令

```powershell
# 安装依赖
flutter pub get

# 静态分析与测试
flutter analyze
flutter test
```

### Windows 桌面构建

`flutter_app/windows/CMakeLists.txt` 会按以下顺序自动查找并拷贝 `lanvault_ffi.dll`：

1. `target/x86_64-pc-windows-msvc/release/lanvault_ffi.dll`
2. `target/release/lanvault_ffi.dll`
3. `target/x86_64-pc-windows-msvc/debug/lanvault_ffi.dll`
4. `target/debug/lanvault_ffi.dll`

```powershell
# 推荐：使用仓库根目录的一键发行脚本（自动编译 Rust 与 Flutter）
..\scripts\build_windows_release.ps1

# 或单独构建 Flutter Windows Release（需先编译 lanvault_ffi.dll）
flutter build windows --release
```

### Android APK 构建

```powershell
# 推荐：使用仓库根目录的一键发行脚本
..\scripts\build_android_release.ps1

# 或在已将 liblanvault_ffi.so 放入 android/app/src/main/jniLibs/arm64-v8a/ 后执行：
flutter build apk --release --target-platform android-arm64
```
