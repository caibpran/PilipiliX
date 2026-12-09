/// 跳过规则契约测试。
///
/// 逐条移植自 BilibiliSponsorBlock/plugin `test/skipRules.test.ts`（GPL-3.0）。
/// 时间单位改为毫秒，断言与用例名保持与上游一致，便于双向核对。
library;

import 'package:PiliPlus/services/sponsor_block/rule/engine.dart';
import 'package:PiliPlus/services/sponsor_block/rule/rules.dart';
import 'package:PiliPlus/services/sponsor_block/rule/types.dart';
import 'package:flutter_test/flutter_test.dart';

int ms(num seconds) => (seconds * 1000).round();

RuleSegment seg(
  String id,
  num start,
  num end, {
  Policy policy = Policy.auto,
  SegmentAction action = SegmentAction.skip,
  bool draft = false,
}) => RuleSegment(
  id: id,
  start: ms(start),
  end: ms(end),
  action: action,
  policy: policy,
  draft: draft,
);

/// 执行器：等价于上游的 `sequence()`，保持上一轮状态并逐步推进。
class Steps {
  Steps({
    List<RuleSegment>? segments,
    bool speedUp = false,
    num previewLead = 0,
    bool showNotices = true,
    bool editing = false,
  }) : base = RuleInput(
         timeMs: 0,
         segments: segments ?? [seg('A', 10, 20)],
         speedUp: speedUp,
         previewLeadMs: ms(previewLead),
         showNotices: showNotices,
         editing: editing,
         includeOtherSegments: false,
       );

  final RuleInput base;
  RuleState state = emptyRuleState();

  RulePlan call(
    num timeInSeconds, {
    RuleEvent event = const RuleEvent.time(),
    RuleInput Function(RuleInput input)? change,
  }) {
    var input = base.copyWith(timeMs: ms(timeInSeconds));
    if (change != null) input = change(input);
    final plan = evaluateRules(state, input, event);
    state = plan.state;
    return plan;
  }
}

bool hasTrace(RulePlan plan, String id, String rule, String result) =>
    plan.trace.any((trace) => trace.id == id && trace.rule == rule && trace.result == result);

