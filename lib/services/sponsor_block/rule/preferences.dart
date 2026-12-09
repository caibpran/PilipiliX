/// 配置到引擎输入的映射。
///
/// 移植自 BilibiliSponsorBlock/plugin `src/content/skipRules/preferences.ts`（GPL-3.0）。
/// 运行时与设置页共用同一映射，避免两处默认值漂移。
library;

import 'package:PiliPlus/services/sponsor_block/rule/types.dart';

/// 用户配置的原始值（由 `Pref` 层填充，本层不直接依赖存储）。
class SponsorBlockPreferences {
  const SponsorBlockPreferences({
    this.autoSkipOnMusicVideos = false,
    this.manualSkipOnFullVideo = false,
    this.muteSegments = true,
    this.minDurationMs = 0,
    this.enableSpeedUp = false,
    this.speedUpPlaybackRate = 2.0,
    this.skipOnSeekToSegment = true,
    this.advanceSkipNotice = false,
    this.skipNoticeDurationBeforeMs = 0,
    this.dontShowNotice = false,
    this.previewIncludeOtherSegments = true,
    this.skipResumeAction = 'continue',
    this.speedUpResumeAction = 'continue',
  });

  final bool autoSkipOnMusicVideos;
  final bool manualSkipOnFullVideo;
  final bool muteSegments;
  final int minDurationMs;
  final bool enableSpeedUp;
  final double speedUpPlaybackRate;
  final bool skipOnSeekToSegment;
  final bool advanceSkipNotice;
  final int skipNoticeDurationBeforeMs;
  final bool dontShowNotice;
  final bool previewIncludeOtherSegments;
  final String skipResumeAction;
  final String speedUpResumeAction;

  PolicySettings get policySettings => PolicySettings(
    autoSkipOnMusicVideos: autoSkipOnMusicVideos,
    manualSkipOnFullVideo: manualSkipOnFullVideo,
    muteSegments: muteSegments,
    minDurationMs: minDurationMs,
  );

  int get previewLeadMs => advanceSkipNotice ? skipNoticeDurationBeforeMs : 0;
}

/// 把配置映射到引擎输入（只覆盖偏好相关字段，保留时间/片段等运行期字段）。
RuleInput applyRulePreferences(RuleInput input, SponsorBlockPreferences preferences) => input.copyWith(
  policySettings: preferences.policySettings,
  speedUp: preferences.enableSpeedUp,
  speedUpRate: preferences.speedUpPlaybackRate,
  resumeAction: preferences.skipResumeAction,
  speedUpResumeAction: preferences.speedUpResumeAction,
  skipOnEntry: preferences.skipOnSeekToSegment,
  previewLeadMs: preferences.previewLeadMs,
  showNotices: !preferences.dontShowNotice,
  includeOtherSegments: preferences.previewIncludeOtherSegments,
);
