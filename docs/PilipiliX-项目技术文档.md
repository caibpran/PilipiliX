# PilipiliX 项目技术文档

| 项 | 内容 |
|---|---|
| 项目名称 | PilipiliX（基于 PiliPlus `2.2.1+1` 的派生分支） |
| 文档版本 | v1.0 |
| 编写日期 | 2026-12-07 |
| 适用版本 | PilipiliX `1.0.0`（versionCode 1，包名 `com.pilipilix`） |
| 技术栈 | Flutter 3.47.9 / Dart 3.13.7、media_kit（mpv）、Hive、dio |
| 项目负责人 | 待补充 |
| 评审记录 | 待补充（本文档由开发过程记录汇总而成，未经过正式评审） |

> 说明：本文只记录实际发生并留有证据（代码、测试输出、构建日志、真机截图）的事实。凡无证据支撑的信息一律标注「待补充」。

---

## 1. 项目背景与目标

### 1.1 背景

PiliPlus 是 B 站第三方客户端。其「空降助手」原实现依赖 BilibiliSponsorBlock 的服务端：片段从 `/api/skipSegments` 拉取，观看行为与投票外发。这带来三个问题：

1. **可用性**：无网络或服务端不可达时功能完全失效；
2. **隐私**：观看片段的记录持续外发；
3. **行为粗糙**：命中区间即 seek 到段尾，没有「本次经过」状态，用户往回拖会被反复跳过，也无法撤销。

上游 BilibiliSponsorBlock/plugin 的核心 `src/content/skipRules/` 是纯函数规则引擎（14 文件 938 行，不读 DOM、网络、系统时钟），具备逐函数等价移植的条件。

### 1.2 项目目标

| 编号 | 目标 | 验收标准 |
|---|---|---|
| R1 | 移植跳过规则引擎 | 分类策略、自动/手动、取消与撤销、回看保护、倍速代替跳过、相邻区间合并、暂停/缓冲不新起动作，行为与插件一致 |
| R2 | 移除服务端依赖 | 全代码库无片段上报、观看上报、投票、port 等外发请求；断网可用 |
| R3 | 改为本地存储 | 片段落本地库，重启、换视频、离线播放均生效 |
| R4 | 支持导出/导入 | 可导出全部本地片段为单个文件；可导入并与现有库合并去重 |
| R5 | 不破坏既有功能 | 番剧片头尾跳过、音频页、离线下载、进度条色块、提示卡片照常工作 |

### 1.3 范围边界（明确不做）

- 不做社区贡献、审核、投票体系（与 R2 冲突）；
- 不内置任何片段数据，不内置默认库；
- 不改动播放内核（media_kit），只在其事件与状态之上做适配；
- 不做 iOS 专项适配（代码保持跨平台可编译，验证以 Android 为主；桌面端目标见 §5 决策 4）。

### 1.4 后续追加目标（开发中确认）

| 编号 | 目标 | 来源 |
|---|---|---|
| R6 | 下载加速：多线程 Range 下载、多 CDN 节点、断点续传，且仅在确有收益时启用 | 用户引入 BTR（Bilibili-thread-ripper）后评估确认 |
| R7 | 品牌化：应用更名 PilipiliX、版本 1.0.0、独立包名与签名 | 用户交付前要求 |

---

## 2. 需求范围

### 2.1 功能范围

| 模块 | 范围内 | 说明 |
|---|---|---|
| 规则引擎 | 分类策略矩阵、经过状态机、撤销、回看保护、重叠保护、相邻合并、倍速、静音、暂停/缓冲抑制、恢复策略 | 等价移植上游 |
| 本地数据 | 片段库读写、配置迁移、模型桥接、导出/导入/合并策略 | 仅本机 |
| 播放适配 | 位置/播放/缓冲事件、seek 回声抑制、效果所有权、执行计划落地 | media_kit |
| 界面 | 设置页（16 分类 × 四档策略、行为、提示、恢复）、提示卡片阶段化、本地库统计与清理 | |
| 下载 | 多线程 Range 下载器、自动探测、故障转移 | 默认关闭 |
| 交付 | 更名、版本、包名、release 签名 | |

