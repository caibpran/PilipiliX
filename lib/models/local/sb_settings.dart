/// 空降助手的新版配置模型。
///
/// 与旧 `blockSettings`（分类 → `SkipType`）相比，改为「分类 → `Policy`」四档，
/// 并补齐插件规则引擎需要的开关。旧键只读保留，见 [SbSettings.migrateFromLegacy]。
library;

import 'package:PiliPlus/models/common/sponsor_block/segment_type.dart';
import 'package:PiliPlus/services/sponsor_block/rule/preferences.dart';
import 'package:PiliPlus/services/sponsor_block/rule/types.dart';

/// 暂停后恢复行为。
enum ResumeAction {
  /// 跟随片段策略，自动处理。
  follow,

  /// 本次改为手动。
  manual;

  String get storageName => name;

  static ResumeAction fromName(String? name) =>
      name == 'manual' ? ResumeAction.manual : ResumeAction.follow;

  /// 引擎侧使用 `continue` 表示「继续按策略处理」。
  String get engineName => name == 'manual' ? 'manual' : 'continue';
}

/// 新版空降助手配置。
class SbSettings {
  const SbSettings({
    this.enabled = false,
    this.policy = const {},
    this.autoSkipOnMusicVideos = false,
    this.manualSkipOnFullVideo = false,
    this.muteSegments = true,
    this.minDurationMs = 0,
    this.enableSpeedUp = false,
    this.speedUpRate = 2.0,
    this.skipOnSeekToSegment = true,
    this.advanceSkipNotice = false,
    this.previewLeadMs = 0,
    this.dontShowNotice = false,
    this.previewIncludeOtherSegments = true,
    this.skipResumeAction = ResumeAction.follow,
    this.speedUpResumeAction = ResumeAction.follow,
    this.toast = true,
  });

  final bool enabled;

  /// 分类名（`SegmentType.name`）→ 策略。缺失的分类按 [defaultPolicy] 处理。
  final Map<String, Policy> policy;

  final bool autoSkipOnMusicVideos;
  final bool manualSkipOnFullVideo;
  final bool muteSegments;

  /// 短于该值的片段仅标注；0 表示不限制。
  final int minDurationMs;

  final bool enableSpeedUp;
  final double speedUpRate;
  final bool skipOnSeekToSegment;
  final bool advanceSkipNotice;
  final int previewLeadMs;
  final bool dontShowNotice;
  final bool previewIncludeOtherSegments;
  final ResumeAction skipResumeAction;
  final ResumeAction speedUpResumeAction;

  /// 沿用旧版「跳过提示」开关。
  final bool toast;

  /// 新装默认值：与插件一致，默认全部自动跳过。
  static const Policy defaultPolicy = Policy.auto;

  /// 取某分类的有效策略，缺省为 [defaultPolicy]。
  Policy policyOf(String category) => policy[category] ?? defaultPolicy;

  /// 转换为规则引擎的偏好输入。
  SponsorBlockPreferences toRulePreferences() => SponsorBlockPreferences(
    autoSkipOnMusicVideos: autoSkipOnMusicVideos,
    manualSkipOnFullVideo: manualSkipOnFullVideo,
    muteSegments: muteSegments,
    minDurationMs: minDurationMs,
    enableSpeedUp: enableSpeedUp,
    speedUpPlaybackRate: speedUpRate,
    skipOnSeekToSegment: skipOnSeekToSegment,
    advanceSkipNotice: advanceSkipNotice,
    skipNoticeDurationBeforeMs: previewLeadMs,
    dontShowNotice: dontShowNotice,
    previewIncludeOtherSegments: previewIncludeOtherSegments,
    skipResumeAction: skipResumeAction.engineName,
    speedUpResumeAction: speedUpResumeAction.engineName,
  );

  SbSettings copyWith({
    bool? enabled,
    Map<String, Policy>? policy,
    bool? autoSkipOnMusicVideos,
    bool? manualSkipOnFullVideo,
    bool? muteSegments,
    int? minDurationMs,
    bool? enableSpeedUp,
    double? speedUpRate,
    bool? skipOnSeekToSegment,
    bool? advanceSkipNotice,
    int? previewLeadMs,
    bool? dontShowNotice,
    bool? previewIncludeOtherSegments,
    ResumeAction? skipResumeAction,
    ResumeAction? speedUpResumeAction,
    bool? toast,
  }) => SbSettings(
    enabled: enabled ?? this.enabled,
    policy: policy ?? this.policy,
    autoSkipOnMusicVideos: autoSkipOnMusicVideos ?? this.autoSkipOnMusicVideos,
    manualSkipOnFullVideo: manualSkipOnFullVideo ?? this.manualSkipOnFullVideo,
    muteSegments: muteSegments ?? this.muteSegments,
    minDurationMs: minDurationMs ?? this.minDurationMs,
    enableSpeedUp: enableSpeedUp ?? this.enableSpeedUp,
    speedUpRate: speedUpRate ?? this.speedUpRate,
    skipOnSeekToSegment: skipOnSeekToSegment ?? this.skipOnSeekToSegment,
    advanceSkipNotice: advanceSkipNotice ?? this.advanceSkipNotice,
    previewLeadMs: previewLeadMs ?? this.previewLeadMs,
    dontShowNotice: dontShowNotice ?? this.dontShowNotice,
    previewIncludeOtherSegments:
        previewIncludeOtherSegments ?? this.previewIncludeOtherSegments,
    skipResumeAction: skipResumeAction ?? this.skipResumeAction,
    speedUpResumeAction: speedUpResumeAction ?? this.speedUpResumeAction,
    toast: toast ?? this.toast,
  );