void main() {
  group('skip rule contract', () {
    for (final from in [5, 25]) {
      test('outside→inside from $from follows policy independent of direction', () {
        final step = Steps();
        step(from);
        expect(step(15, event: const RuleEvent.seek()).seek?.timeMs, ms(20));
      });
    }

    test('inside→inside preserves a manual entry, even if the entry setting changes', () {
      final step = Steps();
      step(5);
      expect(step(12, event: const RuleEvent.seek(), change: (i) => i.copyWith(skipOnEntry: false)).seek, isNull);
      expect(step(18, event: const RuleEvent.seek()).seek, isNull);
    });

    test('one seek is inside→inside for A and outside→inside for B', () {
      final step = Steps(
        segments: [seg('A', 10, 30, policy: Policy.manual), seg('B', 20, 40)],
      );
      step(15);
      final result = step(25, event: const RuleEvent.seek());
      expect(result.seek?.ids, ['B']);
      expect(hasTrace(result, 'A', RuleIds.within, 'preserve-visit'), isTrue);
    });

    test('pause retains only the final eligible entry, without auto operations', () {
      final step = Steps();
      step(5);
      expect(step(12, event: const RuleEvent.seek(), change: (i) => i.copyWith(paused: true)).seek, isNull);
      step(18, event: const RuleEvent.seek(), change: (i) => i.copyWith(paused: true));
      expect(step(18, event: const RuleEvent.resume()).seek?.timeMs, ms(20));
    });

    test('pause outside→inside→outside does not skip on resume', () {
      final step = Steps();
      step(5);
      step(12, event: const RuleEvent.seek(), change: (i) => i.copyWith(paused: true));
      step(22, event: const RuleEvent.seek(), change: (i) => i.copyWith(paused: true));
      expect(step(22, event: const RuleEvent.resume()).seek, isNull);
    });

    test('dismiss lasts for one visit, surviving data refresh and inside seeks', () {
      final step = Steps(speedUp: true);
      step(12);
      expect(step(12, event: const RuleEvent(RuleEventKind.dismiss, id: 'A')).speed, isEmpty);
      expect(step(15, event: const RuleEvent.data()).cards, isEmpty);
      expect(step(18, event: const RuleEvent.seek()).speed, isEmpty);
      step(25, event: const RuleEvent.seek());
      expect(step(15, event: const RuleEvent.seek()).speed, ['A']);
    });

    test('dismissed preview excludes the upcoming visit, not every future visit', () {
      final step = Steps(previewLead: 3);
      expect(step(8).cards['A']!.phase, CardPhase.preview);
      step(8, event: const RuleEvent(RuleEventKind.dismiss, id: 'A'));
      expect(step(10).seek, isNull);
      step(21);
      expect(step(12, event: const RuleEvent.seek()).seek?.timeMs, ms(20));
    });

    test('explicit skip is immediate even with speedup and paused video', () {
      final step = Steps(speedUp: true);
      step(12, change: (i) => i.copyWith(paused: true));
      expect(
        step(12, event: const RuleEvent(RuleEventKind.skip, id: 'A'), change: (i) => i.copyWith(paused: true)).seek?.timeMs,
        ms(20),
      );
    });

    test('undo returns segment start and does not auto skip again', () {
      final step = Steps();
      step(15);
      step(20, event: const RuleEvent(RuleEventKind.applied, ids: ['A']));
      expect(step(20, event: const RuleEvent(RuleEventKind.undo, id: 'A')).seek?.timeMs, ms(10));
      expect(step(10, event: const RuleEvent.handoff()).seek, isNull);
    });

    test('editing excludes other segments unless the user includes them', () {
      final step = Steps(editing: true);
      expect(step(12).seek, isNull);
      expect(
        step(12, event: const RuleEvent.data(), change: (i) => i.copyWith(includeOtherSegments: true)).seek?.timeMs,
        ms(20),
      );
    });

    test('draft is only automatically executed as the explicitly selected preview', () {
      final step = Steps(segments: [seg('A', 10, 20, draft: true)]);
      expect(step(12).seek, isNull);
      expect(
        step(12, event: const RuleEvent.data(), change: (i) => i.copyWith(previewId: 'A')).seek?.timeMs,
        ms(20),
      );
    });

    test('adjacent speedup keeps rate demand continuous and cards independent', () {
      final step = Steps(speedUp: true, segments: [seg('A', 10, 20), seg('B', 20, 30)]);
      expect(step(12).speed, ['A']);
      final next = step(20);
      expect(next.speed, ['B']);
      expect(next.cards['A']!.phase, CardPhase.completed);
      expect(next.cards['B']!.phase, CardPhase.speeding);
    });

    test('overlap dismissal removes only the cancelled member', () {
      final step = Steps(speedUp: true, segments: [seg('A', 10, 30), seg('B', 15, 20)]);
      step(16);
      final result = step(16, event: const RuleEvent(RuleEventKind.dismiss, id: 'A'));
      expect(result.speed, ['B']);
      expect(result.cards['A'], isNull);
      expect(step(20).speed, isEmpty);
    });

    test('manual mute inside automatic speedup never mutes by itself', () {
      final step = Steps(
        speedUp: true,
        segments: [seg('A', 10, 30), seg('M', 12, 18, policy: Policy.manual, action: SegmentAction.mute)],
      );
      final plan = step(15);
      expect(plan.speed, ['A']);
      expect(plan.mute, isEmpty);
      expect(plan.cards['M']!.phase, CardPhase.pending);
    });

    test('normal gaps are not merged', () {
      final step = Steps(segments: [seg('A', 10, 20), seg('B', 20.1, 30)]);
      expect(step(12).seek?.timeMs, ms(20));
    });

    for (final first in Policy.values) {
      for (final second in Policy.values) {
        test('adjacent policies ${first.name} → ${second.name}', () {
          final step = Steps(segments: [seg('A', 10, 20, policy: first), seg('B', 20, 30, policy: second)]);
          final plan = step(12);
          expect(
            plan.seek?.timeMs,
            first == Policy.auto ? (second == Policy.auto ? ms(30) : ms(20)) : isNull,
          );
          expect(
            plan.cards['A'] != null,
            first == Policy.auto || first == Policy.manual,
          );
        });
      }
    }

    test('pure evaluation does not mutate input state', () {
      final state = emptyRuleState();
      final plan = evaluateRules(
        state,
        RuleInput(timeMs: ms(12), segments: [seg('A', 10, 20)]),
        const RuleEvent.time(),
      );
      expect(plan.seek?.timeMs, ms(20));
      expect(state.visits, isEmpty);
    });
  });

  test('manual mute remains active and undo does not move progress', () {
    final step = Steps(segments: [seg('M', 10, 30, policy: Policy.manual, action: SegmentAction.mute)]);
    step(12);
    expect(step(12, event: const RuleEvent(RuleEventKind.skip, id: 'M')).mute, ['M']);
    expect(step(14).mute, ['M']);
    final cancelled = step(14, event: const RuleEvent(RuleEventKind.undo, id: 'M'));
    expect(cancelled.mute, isEmpty);
    expect(cancelled.seek, isNull);
    expect(step(16).mute, isEmpty);
  });

  test('only explicit force-seek on a mute card moves the progress', () {
    final step = Steps(segments: [seg('M', 10, 30, policy: Policy.manual, action: SegmentAction.mute)]);
    expect(
      step(12, event: const RuleEvent(RuleEventKind.skip, id: 'M', forceSeek: true)).seek?.timeMs,
      ms(30),
    );
  });

  test('previews update their automatic state in place when cancelled', () {
    final step = Steps(previewLead: 3);
    final first = step(8).cards['A']!;
    expect(first.automatic, isTrue);
    final cancelled = step(8, event: const RuleEvent(RuleEventKind.deny, id: 'A')).cards['A']!;
    expect(cancelled.automatic, isFalse);
    expect(cancelled.visit, first.visit);
    expect(step(10).seek, isNull);
  });

  test('highlights use navigation without becoming merged skip intervals', () {
    final point = seg('P', 25, 25, policy: Policy.manual, action: SegmentAction.poi);
    expect(Steps(segments: [point]).call(0).poi, 'P');
    final automatic = seg('P', 25, 25, action: SegmentAction.poi);
    expect(Steps(segments: [automatic]).call(0).seek?.timeMs, ms(25));
  });

  test('updated shorter intervals stop contributing speed immediately', () {
    final step = Steps(speedUp: true, segments: [seg('A', 10, 60)]);
    expect(step(25).speed, ['A']);
    final refreshed = step(
      25,
      event: const RuleEvent.data(),
      change: (i) => i.copyWith(segments: [seg('A', 10, 20)]),
    );
    expect(refreshed.speed, isEmpty);
    expect(refreshed.cards['A']!.phase, CardPhase.completed);
  });

  test('waiting cannot advance a future mute interval on wall time', () {
    final step = Steps(
      speedUp: true,
      segments: [seg('A', 10, 60), seg('M', 20, 30, action: SegmentAction.mute)],
    );
    step(15);
    for (var i = 0; i < 10; i++) {
      expect(
        step(15, event: const RuleEvent.time(), change: (input) => input.copyWith(waiting: true)).mute,
        isEmpty,
      );
    }
    expect(step(21, event: const RuleEvent.resume()).mute, ['M']);
  });

  test('closing isolated editing does not immediately skip the inspected content', () {
    final step = Steps(editing: true);
    step(15);
    expect(
      step(15, event: const RuleEvent.editEnd(), change: (i) => i.copyWith(editing: false)).seek,
      isNull,
    );
    expect(step(16, change: (i) => i.copyWith(editing: false)).seek, isNull);
    step(25, event: const RuleEvent.seek(), change: (i) => i.copyWith(editing: false));
    expect(
      step(15, event: const RuleEvent.seek(), change: (i) => i.copyWith(editing: false)).seek?.timeMs,
      ms(20),
    );
  });

  test('undo of merged overlap returns to the selected segment without another member re-skipping', () {
    final step = Steps(segments: [seg('A', 10, 30), seg('B', 20, 40)]);
    step(15);
    step(40, event: const RuleEvent(RuleEventKind.applied, ids: ['A', 'B']));
    expect(step(40, event: const RuleEvent(RuleEventKind.undo, id: 'B')).seek?.timeMs, ms(20));
    expect(step(20, event: const RuleEvent.handoff()).seek, isNull);
    expect(step(25).seek, isNull);
  });

  test('global card visibility composes with skipping and clocks without excluding a visit', () {
    final step = Steps(showNotices: false);
    final hidden = step(12);
    expect(hidden.seek?.timeMs, ms(20));
    expect(hidden.cards['A']!.show, isFalse);
    expect(hidden.cards['A']!.clock.kind, CardClockKind.media);
    expect(hidden.cards['A']!.clock.boundary, 'end');
    expect(hidden.cards['A']!.clock.deadline, ms(20));
    expect(hidden.state.visits['A']!.excluded, isNull);
    final completed = step(20, event: const RuleEvent(RuleEventKind.applied, ids: ['A']));
    expect(completed.cards['A']!.clock.kind, CardClockKind.display);
    expect(
      step(20, event: const RuleEvent.data(), change: (i) => i.copyWith(showNotices: true)).cards['A']!.show,
      isTrue,
    );
  });

  test('user rate change releases overlapping speed members in one transition', () {
    final step = Steps(speedUp: true, segments: [seg('A', 10, 30), seg('B', 15, 40)]);
    expect(step(16).speed, ['A', 'B']);
    final changed = step(16, event: const RuleEvent(RuleEventKind.userRate, ids: ['A', 'B']));
    expect(changed.speed, isEmpty);
    expect(changed.state.visits['A']!.excluded, ExcludedReason.userRate);
    expect(changed.state.visits['B']!.excluded, ExcludedReason.userRate);
    expect(step(19, event: const RuleEvent.seek()).speed, isEmpty);
    expect(step(19, event: const RuleEvent.resume()).speed, isEmpty);
    step(45, event: const RuleEvent.seek());
    expect(step(16, event: const RuleEvent.seek()).speed, ['A', 'B']);
  });

  for (final action in [SegmentAction.skip, SegmentAction.mute]) {
    test('undo protects active overlapping ${action.name} before any effects are projected', () {
      final step = Steps(
        speedUp: true,
        segments: [seg('A', 10, 30, action: action), seg('B', 15, 40, action: action)],
      );
      step(16);
      final undo = step(16, event: const RuleEvent(RuleEventKind.undo, id: 'B'));
      expect(undo.speed, isEmpty);
      expect(undo.mute, isEmpty);
      expect(undo.cards['A']!.phase, CardPhase.pending);
      expect(undo.cards['B']!.phase, CardPhase.pending);
    });
  }

  test('pause and entry preference remain independent restrictions', () {
    final step = Steps(speedUp: true);
    step(0);
    expect(
      step(12, event: const RuleEvent.seek(), change: (i) => i.copyWith(paused: true, skipOnEntry: false)).speed,
      isEmpty,
    );
    expect(step(12, event: const RuleEvent.resume()).speed, isEmpty);
    expect(step(12, event: const RuleEvent(RuleEventKind.resumeSpeed, id: 'A')).speed, ['A']);
  });

  test('clock descriptors derive from card phase, not the playback method', () {
    for (final speedUp in [false, true]) {
      final step = Steps(speedUp: speedUp, previewLead: 3);
      expect(step(8).cards['A']!.clock.kind, CardClockKind.media);
      expect(step(8).cards['A']!.clock.boundary, 'start');
      expect(step(8).cards['A']!.clock.deadline, ms(10));
      final paused = step(12, event: const RuleEvent.pause(), change: (i) => i.copyWith(paused: true));
      expect(paused.cards['A']!.clock.kind, CardClockKind.media);
      expect(paused.cards['A']!.clock.boundary, 'end');
      expect(paused.cards['A']!.clock.deadline, ms(20));
      expect(
        step(20, event: const RuleEvent(RuleEventKind.applied, ids: ['A'])).cards['A']!.clock.kind,
        CardClockKind.display,
      );
    }
  });
}