### 2.2 不在范围

社区功能、内置片段数据、播放内核改造、iOS 适配、订阅/付费相关能力。

### 2.3 合规与风险（记录在案）

| 风险 | 处置 |
|---|---|
| 许可证 | 规则引擎移植自 BilibiliSponsorBlock/plugin（GPL-3.0）；BTR 为 MIT，仅借鉴算法并用 Dart 重写。需保留版权头与来源声明 |
| 平台条款 | 本项目仅移除用户本地标注/导入的推广片段，不内置数据、不上传；第三方客户端去广告本身仍可能违反 B 站用户协议，使用范围由使用者自行判断 |
| 请求压力 | 下载器内置并发硬顶 16、令牌桶限速 32 req/s、域名白名单，且仅用于用户主动发起的下载 |

---

## 3. 技术选型

| 维度 | 选型 | 依据 |
|---|---|---|
| 语言/框架 | Flutter / Dart | 目标工程既有技术栈，不引入第二套 UI 运行时 |
| 规则引擎 | TypeScript → Dart **逐函数等价翻译** | 引擎为纯函数，可直接用上游 120+ 用例逐条对齐；重写会引入行为漂移 |
| 播放器 | media_kit（mpv） | 目标工程既有内核；适配层只依赖其位置/播放/缓冲事件与 seek/rate/volume 能力 |
| 本地存储 | Hive | 复用工程既有基础设施，支持 map/嵌套结构，无需新建数据库 |
| HTTP | dio 5.x | 既有依赖；下载器复用 `Request.http11Dio` 以继承拦截器（Cookie/UA） |
| 导出/导入 | `FilePicker` + 既有 `StorageUtils.saveBytes2File` | 三端可用，不新增依赖 |
| 下载加速 | 自研 `RangeDownloader`（Dart） | BTR 与 MSE 强耦合无法移植；只需并行 Range 传输层 |
| 签名 | 自建 RSA 2048 keystore（30 年） | 独立发布需要可控签名，避免依赖 debug 证书 |

补充说明：

- 引擎内部单位统一为**毫秒（int）**，仅在存储与导出层换算为秒（double）；`types.dart` 顶部有显式声明。
- 适配层不依赖平台特有 API，保证跨平台可编译（桌面端验证见 §10 待办）。

---

## 4. 架构与模块设计

### 4.1 分层

```
UI 层（设置页 / 提示卡片 / 导出导入入口 / 进度条色块）
        ▲ cards、trace            │ 用户动作 → RuleEvent
SkipRuntime（适配层）：media_kit 事件 → RuleInput/RuleEvent；RulePlan → seek/rate/volume
        ▲ RulePlan                │ 读取片段
RuleEngine（纯函数）          LocalSegmentStore（Hive）
                                  ▲ JSON
                            SegmentTransfer（导出/导入/合并）
```

分层原则：引擎保持纯净（可单测、无 IO）；IO 与播放器副作用隔离在适配层。

### 4.2 模块清单（核心）

| 模块 | 路径 | 职责 |
|---|---|---|
| 规则引擎 | `lib/services/sponsor_block/rule/`（12 文件，1 501 行） | 策略派生、经过状态、撤销、重叠/合并、播放执行判定、卡片投影 |
| 运行时 | `lib/services/sponsor_block/skip_runtime.dart`（349 行） | 事件翻译、求值、落地、效果所有权、seek 回声抑制 |
| 播放器端口 | `lib/services/sponsor_block/playback_port.dart`（104 行） | 播放器抽象，便于无真机测试 |
| 数据层 | `local_segment.dart`（228）、`sb_settings.dart`（232）、`local_store.dart`（296）、`segment_bridge.dart`（48） | 片段模型、配置、存储、桥接 |
| 播放侧执行 | `lib/pages/sponsor_block/block_mixin.dart`（重写后 402 行） | 取数、建视图模型、驱动运行时、提示与撤销入口 |
| 设置页 | `lib/pages/sponsor_block/view.dart`（重写） | 总开关、本地库、16 分类四档策略、行为/提示/恢复 |
| 下载加速 | `range_downloader.dart`（812）、`range_speed_probe.dart`、`download_accel_mode.dart` | 并行 Range、探测、模式枚举 |
| 下载接入 | `download_manager.dart`（改造） | 并行分支与单流回退 |

