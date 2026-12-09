# 第三方组件与衍生关系声明

本项目以 **GPL-3.0** 发布（见 [LICENSE](LICENSE)）。以下为必须保留的衍生关系与第三方声明。

---

## 1. 衍生作品

### PiliPlus

- 仓库：https://github.com/bggRGjQaUbCoE/PiliPlus
- 许可证：GNU General Public License v3.0
- 关系：**本项目是其派生分支**，保留原有目录结构、构建脚本与绝大部分业务代码。
- 本项目修改的部分：空降助手（数据源、规则引擎、设置页、卡片）、下载器、应用名/包名/签名、版本号。

### BilibiliSponsorBlock/plugin

- 仓库：https://github.com/BilibiliSponsorBlock/plugin
- 许可证：GNU General Public License v3.0
- 关系：**规则引擎为等价移植**。TypeScript 源文件与 Dart 目标文件对应如下：

| 上游 `src/content/skipRules/` | 本项目 `lib/services/sponsor_block/rule/` |
|---|---|
| `types.ts` / `engine.ts` / `rules.ts` | `types.dart` / `engine.dart` / `rules.dart` |
| `policy.ts` / `visits.ts` / `intents.ts` | `policy.dart` / `visits.dart` / `intents.dart` |
| `overlap.ts` / `resume.ts` / `planner.ts` | `overlap.dart` / `resume.dart` / `planner.dart` |
| `playback.ts` / `cards.ts` / `preferences.ts` / `bridge.ts` | 同名 `.dart` 文件 |
| `runtime.ts`（浏览器媒体元素适配） | **不移植**，由 `skip_runtime.dart` 基于 media_kit 重写 |

- 移植属派生作品，本项目整体继续以 GPL-3.0 发布。
- 上游 120+ 条测试用例被改写为 116 条 Dart 用例，用于行为对齐。

### Bilibili-thread-ripper（BTR）

- 仓库：https://github.com/MrTangLuyao/Bilibili-thread-ripper
- 许可证：MIT
- 关系：**仅参考算法与参数**，未复制代码。`lib/services/download/range_downloader.dart` 为 Dart 独立实现，参考点包括：Range 分片与最小块大小、并发上限、首字节/停滞超时、失败换节点、分片有序拼接。

---

## 2. 运行时依赖

主要依赖及其版本见 `pubspec.yaml` 与 `pubspec.lock`，各自许可证以对应仓库为准。其中与本项目功能直接相关的有：

| 依赖 | 用途 |
|---|---|
| `media_kit` / `media_kit_video` | 播放内核（mpv） |
| `hive_ce` | 本地存储（片段库、配置） |
| `dio` | HTTP 客户端（含下载器） |
| `get` | 状态管理与路由 |
| `file_picker` | 导出/导入文件选择 |
| `flutter_smart_dialog` | 提示与弹窗 |

---

## 3. 商标与内容

- 「哔哩哔哩」「bilibili」及其标识归上海幻电信息科技有限公司所有。
- 本项目为非官方第三方客户端，与上述公司无任何关联、未获其授权或认可。
- 本项目不包含、不分发任何视频内容、弹幕数据或片段数据。

---

## 4. 数据与隐私

- 空降助手片段仅存储于本机 Hive 数据库。
- 已移除片段上报、观看上报、投票、port 绑定等全部外发调用。
- 无遥测、无崩溃上报、无第三方统计 SDK。
