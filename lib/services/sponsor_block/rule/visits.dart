/// 「本次经过」状态机。
///
/// 移植自 BilibiliSponsorBlock/plugin `src/content/skipRules/visits.ts`（GPL-3.0）。
/// 位置变化定义经过；执行方式与卡片外观不参与经过判定。
library;

import 'package:PiliPlus/services/sponsor_block/rule/rules.dart';
import 'package:PiliPlus/services/sponsor_block/rule/types.dart';

/// 更新每个片段的进入/离开状态，并接收执行成功反馈。
void updateVisits(RulePlan plan, RuleInput input, RuleEvent event) {
  final visits = plan.state.visits;
  final known = input.segments.map((segment) => segment.id).toSet();

  for (final entry in visits.entries) {
    if (known.contains(entry.key)) continue;
    final visit = entry.value;
    // 数据缺失的片段不能继续拥有播放效果；同轮用户意向在其复现时保留。
    if (visit.contains(input.timeMs)) {
      visit.phase = null;
    } else {
      visit
        ..phase = null
        ..inside = false
        ..entered = false
        ..excluded = null
        ..overlapOverride = false;
    }
  }

  final applied = event.kind == RuleEventKind.applied ? event.ids.toSet() : const <String>{};

  for (final segment in input.segments) {
    final inside = segment.contains(input.timeMs);
    var visit = visits[segment.id];
    if (visit == null) {
      visit = Visit(start: segment.start, end: segment.end);
      visits[segment.id] = visit;
    }

    if (inside && !visit.inside && !applied.contains(segment.id)) {
      final upcoming = !visit.entered ? visit.excluded : null;
      final allow = event.kind != RuleEventKind.seek || input.skipOnEntry;
      visit = Visit(
        number: visit.number + 1,
        inside: true,
        entered: true,
        auto: allow,
        excluded: upcoming,
        start: segment.start,
        end: segment.end,
      );
      visits[segment.id] = visit;
      plan.trace.add(
        RuleTrace(segment.id, RuleIds.enter, allow ? 'evaluate-policy' : 'manual-entry'),
      );
    } else if (inside && event.kind == RuleEventKind.seek) {
      plan.trace.add(RuleTrace(segment.id, RuleIds.within, 'preserve-visit'));
    }

    if (!inside && visit.inside) {
      final naturalEnd = event.kind != RuleEventKind.seek && input.timeMs >= segment.end;
      final phase = naturalEnd &&
              (visit.phase == CardPhase.speeding || visit.phase == CardPhase.muted)
          ? CardPhase.completed
          : visit.phase == CardPhase.completed
          ? CardPhase.completed
          : null;
      visit
        ..phase = phase
        ..excluded = null
        ..manual = null
        ..overlapOverride = false
        ..entered = false
        ..auto = true;
      plan.trace.add(
        RuleTrace(
          segment.id,
          RuleIds.leave,
          visit.phase == CardPhase.completed ? 'completed' : 'left-without-completion',
        ),
      );
    }

    if (!inside && !visit.entered && input.timeMs >= segment.end) {
      visit.excluded = null;
    }
    if (event.kind == RuleEventKind.editEnd && inside) {
      visit.auto = false;
    }

    visit
      ..inside = inside
      ..start = segment.start
      ..end = segment.end;

    if (applied.contains(segment.id)) {
      visit
        ..number = visit.number == 0 ? 1 : visit.number
        ..phase = CardPhase.completed
        ..auto = false;
      plan.trace.add(RuleTrace(segment.id, RuleIds.applied, 'completed'));
    }
  }
}

extension on Visit {
  bool contains(int timeMs) => timeMs >= start && timeMs < end;
}