### 4.3 数据模型

- 片段：`LocalSegment{id, bvid, cid, category, action, startMs, endMs, videoDuration, createdAt, updatedAt}`，键 `bvid_cid`；短于 `minDurationMs` 的片段自动降级为「仅标注」。
- 配置：`SbSettings`（enabled、policy map、minDurationMs、enableSpeedUp、speedUpRate、muteSegments、skipOnSeekToSegment、autoSkipOnMusicVideos、manualSkipOnFullVideo、dontShowNotice、advanceSkipNotice、previewLeadMs、skipResumeAction、speedUpResumeAction）。
- 迁移：首次访问 `Pref.sbSettings` 时**只读**播种自旧键（`enableSponsorBlock` / `blockSettings` / `blockLimit` / `blockToast`），旧键永久保留以便回退。
- 导出格式：SponsorBlock 兼容数组（`videoID / cid / UUID / category / actionType / segment / videoDuration`），设置项不随文件导出。

### 4.4 状态机要点

「本次经过」（visit）为核心状态：进入区间 → 依策略产生 `pending / completed / speeding / muted` 等阶段；用户动作可转 `excluded`（撤销、取消、放行）；重叠片段通过 `protectedBy` 互相保护；相邻授权区间在 planner 中合并为一次 seek。

---

## 5. 开发流程

### 5.1 时间线（2026-12-06 至 2026-12-07）

| 时间（约） | 阶段 | 主要产出 | 完成判据 |
|---|---|---|---|
| 12-06 23:40 起 | 设计 | 架构、数据模型、改动清单、分期方案 | 设计文档评审（自审） |
| 12-07 02:13 前 | P1 引擎 | 12 个 rule 文件 + 4 个测试文件 | 116 用例通过、analyze 无问题 |
| 12-07 02:13 前 | P2 数据层 | 本地片段库、配置迁移、读取链路改造（播放/离线/投稿面板）、删除服务端客户端 | 断网可用；128 用例；首个绿色 APK |
| 12-07 02:13–02:30 | P3 适配层 | `skip_runtime`、`block_mixin` 重写、播放器端口 | 139 用例；真机自动跳过/合并验证 |
| 12-07 02:30–02:49 | P4 设置页 | 设置页重写、导出/导入/清空 | 配置即时生效；导入统计正确 |
| 12-07 02:49–03:14 | P5 卡片阶段化 | 六阶段卡片文案、死配置清理 | 139 用例；APK 构建通过 |
| 12-07 03:24–04:01 | BTR 评估与 A 阶段 | 可行性评估、`RangeDownloader` + 9 用例、真实 CDN 测速 | 0.85x（并发）结论；端到端一致 |
| 12-07 04:01–04:13 | 更名与版本 | 名称、版本 1.0.0、去 DEBUG 横幅 | aapt 校验通过 |
| 12-07 04:13–04:40 | 包名与签名 | `com.pilipilix`、keystore、release 构建、关闭更新检查 | 装机启动正常 |

### 5.2 阶段划分与判据

| 阶段 | 完成判据 | 结果 |
|---|---|---|
| P0 环境 | `flutter build apk --debug` 成功 | 达成（含三处非代码前置，见 §9.1） |
| P1 引擎 | 上游用例逐条对齐 | 116 用例通过 |
| P2 数据层 | 断网可跳、旧配置迁移正确 | 达成，外发调用清零 |
| P3 适配层 | 自动跳过、合并、撤销、回看保护 | 达成（真机部分验证） |
| P4 设置页 | 配置驱动执行、导入导出可用 | 达成 |
| P5 卡片阶段化 | 卡片按执行计划阶段渲染 | 达成 |
| A 下载加速 | 真实 CDN 端到端一致、失败可回退 | 达成 |

