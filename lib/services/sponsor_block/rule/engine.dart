/// 引擎编排。
///
/// 移植自 BilibiliSponsorBlock/plugin `src/content/skipRules/engine.ts`（GPL-3.0）。
/// 顺序即语义，**不可调换**：
/// 策略派生 → 经过 → 用户意向 → 重叠 → 恢复偏好 → 资格/执行 → 合并跳转 → 卡片。
library;

import 'package:PiliPlus/services/sponsor_block/rule/cards.dart';
import 'package:PiliPlus/services/sponsor_block/rule/intents.dart';
import 'package:PiliPlus/services/sponsor_block/rule/overlap.dart';
import 'package:PiliPlus/services/sponsor_block/rule/planner.dart';
import 'package:PiliPlus/services/sponsor_block/rule/playback.dart';
import 'package:PiliPlus/services/sponsor_block/rule/policy.dart';
import 'package:PiliPlus/services/sponsor_block/rule/resume.dart';
import 'package:PiliPlus/services/sponsor_block/rule/rules.dart';
import 'package:PiliPlus/services/sponsor_block/rule/types.dart';
import 'package:PiliPlus/services/sponsor_block/rule/visits.dart';

/// 纯函数求值：给定上一轮状态、本轮输入与事件，产出一份执行计划。
///
/// 不读取配置对象、DOM、网络或系统时钟。调用方负责保存 `plan.state`。
RulePlan evaluateRules(RuleState previous, RuleInput rawInput, RuleEvent event) {
  final input = prepareSegmentPolicies(rawInput);

  final visits = <String, Visit>{
    for (final entry in previous.visits.entries) entry.key: entry.value.copy(),
  };
  final plan = RulePlan(
    state: RuleState(
      timeMs: input.timeMs,
      visits: visits,
      reviews: Map<String, Review>.from(previous.reviews),
    ),
    trace: [for (final segment in input.segments) ...segment.policyTrace],
  );

  updateVisits(plan, input, event);
  applyUserIntent(plan, input, event);
  resolveOverlap(plan, input, event);
  applyResumePreferences(plan, input, event);

  for (final segment in input.segments) {
    final decision = eligibility(segment, visits[segment.id]!, input, plan.protectedBy[segment.id]);
    plan.trace.add(
      RuleTrace(
        segment.id,
        decision.rule,
        decision.automatic
            ? 'automatic'
            : decision.available
            ? 'manual'
            : 'excluded',
      ),
    );
    planSegmentPlayback(plan, segment, input, event, decision);
  }

  // —— 精彩点导航刻意独立于区间合并 ——
  final highlights = input.segments
      .where(
        (segment) =>
            segment.action == SegmentAction.poi &&
            segment.end > input.timeMs &&
            visits[segment.id]!.excluded == null &&
            !input.disabled &&
            (!input.editing || input.includeOtherSegments),
      )
      .toList()
    ..sort((a, b) => b.start.compareTo(a.start));

  plan.poi = _firstOrNull(highlights.where((segment) => segment.policy == Policy.manual))?.id;

  final automaticPoint = _firstOrNull(highlights.where((segment) => segment.policy == Policy.auto));
  final runnable = canAutomaticallyPlay(paused: input.paused, waiting: input.waiting);

  if (plan.seek == null && automaticPoint != null && runnable) {
    plan.seek = RuleSeek(timeMs: automaticPoint.end, ids: [automaticPoint.id], reason: 'skip');
    plan.trace.add(RuleTrace(automaticPoint.id, RuleIds.point, 'navigate-to-point'));
  }

  // —— 相邻授权区间合并跳转，绝不跨越正常内容间隙 ——
  if (plan.seek == null && runnable && !input.disabled) {
    final candidates = input.segments
        .where(
          (segment) =>
              segment.action == SegmentAction.skip &&
              segment.end > input.timeMs &&
              visits[segment.id]!.automatic == true &&
              visits[segment.id]!.phase != CardPhase.completed &&
              playbackMethod(segment, input) == 'seek',
        )
        .toList();

    final start = _firstOrNull(candidates.where((segment) => segment.contains(input.timeMs)));
    if (start != null) {
      final members = mergeSeek(start, candidates);
      final end = members.map((segment) => segment.end).reduce((a, b) => a > b ? a : b);
      plan.seek = RuleSeek(
        timeMs: end,
        ids: members.map((segment) => segment.id).toList(),
        reason: 'skip',
      );
      plan.trace.add(
        RuleTrace(start.id, RuleIds.merged, members.map((segment) => segment.id).join(',')),
      );
    }
  }

  for (final segment in input.segments) {
    projectSegment(plan, segment, input);
  }

  return plan;
}

T? _firstOrNull<T>(Iterable<T> items) {
  for (final item in items) {
    return item;
  }
  return null;
}
