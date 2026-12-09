/// 提示卡片投影。
///
/// 移植自 BilibiliSponsorBlock/plugin `src/content/skipRules/cards.ts`（GPL-3.0）。
/// 表现层由执行计划派生，绝不反向影响播放状态。
library;

import 'package:PiliPlus/services/sponsor_block/rule/rules.dart';
import 'package:PiliPlus/services/sponsor_block/rule/types.dart';

/// 为单个片段生成卡片。
void projectSegment(RulePlan plan, RuleSegment segment, RuleInput input) {
  final visit = plan.state.visits[segment.id]!;
  final id = segment.id;
  final phase = visit.phase;
  if (phase == null) return;

  final int? deadline = phase == CardPhase.completed
      ? null
      : phase == CardPhase.preview
      ? segment.start
      : segment.end;

  plan.cards[id] = RuleCard(
    show: input.showNotices,
    clock: deadline == null
        ? const RuleCardClock.display()
        : RuleCardClock.media(
            deadline: deadline,
            boundary: phase == CardPhase.preview ? 'start' : 'end',
          ),
    visit: visit.number,
    phase: phase,
    deadline: deadline,
    automatic: visit.automatic,
  );

  final String rule;
  final String result;
  if (!input.showNotices) {
    rule = RuleIds.hidden;
    result = 'display-only-hidden';
  } else if (deadline == null) {
    rule = RuleIds.display;
    result = 'configured-display-duration';
  } else {
    rule = RuleIds.media;
    result = phase == CardPhase.preview ? 'until-start' : 'until-end';
  }
  plan.trace.add(RuleTrace(id, rule, result));
}