### 5.3 关键决策（含依据）

| # | 议题 | 决策 | 依据 |
|---|---|---|---|
| 1 | `skipOnce` 语义 | 完全对齐插件：每次经过都跳 | 避免引擎加分支，可直接用上游用例对齐；旧习惯用户改用「手动」策略 |
| 2 | 社区库读取 | 默认且仅本地 | 与 R2 一致；删除全部服务端方法 |
| 3 | 导出格式 | SponsorBlock 兼容数组 | 与浏览器插件双向互通 |
| 4 | 桌面端 | Windows/Linux 也在目标内 | 适配层只依赖 media_kit 通用能力 |
| 5 | 旧数据处置 | 保留只读，不删旧键 | 首次启动播种新配置；保留回退能力 |
| 6 | BTR 接入方式 | 先评估再落地；只做下载侧（A 方案） | BTR 与 MSE 耦合无法移植；播放代理（B 方案）成本高且收益未证实 |
| 7 | 下载加速默认值 | 默认关闭，可选自动探测/固定 4/8/16 | 实测并发在代理限速链路为负收益 |
| 8 | 版本号 | 1.0.0（非上游 2.2.x） | 独立分支独立版本；代价是需关闭上游更新检查 |

---

## 6. 关键实现细节

### 6.1 引擎移植：六阶段顺序即语义

`engine.dart` 依次执行：策略派生 → 更新经过 → 应用用户意图 → 重叠保护 → 恢复偏好 → 合并 seek → 生成计划。顺序不可交换（例如先合并再处理取消，会把已取消成员留在终点）。测试对顺序敏感，已用例守护。

### 6.2 播放器事件翻译

`media_kit` 该分支只提供 `position / playing / buffering` 三条流，**没有 rate / volume 流**。因此：

- 位置事件 100ms 节流后驱动求值；
- 倍速与音量的「用户接管」改为每轮求值前轮询比对（100ms 粒度）；
- `FileMode.writeOnly` 的截断问题在下载器中另行处理（§7）。

### 6.3 seek 回声抑制

我方跳转后记录目标位置与时间戳，位置落在 ±350ms 且 700ms 内视为回声，按普通时间事件处理；位移与「墙钟 × 速率」偏差超过 1200ms 才判定为用户拖拽。缺少这一层会把自动跳转误判成拖拽，导致反复触发。

### 6.4 效果所有权

倍速/静音的施加与恢复经 `transitionPlayback` 迁移，只恢复「当前值仍等于我方目标」的效果；用户手动改速或恢复音量则立刻放弃所有权。另有一处顺序问题：检测到用户接管时，本轮必须以 `user-rate` / `deny` 事件求值，否则会在同一轮内重新接管（该缺陷由测试捕获）。

### 6.5 卡片阶段化

卡片标签由执行计划驱动，六阶段：`preview / pending / speeding / speedPaused / muted / completed`，点击行为统一由 `primaryAction` 决定（放行、跳过、撤销、恢复）。仅在需要用户注意的阶段入列（preview / pending / completed），倍速与静音阶段只更新标签，避免刷屏。

### 6.6 Range 下载器

| 能力 | 实现 |
|---|---|
| 分片 | 206 + `Content-Range` 取总长；块大小 `clamp(总长/(并发×4), 64KB, 8MB)`；块数上限 2048 |
| 并发 | 默认 8，可配，**硬顶 16** |
| 多 host | 首选失败轮换；连续两次失败或 403/404/429 封禁 30 秒（避免并发 worker 轮换互相抵消） |
| 退避 | 指数 200ms→5s + ≤120ms 抖动；429 优先读 `Retry-After`（≤10s） |
| 续传 | 状态文件 `<目标>.ranges.json`（总长 + ETag + 已完成块）；Dart 无不截断随机写，采用「旧文件改名 `.prev` → 重建 → 逐块拷回」 |
| 降级 | 不支持 Range 或探测失败 → 单流 |
| 限速/白名单 | 令牌桶 32 req/s；仅 B站点播域名 |