  Map<String, dynamic> toMap() => {
    'enabled': enabled,
    'policy': policy.map((key, value) => MapEntry(key, value.name)),
    'autoSkipOnMusicVideos': autoSkipOnMusicVideos,
    'manualSkipOnFullVideo': manualSkipOnFullVideo,
    'muteSegments': muteSegments,
    'minDurationMs': minDurationMs,
    'enableSpeedUp': enableSpeedUp,
    'speedUpRate': speedUpRate,
    'skipOnSeekToSegment': skipOnSeekToSegment,
    'advanceSkipNotice': advanceSkipNotice,
    'previewLeadMs': previewLeadMs,
    'dontShowNotice': dontShowNotice,
    'previewIncludeOtherSegments': previewIncludeOtherSegments,
    'skipResumeAction': skipResumeAction.storageName,
    'speedUpResumeAction': speedUpResumeAction.storageName,
    'toast': toast,
  };

  static SbSettings fromMap(Map<String, dynamic>? map) {
    if (map == null) return const SbSettings();
    final rawPolicy = map['policy'];
    final policy = <String, Policy>{};
    if (rawPolicy is Map) {
      for (final entry in rawPolicy.entries) {
        final name = entry.value;
        if (name is! String) continue;
        policy[entry.key.toString()] = Policy.values.firstWhere(
          (value) => value.name == name,
          orElse: () => defaultPolicy,
        );
      }
    }
    return SbSettings(
      enabled: map['enabled'] as bool? ?? false,
      policy: policy,
      autoSkipOnMusicVideos: map['autoSkipOnMusicVideos'] as bool? ?? false,
      manualSkipOnFullVideo: map['manualSkipOnFullVideo'] as bool? ?? false,
      muteSegments: map['muteSegments'] as bool? ?? true,
      minDurationMs: (map['minDurationMs'] as num?)?.toInt() ?? 0,
      enableSpeedUp: map['enableSpeedUp'] as bool? ?? false,
      speedUpRate: (map['speedUpRate'] as num?)?.toDouble() ?? 2.0,
      skipOnSeekToSegment: map['skipOnSeekToSegment'] as bool? ?? true,
      advanceSkipNotice: map['advanceSkipNotice'] as bool? ?? false,
      previewLeadMs: (map['previewLeadMs'] as num?)?.toInt() ?? 0,
      dontShowNotice: map['dontShowNotice'] as bool? ?? false,
      previewIncludeOtherSegments:
          map['previewIncludeOtherSegments'] as bool? ?? true,
      skipResumeAction: ResumeAction.fromName(
        map['skipResumeAction'] as String?,
      ),
      speedUpResumeAction: ResumeAction.fromName(
        map['speedUpResumeAction'] as String?,
      ),
      toast: map['toast'] as bool? ?? true,
    );
  }

  /// 由旧配置播种新配置。只读取旧值，**不修改、不删除**任何旧键。
  ///
  /// [legacySkipTypes] 为旧 `blockSettings` 中按 `SegmentType.index` 排列的
  /// `SkipType.index` 列表；缺失时全部按默认策略处理。
  static SbSettings migrateFromLegacy({
    required bool enabled,
    required List<int>? legacySkipTypes,
    required double legacyMinDurationSeconds,
    required bool toast,
  }) {
    final policy = <String, Policy>{};
    for (final type in SegmentType.values) {
      final raw = legacySkipTypes != null && type.index < legacySkipTypes.length
          ? legacySkipTypes[type.index]
          : null;
      policy[type.name] = _policyFromLegacySkipType(raw);
    }
    return SbSettings(
      enabled: enabled,
      policy: policy,
      minDurationMs: (legacyMinDurationSeconds * 1000).round(),
      toast: toast,
    );
  }
}

/// 旧 `SkipType.index` → 新 `Policy`。
///
/// 顺序与 `enum SkipType` 一致：
/// `0 alwaysSkip / 1 skipOnce / 2 skipManually / 3 showOnly / 4 disable`。
///
/// 依据已确认的决策，`skipOnce` 直接映射为 `auto`（与插件一致：每次经过都处理），
/// 不再保留「每视频只跳一次」的旧语义。
Policy _policyFromLegacySkipType(int? index) => switch (index) {
  0 => Policy.auto, // alwaysSkip
  1 => Policy.auto, // skipOnce（已确认对齐插件）
  2 => Policy.manual, // skipManually
  3 => Policy.mark, // showOnly
  4 => Policy.ignore, // disable
  _ => SbSettings.defaultPolicy,
};
