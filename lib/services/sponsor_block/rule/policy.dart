/// 分类策略派生。
///
/// 移植自 BilibiliSponsorBlock/plugin `src/content/skipRules/policy.ts`（GPL-3.0）。
/// 覆盖顺序：音乐视频 → 整片标记 → 最短时长 → 静音开关 → 来源排除。
library;

import 'package:PiliPlus/services/sponsor_block/rule/rules.dart';
import 'package:PiliPlus/services/sponsor_block/rule/types.dart';

/// 策略派生的上下文。
class PolicyContext {
  const PolicyContext({
    required this.id,
    required this.categoryPolicy,
    required this.action,
    required this.videoHasMusic,
    required this.categoryHasFullLabel,
    required this.hidden,
    required this.externalSource,
    this.durationMs = 0,
    this.draft = false,
  });

  final String id;
  final Policy categoryPolicy;
  final SegmentAction action;
  final bool videoHasMusic;
  final bool categoryHasFullLabel;
  final bool hidden;
  final bool externalSource;
  final int durationMs;
  final bool draft;
}

/// 是否低于最短时长门槛。
bool belowMinimumDuration(int durationMs, int minimumMs) =>
    durationMs > 0 && minimumMs > 0 && durationMs < minimumMs;

class _PolicyRule {
  const _PolicyRule({required this.rule, required this.matches, required this.apply});

  final String rule;
  final bool Function(PolicyContext c, Policy current, PolicySettings s) matches;
  final Policy Function() apply;
}

final List<_PolicyRule> _policyRules = [
  _PolicyRule(
    rule: RuleIds.music,
    matches: (c, p, s) =>
        s.autoSkipOnMusicVideos && c.videoHasMusic && c.action == SegmentAction.skip && p != Policy.ignore,
    apply: () => Policy.auto,
  ),
  _PolicyRule(
    rule: RuleIds.fullVideo,
    matches: (c, p, s) => s.manualSkipOnFullVideo && c.categoryHasFullLabel && p == Policy.auto,
    apply: () => Policy.manual,
  ),
  _PolicyRule(
    rule: RuleIds.short,
    matches: (c, p, s) => !c.draft && belowMinimumDuration(c.durationMs, s.minDurationMs),
    apply: () => Policy.ignore,
  ),
  _PolicyRule(
    rule: RuleIds.muteDisabled,
    matches: (c, p, s) => c.action == SegmentAction.mute && !s.muteSegments,
    apply: () => Policy.ignore,
  ),
  _PolicyRule(
    rule: RuleIds.source,
    matches: (c, p, s) => c.hidden || c.externalSource,
    apply: () => Policy.ignore,
  ),
];

/// 计算单个片段的有效策略与痕迹。
({Policy policy, List<RuleTrace> trace}) resolveSegmentPolicy(
  PolicyContext context,
  PolicySettings settings,
) {
  var policy = context.categoryPolicy;
  final trace = <RuleTrace>[];
  for (final rule in _policyRules) {
    if (!rule.matches(context, policy, settings)) continue;
    policy = rule.apply();
    trace.add(RuleTrace(context.id, rule.rule, policy.name));
  }
  return (policy: policy, trace: trace);
}

/// 引擎第一阶段：把分类默认值与视频事实转成有效策略。
RuleInput prepareSegmentPolicies(RuleInput input) {
  final settings = input.policySettings;
  final full = <String>{...input.videoFacts.fullVideoCategories};
  for (final segment in input.segments) {
    if (segment.action == SegmentAction.full && segment.category != null) {
      full.add(segment.category!);
    }
  }
  final music = input.videoFacts.hasMusic || input.segments.any((s) => s.category == 'music_offtopic');

  final prepared = <RuleSegment>[];
  for (final segment in input.segments) {
    final resolved = resolveSegmentPolicy(
      PolicyContext(
        id: segment.id,
        categoryPolicy: segment.policy,
        categoryHasFullLabel: segment.category != null && full.contains(segment.category),
        videoHasMusic: music,
        action: segment.action,
        durationMs: segment.durationMs,
        draft: segment.draft,
        hidden: segment.hidden,
        externalSource: segment.externalSource,
      ),
      settings,
    );
    prepared.add(segment.copyWith(policy: resolved.policy, policyTrace: resolved.trace));
  }
  return input.copyWith(segments: prepared);
}
