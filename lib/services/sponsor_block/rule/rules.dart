/// 规则标识与资格判定。
///
/// 移植自 BilibiliSponsorBlock/plugin `src/content/skipRules/rules.ts`（GPL-3.0）。
/// 规则 ID 保留插件原文，便于与插件测试、trace 日志逐条对照。
library;

import 'package:PiliPlus/services/sponsor_block/rule/types.dart';

/// 规则标识常量。对应插件 `RULES`。
abstract final class RuleIds {
  static const music = 'SOURCE-MUSIC';
  static const fullVideo = 'SOURCE-FULL-VIDEO';
  static const source = 'SOURCE-EXCLUDED';
  static const short = 'POLICY-SHORT';
  static const muteDisabled = 'POLICY-MUTE-DISABLED';
  static const invalid = 'POLICY-INVALID';
  static const excluded = 'USER-EXCLUDED';
  static const editing = 'EDIT-TARGET';
  static const draft = 'EDIT-PREVIEW';
  static const disabled = 'POLICY-DISABLED';
  static const cancelled = 'USER-CANCELLED';
  static const visitManual = 'VISIT-MANUAL';
  static const automatic = 'POLICY-AUTO';
  static const manual = 'POLICY-MANUAL';
  static const enter = 'ENTER-OUTSIDE-IN';
  static const within = 'ENTER-INSIDE-IN';
  static const leave = 'EXIT-SEGMENT';
  static const resumeEntry = 'RESUME-ENTRY';
  static const resumeSpeed = 'RESUME-SPEED';
  static const paused = 'PLAY-PAUSED';
  static const explicit = 'USER-EXPLICIT';
  static const userRate = 'USER-RATE';
  static const overlap = 'UNDO-OVERLAP';
  static const applied = 'EXEC-APPLIED';
  static const merged = 'PLAN-MERGED';
  static const point = 'PLAN-POINT';
  static const seek = 'METHOD-SEEK';
  static const speed = 'METHOD-SPEED';
  static const mute = 'METHOD-MUTE';
  static const preview = 'CARD-PREVIEW';
  static const media = 'CARD-MEDIA';
  static const display = 'CARD-DISPLAY';
  static const hidden = 'CARD-HIDDEN';
}

/// 资格判定结果。
class Eligibility {
  const Eligibility({required this.rule, required this.available, required this.automatic});

  final String rule;
  final bool available;
  final bool automatic;
}

typedef _Matcher = bool Function(RuleSegment segment, Visit visit, RuleInput input);

class _PermissionRule {
  const _PermissionRule({
    required this.rule,
    required this.available,
    required this.automatic,
    required this.matches,
  });

  final String rule;
  final bool available;
  final bool automatic;
  final _Matcher matches;
}

/// 编辑预览中的片段按 `auto` 处理。
Policy effectivePolicy(RuleSegment segment, RuleInput input) =>
    input.previewId == segment.id ? Policy.auto : segment.policy;

/// 首条命中的限制胜出。顺序与插件完全一致，不得重排。
final List<_PermissionRule> _eligibilityRules = [
  _PermissionRule(
    rule: RuleIds.invalid,
    available: false,
    automatic: false,
    matches: (s, v, i) =>
        s.start < 0 || s.end <= s.start || s.action == SegmentAction.full || s.action == SegmentAction.poi,
  ),
  _PermissionRule(
    rule: RuleIds.excluded,
    available: false,
    automatic: false,
    matches: (s, v, i) => v.excluded == ExcludedReason.dismiss,
  ),
  _PermissionRule(
    rule: RuleIds.disabled,
    available: false,
    automatic: false,
    matches: (s, v, i) => i.disabled,
  ),
  _PermissionRule(
    rule: RuleIds.editing,
    available: false,
    automatic: false,
    matches: (s, v, i) => i.editing && !i.includeOtherSegments && i.previewId != s.id,
  ),
  _PermissionRule(
    rule: RuleIds.draft,
    available: false,
    automatic: false,
    matches: (s, v, i) => s.draft && i.previewId != s.id,
  ),
  _PermissionRule(
    rule: RuleIds.disabled,
    available: false,
    automatic: false,
    matches: (s, v, i) => effectivePolicy(s, i) == Policy.ignore || effectivePolicy(s, i) == Policy.mark,
  ),
  _PermissionRule(
    rule: RuleIds.cancelled,
    available: true,
    automatic: false,
    matches: (s, v, i) => v.excluded != null,
  ),
  _PermissionRule(
    rule: RuleIds.visitManual,
    available: true,
    automatic: false,
    matches: (s, v, i) => !v.auto,
  ),
  _PermissionRule(
    rule: RuleIds.manual,
    available: true,
    automatic: false,
    matches: (s, v, i) => effectivePolicy(s, i) == Policy.manual && v.manual == null,
  ),
  _PermissionRule(
    rule: RuleIds.automatic,
    available: true,
    automatic: true,
    matches: (s, v, i) => true,
  ),
];

/// 计算单个片段本轮的有效资格。
Eligibility eligibility(
  RuleSegment segment,
  Visit visit,
  RuleInput input, [
  List<String>? protectedBy,
]) {
  final matched = _eligibilityRules.firstWhere((rule) => rule.matches(segment, visit, input));
  if (matched.automatic && protectedBy != null && protectedBy.isNotEmpty) {
    return const Eligibility(rule: RuleIds.overlap, available: true, automatic: false);
  }
  return Eligibility(rule: matched.rule, available: matched.available, automatic: matched.automatic);
}
