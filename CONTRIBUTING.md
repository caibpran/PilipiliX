# 贡献指南

[中文](CONTRIBUTING.md) | [English](CONTRIBUTING.en.md)

## 接受的范围

| 优先级 | 方向 |
|---|---|
| 高 | 补完真机验收场景（见 `tool/acceptance/README.md`） |
| 高 | Windows / Linux 桌面端构建与运行修复 |
| 中 | 高延迟网络（海外直连）下的下载加速复测与调度改进 |
| 中 | 规则引擎与上游 `skipRules` 的行为对齐（新增用例优先） |
| 低 | 提示卡片样式与可配置项（停留时长等） |

**不接受**：社区服务端、投票/贡献体系、内置片段库、任何形式的数据上报。这些与本项目「纯本地」的定位冲突。

## 开发流程

1. Fork 并创建分支：`feat/xxx` 或 `fix/xxx`；
2. 修改后本地自检：
   ```bash
   flutter analyze lib
   flutter test test/sponsor_block test/services/download
   ```
3. 涉及构建脚本/包名的改动，请附 `flutter build apk --release` 的成功证据；
4. 提交 PR 时说明：改了什么、为什么、如何验证。

## 代码约定

- **单位**：规则引擎内部一律毫秒（`int`），仅在存储与导出层换算为秒（`double`）。
- **引擎纯净**：`lib/services/sponsor_block/rule/` 内不得引入 IO、网络、时钟或 Flutter 依赖。
- **状态不共享**：`evaluateRules` 不得修改传入的 `RuleState`，需返回新状态。
- **顺序敏感**：引擎六个阶段的顺序即语义，调整前必须有用例覆盖。
- **提交信息**：`type(scope): subject`，例如 `fix(runtime): 避免用户改速被同轮重新接管`。

## 测试要求

| 改动范围 | 最低要求 |
|---|---|
| 规则引擎 | 新增/修改行为必须有对应用例；不得降低既有 116 条通过率 |
| 运行时适配 | 覆盖 seek 回声、效果所有权、暂停/缓冲三类不变式 |
| 下载器 | 覆盖分片、并发上限、故障转移、续传、退避 |
| UI | 附截图或录屏 |

## 许可证

提交即表示同意以 **GPL-3.0** 授权你的贡献，并同意在 [NOTICE.md](NOTICE.md) 中记录衍生关系。