### 6.7 自适应探测

下载前用 2MB 样本比较 1 连接与 4 连接吞吐，≥1.2× 才启用并行；<8MB 文件跳过探测；结论按 host 缓存 10 分钟；任何异常一律判定为不启用。接入层保证「并行失败必回退单流」，已有半成品仍走单流追加，避免两套续传冲突。

---

## 7. 遇到的问题及解决方案

| # | 现象 | 根因 | 处置 | 验证方式 |
|---|---|---|---|---|
| 1 | 构建报 228 个 analyze error | PiliPlus 依赖 26 个 Flutter SDK 补丁 + 9 个 material_ui 补丁 | 按上游清单与顺序在 Windows 路径下等价执行补丁（35/35） | error 降至 0 |
| 2 | 首次构建找不到 `android-37` | 命令行工具只有 `android-37.0`，AGP 按整数查找 | 复制目录并改 `source.properties` | 构建通过 |
| 3 | `flutter pub get` 收尾失败 | 需要为插件创建符号链接，当前令牌无 `SeCreateSymbolicLinkPrivilege` | 临时关闭桌面平台以完成 Android 验证 | 构建通过（桌面端仍待恢复） |
| 4 | material_ui 补丁打了却无效 | 补丁打到了镜像缓存副本，构建实际使用另一路径 | 按 `package_config.json` 解析到的副本重打 | 60+ 编译错误消失 |
| 5 | Java 编译「找不到符号」 | git 依赖缓存因 MAX_PATH 缺 16 个文件 | 缓存仓库 `core.longpaths true` 后 checkout | 编译通过 |
| 6 | 跳过后状态不累积（重复跳/撤销失效） | 运行时未把 `plan.state` 回写，`_state` 仍是初始值 | 改为 `_state = plan.state` | 运行时用例 |
| 7 | 用户手动改速被同一轮重新接管 | 检测到接管后仍按原 `time` 事件求值 | 引入「所有权事件优先」，本轮按 `user-rate` 求值 | 运行时用例 |
| 8 | 续传后文件全为 0 | Dart `FileMode.writeOnly` 会截断已有文件 | 旧文件改名 `.prev`、重建目标、逐块拷回 | 续传用例 |
| 9 | 首选节点失效后仍整块失败 | 并发 worker 各自轮换，偶数次轮换回到坏节点（惊群） | 失败计数 + 连续两次即短封禁 | 故障转移用例 |
| 10 | 真实 CDN 全部 403 | B 站 CDN 强制校验 `Referer`，仅 UA 无效 | 下载器内置默认 `Referer` 头 | 真实 CDN 下载 3,370,455 字节、MD5 一致 |
| 11 | release 启动白屏，debug 正常 | ①混淆规则仍写旧包名，R8 移除 JNI 依赖类；②`bindings.g.dart` 硬编码 JNI 类路径未随包名更新 | 更新 keep 规则与 JNI 路径字符串 | 冷启动 0.56s，首页正常 |
| 12 | 调试包应用名仍是 `PiliPlus debug` | debug 变体有独立 `string.xml`，覆盖 main 的 `app_name` | 两处同改为 `PilipiliX` | aapt `application-label` 校验 |
| 13 | 版本降到 1.0.0 后启动弹「发现新版本 2.2.1」 | 内置更新器与上游版本号比较 | `enableUpdateCheck=false` + 求值短路 + 移除设置入口 | 启动无弹窗 |
| 14 | 真机 12 场景只完成 6 条 | adb 盲点驱动时序敏感、卡片 4 秒消失、静音无可见反馈 | 记录未验证项；改用类级端到端替代下载链路验证 | 见 §8.4 |

---

## 8. 测试验证

### 8.1 单元与组件测试

