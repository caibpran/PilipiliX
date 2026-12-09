/// 用户显式动作。
///
/// 移植自 BilibiliSponsorBlock/plugin `src/content/skipRules/intents.ts`（GPL-3.0）。
library;

import 'package:PiliPlus/services/sponsor_block/rule/rules.dart';
import 'package:PiliPlus/services/sponsor_block/rule/types.dart';

typedef _CommandRule = void Function(RulePlan plan, RuleInput input, RuleEvent event);

final Map<RuleEventKind, _CommandRule> _commands = {
  RuleEventKind.dismiss: (plan, input, event) {
    plan.state.visits[event.id]!
      ..excluded = ExcludedReason.dismiss
      ..phase = null;
  },
  RuleEventKind.deny: (plan, input, event) {
    plan.state.visits[event.id]!
      ..excluded = ExcludedReason.cancel
      ..manual = null
      ..phase = CardPhase.pending;
  },
  RuleEventKind.undo: (plan, input, event) {
    _commands[RuleEventKind.deny]!(plan, input, event);
    plan.state.visits[event.id]!.excluded = ExcludedReason.undo;
    final target = input.segments.firstWhere((segment) => segment.id == event.id);
    if (target.action != SegmentAction.mute || event.forceSeek) {
      plan.seek = RuleSeek(timeMs: target.start, ids: [target.id], reason: 'undo');
    }
  },
  RuleEventKind.pauseSpeed: (plan, input, event) {
    plan.state.visits[event.id]!
      ..excluded = ExcludedReason.pauseSpeed
      ..phase = CardPhase.speedPaused;
  },
  RuleEventKind.allow: (plan, input, event) {
    plan.state.visits[event.id]!
      ..excluded = null
      ..auto = true
      ..phase = null;
  },
  RuleEventKind.resumeSpeed: (plan, input, event) {
    _commands[RuleEventKind.allow]!(plan, input, event);
    plan.state.visits[event.id]!.manual = ManualMode.speed;
  },
  RuleEventKind.skip: (plan, input, event) {
    final segment = input.segments.firstWhere((segment) => segment.id == event.id);
    if (segment.action == SegmentAction.mute && !event.forceSeek) {
      plan.state.visits[event.id]!
        ..excluded = null
        ..auto = true
        ..manual = ManualMode.mute
        ..phase = CardPhase.muted;
    } else {
      plan.seek = RuleSeek(timeMs: segment.end, ids: [segment.id], reason: 'skip');
    }
  },
};

/// 应用用户意向。`user-rate` 单独处理：一次迁移释放全部归属成员，且不重启同批同伴。
void applyUserIntent(RulePlan plan, RuleInput input, RuleEvent event) {
  if (event.kind == RuleEventKind.userRate) {
    for (final id in event.ids) {
      final visit = plan.state.visits[id];
      if (visit == null || !visit.inside) continue;
      visit
        ..excluded = ExcludedReason.userRate
        ..phase = CardPhase.speedPaused;
      plan.trace.add(RuleTrace(id, RuleIds.userRate, 'keep-user-rate'));
    }
    return;
  }
  if (event.hasId && input.segments.any((segment) => segment.id == event.id)) {
    plan.trace.add(RuleTrace(event.id!, RuleIds.explicit, event.kind.name));
    final command = _commands[event.kind];
    command?.call(plan, input, event);
  }
}

/// 卡片按钮与隐藏提示的快捷键共用同一主动作。
RuleEvent primaryAction(String id, Visit visit, {bool forceSeek = false}) {
  final RuleEventKind kind;
  if (visit.phase == CardPhase.preview) {
    kind = (visit.automatic == true && !forceSeek) ? RuleEventKind.deny : RuleEventKind.allow;
  } else if (!forceSeek && (visit.phase == CardPhase.completed || visit.phase == CardPhase.muted)) {
    kind = RuleEventKind.undo;
  } else {
    kind = RuleEventKind.skip;
  }
  return RuleEvent(kind, id: id, forceSeek: forceSeek);
}
