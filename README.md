# PilipiliX

[中文](README.md) | [English](README.en.md)

> 基于 [PiliPlus](https://github.com/bggRGjQaUbCoE/PiliPlus) 的派生分支：把「空降助手」从**服务端拉取**改为**本地规则引擎**，并提供**可选**的多线程下载加速。

![license](https://img.shields.io/badge/license-GPL--3.0-blue)
![platform](https://img.shields.io/badge/platform-Android%20%7C%20Windows%20%7C%20Linux-lightgrey)
![flutter](https://img.shields.io/badge/Flutter-3.47.9-02569B)

- 应用名：**PilipiliX** ｜ 版本：**1.0.1** ｜ 包名：`com.pilipilix`
- 定位：个人自用、可自行构建的第三方客户端分支；**不内置任何片段数据，不上传任何观看数据**

---

## 与上游 PiliPlus 的差异

| 维度 | 上游 PiliPlus | 本项目（PilipiliX） |
|---|---|---|
| 空降助手数据源 | 服务端 API（片段拉取 / 上报 / 投票） | **仅本地库**（Hive），断网可用 |
| 跳过执行 | 位置轮询，命中即跳到段尾 | **移植上游规则引擎**：经过状态、撤销、回看保护、重叠保护、相邻合并 |
| 分类策略 | 5 档「跳过方式」 | **16 分类 × 四档策略**（自动 / 手动 / 仅标注 / 忽略） |
| 额外能力 | — | 倍速代替跳过、静音类片段、暂停与缓冲抑制、恢复策略 |
| 数据流转 | — | 导出 / 导入（SponsorBlock 兼容数组，三种合并策略） |
| 下载 | 单流 | 可选多线程 Range 下载（默认关闭，自动探测） |
| 版本号 | 2.2.x | 1.0.x（独立分支，已关闭上游更新检查） |
| 包名 / 签名 | `com.example.piliplus` / debug 证书 | `com.pilipilix` / 自建 release keystore |

---

## 功能特性

### 空降助手（核心）

- **本地优先**：片段只存在本机；无上报、无投票、无 port 绑定，飞行模式下照常工作。
- **规则引擎等价移植**：移植自 [BilibiliSponsorBlock/plugin](https://github.com/BilibiliSponsorBlock/plugin) 的 `skipRules`，116 条用例与上游行为对齐。
- **可撤销、不反复跳**：跳过后的卡片可撤销并回到段首；用户往回拖不会被再次自动跳过。
- **相邻片段合并**：首尾相接的两段一次跳完，中间不闪帧。
- **倍速 / 静音**：可按策略以倍速代替跳过或静音段落，离开后恢复原状；用户手动改速/恢复音量后不再被覆盖。
- **暂停与缓冲抑制**：暂停或缓冲时不新起动作，恢复后再执行。
- **导入导出**：JSON 数组与浏览器插件互通，支持「合并 / 覆盖同视频 / 跳过已有」。

### 下载加速（可选）

- 多线程 Range 分片、多 CDN 地址轮换、断点续传、失败自动回退单流。
- **默认关闭**。自动模式会先做 2 MB 样本探测，只有并行吞吐 ≥ 1.2× 单流才启用。
  > 依据：实测在本地代理聚合限速链路下，8 并发仅为单流的 0.85x，三节点分摊为 0.48x，故不默认开启。

### 隐私

- 无遥测、无崩溃上报、无账号数据外发。
- 仅保留上游原有的必要网络请求（登录、播放、评论等），空降助手相关请求已全部移除。

---

## 快速开始

### 直接安装

从 Release 下载 `PilipiliX-1.0.1.apk`（Android 8.0+，arm64）。

### 从源码构建

前置条件较多（Flutter SDK 需打 35 个补丁、Android SDK 需修正 `android-37` 目录），请**先读 [BUILDING.md](BUILDING.md)（[English](BUILDING.en.md)）**，不要直接 `flutter build apk`。

```bash
flutter pub get
flutter analyze lib        # 期望 0 error / 0 warning
flutter test test/sponsor_block test/services/download   # 期望 148 passed
flutter build apk --release
```

### 使用空降助手

1. 设置 → 其它设置 → 空降助手 → 打开开关；
2. 从文件导入片段（支持本项目导出格式与 SponsorBlock 原始数组），或播放时在投稿面板标注；
3. 按需调整 16 个分类的策略、最短时长、倍速倍率、提示与恢复方式。

---

## 目录结构

```
lib/
  services/sponsor_block/
    rule/                  # 规则引擎（纯函数，移植自上游 skipRules）
    skip_runtime.dart      # 播放器事件 → 规则事件 → 执行计划落地
    playback_port.dart     # 播放器抽象（便于无真机测试）
    local_store.dart       # 本地片段库（Hive）
  services/download/
    range_downloader.dart  # 多线程 Range 下载器
    range_speed_probe.dart # 自动探测（1 vs 4 连接）
  pages/sponsor_block/     # 设置页与播放侧执行
test/sponsor_block/        # 139 用例（引擎 / 数据层 / 运行时）
test/services/download/    # 9 用例（下载器）
tool/acceptance/           # 真机验收单与 adb 辅助脚本
tool/bench/                # 真实 CDN 测速与端到端脚本
docs/                      # 设计与过程文档
```

---

## 技术要点

| 主题 | 说明 |
|---|---|
| 引擎纯净 | `evaluateRules` 不读 IO、不读时钟，输入输出均为值类型，可脱离真机验证 |
| 单位约定 | 引擎内部毫秒（int），仅在存储/导出层换算为秒（double） |
| seek 回声抑制 | 我方跳转后 ±350ms / 700ms 内视为回声，避免被误判为用户拖拽 |
| 效果所有权 | 只恢复「当前值仍等于我方目标」的倍速/静音；用户接管即放弃 |
| 下载降级 | 域名不符、不支持 Range、分片重试耗尽 → 一律回退单流 |

### 验证现状

| 项 | 结果 |
|---|---|
| `flutter analyze lib` | 0 error / 0 warning（余 41 条 info 为上游既有） |
| 单元与组件测试 | **148 passed** |
| Android release 构建 | 成功（约 69 MB） |
| 真机 | Redmi K60E / Android 14：自动跳过、相邻合并、导入、设置页已验证 |
| 真实 CDN 下载 | 三档模式均完成，MD5 与单流一致 |

---

## 已知限制

1. **真机场景未跑满**：12 条验收场景中 6 条（回拖、撤销、暂停/缓冲、倍速/改速、静音、番剧/离线）因自动化时序问题尚未逐条验证，验收单见 `tool/acceptance/`。
2. **桌面端未验证**：代码保持跨平台可编译，但 Windows/Linux 构建需先恢复「开发人员模式」的符号链接权限。
3. **iOS 未适配**：不在当前范围。
4. **versionCode 为 2**：后续发版必须继续递增，否则无法覆盖升级。
5. **换包名不迁移数据**：从上游 PiliPlus 迁移需重新导入片段。

---

## 贡献

欢迎 Issue 与 PR。范围建议：

- 优先：补完真机验收、桌面端构建、高延迟网络下的下载加速复测；
- 暂不接受：社区服务端、投票/贡献体系、内置片段库（与「纯本地」定位冲突）。

提交前请确保 `flutter analyze lib` 与相关测试通过。详见 [CONTRIBUTING.md](CONTRIBUTING.md)（[English](CONTRIBUTING.en.md)）。

---

## 许可证

本项目以 **GNU General Public License v3.0** 发布，全文见 [LICENSE](LICENSE)。

衍生关系与第三方声明见 [NOTICE.md](NOTICE.md)：

- [PiliPlus](https://github.com/bggRGjQaUbCoE/PiliPlus)（GPL-3.0）— 本项目基座；
- [BilibiliSponsorBlock/plugin](https://github.com/BilibiliSponsorBlock/plugin)（GPL-3.0）— 规则引擎移植来源；
- [Bilibili-thread-ripper](https://github.com/MrTangLuyao/Bilibili-thread-ripper)（MIT）— 分片调度思路参考，代码为 Dart 重写。

---

## 免责声明

- 本项目为**非官方**第三方客户端，与哔哩哔哩（bilibili）无任何关联。
- 不内置、不分发任何片段数据；不提供绕过权限或付费内容的能力。
- 第三方客户端本身可能违反平台用户协议，使用范围与后果由使用者自行承担。
- 仅供学习与个人使用，请勿用于商业用途。

---

## 致谢

PiliPlus 及其贡献者、BilibiliSponsorBlock 项目、Bilibili-thread-ripper 作者，以及 Flutter、media_kit、Hive、dio 等开源项目。