| 分组 | 文件 | 用例数 | 结果 |
|---|---|---|---|
| 规则引擎 | 4 个 | 116 | 通过 |
| 数据层 | 1 个 | 12 | 通过 |
| 运行时适配 | 1 个 | 11 | 通过 |
| Range 下载器 | 1 个 | 9 | 通过 |
| **合计** | | **148** | **全部通过** |

### 8.2 静态与构建

| 检查 | 结果 |
|---|---|
| `flutter analyze lib` | 0 error / 0 warning（余 41 条 info 为上游既有） |
| `flutter build apk --debug` | 成功（141 MB） |
| `flutter build apk --release` | 成功（69 MB，R8） |

### 8.3 真实环境验证

| 场景 | 结果 |
|---|---|
| 自动跳过 + 相邻合并（真机） | 播放 14 秒后位置为 30 000 ms，卡片显示「已跳过: 赞助」 |
| 导入管道（真机） | Toast「新增 3 / 更新 0 / 跳过 0 / 非法 0」，统计 1 个视频 / 3 段 |
| 设置页渲染（真机） | 开关、统计、导入导出、16 分类四档、颜色点均正常 |
| 下载链路（真实 CDN，类级端到端） | 关闭/固定 4/自动 三档均 `completed`，MD5 与单流一致 |

### 8.4 吞吐实测（真实 CDN，32 MB 窗口，3 节点）

| 模式 | 吞吐 | 相对单流 |
|---|---|---|
| 单流 | 10.9 MB/s | 1.00x |
| 同节点 4 并发 | 9.4 MB/s | 0.86x |
| 同节点 8 并发 | 9.3 MB/s | 0.85x |
| 三节点 8 并发 | 5.2 MB/s | 0.48x |

结论：本机流量经本地代理（`ping` 解析到 `198.18.0.x`，RTT < 1ms），瓶颈为代理聚合带宽，并发为负收益。因此下载加速默认关闭，并在自动模式中采用「先探测后启用」。

### 8.5 未覆盖项

- 真机 12 场景中的 6 条：回拖不反复跳、撤销回段首、暂停/缓冲抑制、倍速与用户改速、静音类、番剧/离线/去重（原因见 §7-14）；
- App 内「缓存」按钮的完整流程（需登录与数分钟等待），已用同一 `DownloadManager` 的类级端到端替代；
- 桌面端（Windows/Linux）构建与运行；
- iOS 适配（不在范围）。

---

## 9. 部署与维护说明

### 9.1 构建前置（缺一即失败）

1. **Flutter SDK 补丁**：按上游 `lib/scripts/patch.ps1 android` 的清单与顺序打 26 个 SDK 补丁 + 9 个 material_ui 补丁；必须打到 `package_config.json` 实际解析的副本。
2. **compileSdk 37**：把 `platforms/android-37.0` 复制为 `android-37` 并修正 `source.properties`。
3. **桌面端**：需在管理员上下文重新开关「开发人员模式」或授予「创建符号链接」权限并重新登录，然后 `flutter config --enable-windows-desktop --enable-linux-desktop`。
4. **依赖解析**：`PUB_HOSTED_URL=https://pub.flutter-io.cn`；GitHub 依赖可用进程级 git 重写（不改全局配置）。

### 9.2 构建与产物

```bash
flutter pub get
flutter build apk --release            # 产物：build/app/outputs/flutter-apk/app-release.apk
flutter build apk --debug              # 调试包与 release 同签名（buildTypes.all 统一配置）
```

交付命名：`PilipiliX-1.0.0.apk`。

### 9.3 签名与密钥（关键）

| 项 | 值 |
|---|---|
| 密钥库 | `android/app/pilipilix-release.jks` |
| 配置 | `android/key.properties`（`storeFile` 相对 app 模块解析） |
| 别名 | `pilipilix` |
| 有效期 | 30 年（RSA 2048） |
| 证书 | `CN=PilipiliX, O=PilipiliX, C=CN` |
| SHA-256 | `d39a3d87…002195` |

维护要求：

