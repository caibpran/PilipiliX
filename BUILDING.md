# 构建说明

[中文](BUILDING.md) | [English](BUILDING.en.md)

本项目**不是「纯标准 Flutter」工程**：依赖 Flutter SDK 补丁与 Android SDK 目录修正，缺一即失败。请按顺序执行。

---

## 1. 环境要求

| 项 | 版本（实测通过） |
|---|---|
| Flutter | 3.47.9（Dart 3.13.7） |
| JDK | 21（Gradle 使用） |
| Android SDK | Platform 37、Build-Tools 36.0.0、Platform-Tools |
| 操作系统 | Windows 10/11（本项目构建验证环境） |

---

## 2. 必做前置

### 2.1 给 Flutter SDK 与 material_ui 打补丁

上游通过 `lib/scripts/patch.ps1 android` 应用 **26 个 Flutter SDK 补丁 + 9 个 material_ui 补丁**（如 `MediaQuery.isTabletOf`、`TextSpan(rawText:)` 等）。未打补丁时 `flutter analyze lib` 会报约 228 个 error。

注意事项：

1. 该脚本把 pub 缓存路径写死为 Linux 的 `~/.pub-cache/hosted/pub.dev`；Windows 实际路径为 `%LOCALAPPDATA%\Pub\Cache\hosted\<host>`，需按相同清单与顺序在真实路径下执行。
2. **material_ui 补丁必须打到 `package_config.json` 实际解析的副本**。常见误区是打到镜像缓存（`pub.flutter-io.cn`）而构建使用另一份（`pub.dev`），表现为 `flutter analyze` 不报错、`flutter build bundle` 才报 60+ 错误。
3. `patch.ps1` 的 android 分支会先执行 `git reset --hard HEAD`，会清掉 SDK 上的其它本地修改，重跑前请知悉。

验证：`flutter analyze lib` 应为 **0 error / 0 warning**（余 41 条 info 为上游既有）。

### 2.2 修正 `android-37` 目录

新版命令行工具只提供 `platforms/android-37.0`，而 Gradle/AGP 按整数查找 `android-37`，首次构建会报：

```
Failed to find target with hash string 'android-37' in: <sdk>
```

处理：复制 `platforms/android-37.0` 为 `platforms/android-37`，并把副本 `source.properties` 中的 `AndroidVersion.ApiLevel` 与 `Platform.Version` 改为 `37`。

### 2.3 依赖解析

```bash
export PUB_HOSTED_URL=https://pub.flutter-io.cn      # 若直连 pub.dev 正常可省略
flutter pub get
```

若 GitHub git 依赖不可达，可用进程级 git 重写（不要改全局配置）：

```bash
export GIT_CONFIG_COUNT=1
export GIT_CONFIG_KEY_0=url.https://ghproxy.net/https://github.com/.insteadOf
export GIT_CONFIG_VALUE_0=https://github.com/
```

若 Java 编译报「找不到符号」，多为 git 依赖缓存因 Windows MAX_PATH 缺文件：对缓存仓库执行 `git config core.longpaths true` 后 `git checkout -- .`。

---

## 3. 构建

```bash
flutter analyze lib
flutter test test/sponsor_block test/services/download   # 期望 148 passed
flutter build apk --release
```

产物：`build/app/outputs/flutter-apk/app-release.apk`。

调试构建与 release 使用同一签名（`buildTypes.all` 统一配置），因此两者可互相覆盖安装。

---

## 4. 签名配置

`android/key.properties`（已被 `.gitignore` 忽略，需自备）：

```properties
storePassword=<your-store-password>
keyPassword=<your-key-password>
keyAlias=<your-alias>
storeFile=<jks 路径，相对 android/app 模块解析>
```

> 本仓库**不包含**官方发布用的 keystore。自行构建请生成自己的密钥；若要覆盖安装官方包，需要使用相同的密钥文件。

---

## 5. 桌面端（Windows / Linux）

Flutter 为插件创建目录符号链接需要权限：

- 以管理员身份重新开关一次「开发人员模式」，或把「创建符号链接」用户权限授予当前账号并**重新登录**；
- 然后启用平台：

```bash
flutter config --enable-windows-desktop --enable-linux-desktop
```

未满足该条件时只能构建 Android；本项目暂未在桌面端做运行验证。

---

## 6. 常见问题

| 症状 | 原因 / 处理 |
|---|---|
| `flutter analyze lib` 报 228 error | SDK 补丁未打或打在错误副本 |
| 只有 `flutter build bundle` 报错 | material_ui 补丁打到了错误缓存路径 |
| `Failed to find target android-37` | 未创建 `android-37` 目录副本 |
| `flutter pub get` 提示需要 symlink 支持 | 开发者模式/符号链接权限未生效 |
| Java 编译「找不到符号」 | git 依赖缓存缺文件（MAX_PATH） |
| Kotlin 增量缓存报错 | 已在 `android/gradle.properties` 关闭 `kotlin.incremental` |
| release 启动白屏 | 若自行修改过包名：检查 `proguard-rules.pro` 的 keep 规则与 `lib/utils/android/bindings.g.dart` 中的 JNI 类路径 |
| 下载全部 403 | B 站 CDN 强制校验 `Referer`，确认请求头 |