- `*.jks` 与 `key.properties` 已在 `.gitignore` 中忽略，**必须离线备份**；丢失后无法再签出可覆盖升级的包；
- 每次发版递增 `versionCode`（当前为 1）；
- 更换包名或签名后，旧版本无法覆盖安装，需先卸载。

### 9.4 包名与数据

- 包名 `com.pilipilix`；更名后旧包 `com.example.piliplus` 的数据不会迁移（已卸载，本地片段库与设置随之丢失）。
- 若需跨包迁移，可后续增加「从旧包目录导入」的一次性入口（当前未实现）。
- 旧配置键（`blockSettings` / `blockLimit` / `blockToast` / `blockTrack` / `blockUserID`）仍保留在 Hive 中，仅 `sbSettings` 播种时只读；`Pref.blockServer` 因 Cookie 路径匹配仍在引用，暂无网络请求。

### 9.5 发布前检查清单

1. `flutter analyze lib` 0 error / 0 warning；
2. `flutter test test/sponsor_block test/services/download` 全绿；
3. `flutter build apk --release` 成功，`aapt dump badging` 核对包名/版本/应用名；
4. `apksigner verify --print-certs` 核对证书指纹；
5. 递增 `versionCode`；
6. 装机冒烟：冷启动、首页、播放、设置页、下载。

### 9.6 常见故障排查

| 症状 | 排查方向 |
|---|---|
| 启动白屏（仅 release） | 包名迁移后是否遗漏 proguard keep 规则与 `bindings.g.dart` 的 JNI 路径 |
| 构建报 228 error | SDK 补丁是否按清单打完 |
| `Failed to find target android-37` | 是否创建了 `android-37` 副本 |
| 下载 403 | 请求是否携带 `Referer` |
| 下载变慢 | 是否在代理限速链路启用了固定并发；改用「自动探测」或关闭 |
| 调试包名后缀/应用名异常 | 检查 `src/debug/res/values/string.xml` 与 `applicationIdSuffix` |

---

## 10. 项目总结与后续建议

### 10.1 成果

- 规则引擎等价移植：12 文件 1 501 行，116 用例与上游对齐；
- 服务端依赖清零：删除服务端客户端（232 行）与上报/投票/port 全部调用，断网可跳；
- 本地库 + 导出导入：SponsorBlock 兼容数组，支持合并/覆盖/跳过三种策略；
- 播放适配：seek 回声抑制、效果所有权、六阶段卡片；
- 下载加速：自研 Range 下载器（812 行 + 9 用例），接入下载链路并具备失败回退；
- 交付物：`PilipiliX-1.0.0.apk`（`com.pilipilix`，release 签名，装机验证通过）。

### 10.2 经验（可复用）

1. **纯函数先移植，副作用后适配**：引擎零依赖，使 116 条用例在无真机环境下即可锁定行为；
2. **状态回写与所有权是两个高频缺陷点**：都需要专门的用例守护，而非靠人工试；
3. **平台能力缺失要显式记录**：`media_kit` 缺少 rate/volume 流，直接改变了运行时设计；
4. **性能优化必须先测量**：并发下载在代理限速链路为 0.85x，若不做实测，「优化」会变成回归；
5. **包名迁移是全链路改动**：Gradle、Manifest、Kotlin/Java 包、混淆规则、Dart 侧 JNI 字符串，缺一处就 release 白屏。

### 10.3 待办与建议（按优先级）

| 优先级 | 事项 | 说明 |
|---|---|---|
| 高 | 补完真机 6 条场景 | 建议加 debug 自检页（注入固定片段 + 本地视频），消除时序竞争 |
| 高 | 桌面端恢复与验证 | 需管理员开启符号链接权限后重跑 `flutter config` 与构建 |
| 中 | 让「自动探测」可被验证 | 在海外直连高 RTT 环境复测，据结果决定是否将默认值从「关闭」改为「自动」 |
| 中 | 提示卡片停留时长可配置 | 当前固定 12 秒；上游为可配置项 |
| 低 | B 方案（播放代理） | 仅在 A 方案被证实有效后再评估，预计 1.5–2 周 |
| 低 | 死配置彻底清理 | `blockServer` 与 Cookie 匹配逻辑耦合，需先解耦 |

### 10.4 待补充信息

- 项目负责人、评审人与评审结论；
- 目标用户规模、发布渠道与正式上线时间；
- iOS 适配计划；
- 第三方安全审计结论；
- 真机覆盖的机型清单（当前仅一台：Redmi K60E / Android 14，型号 `22122RK93C`）。

---

## 附录 A：交付物索引

| 类别 | 路径 |
|---|---|
| 安装包 | `PilipiliX-1.0.0.apk` |
| 设计与过程文档 | `docs/PiliPlus-跳广告移植-技术设计.md`（§1–27 逐阶段记录） |
| 验收单 | `PiliPlus/tool/acceptance/README.md`、`RESULT-2026-12-07.md` |
| 真机辅助脚本 | `PiliPlus/tool/acceptance/adb_helpers.ps1` |
| 性能基准脚本 | `PiliPlus/tool/bench/cdn_bench_test.dart`、`download_manager_test.dart` |
| 规则引擎 | `PiliPlus/lib/services/sponsor_block/rule/` |
| 下载器 | `PiliPlus/lib/services/download/range_downloader.dart` |

---

## 附：v1.0.1 流畅度优化（2026-12-09）

用户反馈「操作有轻微卡顿但不明显」。未采到真机帧数据（设备断开），因此按代码热路径做**确定性开销消除**，并以计数型用例守住回归。

### 定位到的问题

| # | 位置 | 问题 | 量级 |
|---|---|---|---|
| 1 | `block_mixin._settings` | getter 每次调用执行 2 次 `Pref.sbSettings`（Hive 读取 + `fromMap`）再 `copyWith` | 每次 3 次对象构造 |
| 2 | `SkipRuntime._snapshot` / `_toRuleSegment` | 每轮求值对**每个片段**调用一次配置 getter，`_applyPlayback` 再调一次 | 每 100ms 约 (N+2) 次配置重建；20 段时约 220 次/秒 |
| 3 | `SkipRuntime._snapshot` | 每轮重建 `RuleSegment` 列表并重解析分类策略；`hasMusic` 每轮 `any()` 扫描 | 每轮 O(N) 分配 |
| 4 | `block_mixin._modelOf` | 卡片投影时对片段列表线性查找 | 每轮 O(N²) |
| 5 | `block_mixin._onPlan` | 每轮无条件写 `Rx<CardPhase>`，值未变也可能触发重建 | 每轮触发监听者 |
| 6 | 无片段视频 | 仍每 100ms 做快照与求值 | 纯浪费 |

### 处置

- 每轮只取一次配置，并下传到片段构建与播放落地（1 次/轮）；
- 以配置指纹缓存规则片段，指纹不变即复用；
- `hasMusic` 在载入时算一次；
- 无片段且无待处理状态时，`time` 事件直接早退（不读配置、不求值）；
- 片段查找改为 `uuid → SegmentModel` 哈希索引；
- 阶段值未变化时不写 `Rx`；
- 配置 getter 做 300ms 记忆化（设置改动 0.3s 内生效）。

### 验证

| 项 | 结果 |
|---|---|
| `flutter analyze`（相关模块） | 0 error / 0 warning（另 1 条为测试文件既有告警） |
| `flutter test test/sponsor_block` | **141 passed**（新增 2 条：每轮配置读取 ≤1 次；无片段时 0 次） |
| 构建 | `app-release.apk` 68.2 MB；`versionName=1.0.1`、`versionCode=2`、label `PilipiliX` |
| 帧数据 | **待补充**：设备未连接，未取 `dumpsys gfxinfo` 前后对比 |

### 升级与数据保留

- 包名 `com.pilipilix` 与签名未变，versionCode 由 1 → 2，支持原地覆盖升级；
- 应用私有目录不清空，登录 Cookie、本地片段库、设置均保留；
- `android:allowBackup` 保持 `false`（隐私考虑）：不参与系统云备份，但不影响原地升级。
