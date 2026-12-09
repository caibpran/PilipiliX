/// 重叠片段保护测试。
///
/// 移植自 BilibiliSponsorBlock/plugin `test/skipRuleOverlap.test.ts`（GPL-3.0）。
library;

import 'package:PiliPlus/services/sponsor_block/rule/engine.dart';
import 'package:PiliPlus/services/sponsor_block/rule/types.dart';
import 'package:flutter_test/flutter_test.dart';

int ms(num seconds) => (seconds * 1000).round();

RuleSegment seg(
  String id,
  num start,
  num end, {
  Policy policy = Policy.auto,
  SegmentAction action = SegmentAction.skip,
}) => RuleSegment(
  id: id,
  start: ms(start),
  end: ms(end),
  action: action,
  policy: policy,
);

final a = seg('A', 10, 20);
final b = seg('B', 15, 30);

class Seq {
  Seq({List<RuleSegment>? segments, bool speedUp = true, bool paused = false})
    : base = RuleInput(
        timeMs: 0,
        segments: segments ?? [a, b],
        speedUp: speedUp,
        paused: paused,
        includeOtherSegments: false,
      );

  final RuleInput base;
  RuleState state = emptyRuleState();

  RulePlan call(
    num timeInSeconds, {
    RuleEvent event = const RuleEvent.time(),
    List<RuleSegment>? segments,
    bool? paused,
    bool? waiting,
    bool? disabled,
  }) {
    final input = base.copyWith(
      timeMs: ms(timeInSeconds),
      segments: segments,
      paused: paused,
      waiting: waiting,
      disabled: disabled,
    );
    final plan = evaluateRules(state, input, event);
    state = plan.state;
    return plan;
  }
}

/// 上游 `review()`：在 22 秒撤销 A，随后回到 10 秒。
Seq review({List<RuleSegment>? segments, bool speedUp = true, bool paused = false}) {
  final step = Seq(segments: segments, speedUp: speedUp, paused: paused);
  step(12);
  step(16);
  step(22);
  final undo = step(22, event: const RuleEvent(RuleEventKind.undo, id: 'A'));
  expect(undo.seek?.timeMs, ms(10));
  expect(undo.seek?.ids, ['A']);
  expect(undo.seek?.reason, 'undo');
  step(10, event: const RuleEvent.handoff());
  return step;
}

void main() {
  group('review constraints compose with each segment own visit', () {
    for (final paused in [false, true]) {
      test('undo at 22s survives returning outside B; paused=$paused', () {
        final step = review(paused: paused);
        final inside = step(16, event: const RuleEvent.seek());
        expect(inside.speed, isEmpty);
        expect(inside.protectedBy['B'], ['A']);
        expect(inside.state.visits['B']!.excluded, isNull);
        expect(inside.cards['B']!.phase, CardPhase.pending);
        expect(inside.cards['B']!.automatic, isFalse);

        expect(step(16, event: const RuleEvent.resume(), paused: false).speed, isEmpty);

        final end = step(20, paused: false);
        expect(end.speed, ['B']);
        expect(end.protectedBy, isEmpty);
        expect(end.state.reviews, isEmpty);
      });
    }

    test('an already active overlapping speed is released even when undo is clicked while paused', () {
      final step = Seq();
      step(12);
      step(16);
      step(22);
      expect(step(22, event: const RuleEvent.pause(), paused: true).cards['B']!.phase, CardPhase.speeding);
      final undo = step(22, event: const RuleEvent(RuleEventKind.undo, id: 'A'), paused: true);
      expect(undo.cards['B']!.phase, CardPhase.pending);
      expect(undo.speed, isEmpty);
    });

    test('instant skip resumes at the source end, without merging protected candidates earlier', () {
      final step = review(speedUp: false);
      expect(step(16).seek, isNull);
      expect(step(20).seek?.timeMs, ms(30));
      expect(step(20).seek?.ids, ['B']);
    });

    for (final kind in [RuleEventKind.dismiss, RuleEventKind.deny, RuleEventKind.pauseSpeed]) {
      test('B own ${kind.name} survives the end of A review', () {
        final step = review();
        step(16, event: RuleEvent(kind, id: 'B'));
        final end = step(20);
        expect(end.speed, isEmpty);
        expect(
          end.state.visits['B']!.excluded,
          kind == RuleEventKind.deny ? ExcludedReason.cancel : ExcludedReason.values.byName(kind.name),
        );
      });
    }

    test('closing A card does not interrupt the review, and leaving A releases B', () {
      final step = review();
      step(16, event: const RuleEvent(RuleEventKind.dismiss, id: 'A'));
      expect(step(18).speed, isEmpty);
      expect(step(22, event: const RuleEvent.seek()).speed, ['B']);
      expect(step(16, event: const RuleEvent.seek()).speed..sort(), ['A', 'B']);
    });

    test('explicit skip of protected B is immediate even paused', () {
      final step = review();
      final plan = step(16, event: const RuleEvent(RuleEventKind.skip, id: 'B'), paused: true);
      expect(plan.seek?.timeMs, ms(30));
      expect(plan.seek?.ids, ['B']);
    });

    for (final kind in [RuleEventKind.allow, RuleEventKind.resumeSpeed]) {
      test('explicit ${kind.name} overrides protection for this B visit only', () {
        final step = review();
        expect(step(16, event: RuleEvent(kind, id: 'B')).speed, ['B']);
        expect(step(17).speed, ['B']);
        step(12, event: const RuleEvent.seek());
        expect(step(16, event: const RuleEvent.seek()).speed, isEmpty);
      });
    }

    test('explicit restart of A ends its review, intrinsic disable still wins', () {
      final step = review();
      expect(step(16, event: const RuleEvent(RuleEventKind.allow, id: 'A')).speed..sort(), ['A', 'B']);
      expect(
        step(16, event: const RuleEvent(RuleEventKind.allow, id: 'B'), disabled: true).speed,
        isEmpty,
      );
    });

    test('a later undo is not bypassed by a peer restart from an earlier interaction', () {
      final step = review();
      expect(step(16, event: const RuleEvent(RuleEventKind.resumeSpeed, id: 'B')).speed, ['B']);
      expect(step(18, event: const RuleEvent(RuleEventKind.undo, id: 'A')).speed, isEmpty);
      step(10, event: const RuleEvent.handoff());
      expect(step(16).speed, isEmpty);
      expect(step(20).speed, ['B']);
    });

    for (final policy in Policy.values) {
      test('peer policy ${policy.name} retains its own behavior', () {
        final step = review(segments: [a, seg('B', 15, 30, policy: policy)]);
        final protectedPlan = step(16);
        expect(protectedPlan.protectedBy['B'], policy == Policy.auto ? ['A'] : isNull);
        expect(protectedPlan.state.visits['B']!.excluded, isNull);
        expect(protectedPlan.speed, isEmpty);
        expect(step(20).speed, policy == Policy.auto ? ['B'] : isEmpty);
      });
    }
  });

  group('overlap relation and review lifetime', () {
    final relation = <(num, num, bool)>[
      (10, 20, true),
      (12, 18, true),
      (5, 25, true),
      (5, 15, true),
      (15, 30, true),
      (0, 10, false),
      (20, 30, false),
      (25, 40, false),
    ];
    for (final (start, end, protectedPeer) in relation) {
      test('A [10,20), B [$start,$end): direct positive intersection=$protectedPeer', () {
        final step = Seq(segments: [a, seg('B', start, end)]);
        step(15, event: const RuleEvent(RuleEventKind.undo, id: 'A'));
        expect(step(15).protectedBy['B'], protectedPeer ? ['A'] : isNull);
      });
    }

    test('protection does not propagate via a protected peer to a third segment', () {
      final step = review(segments: [a, b, seg('C', 25, 40)]);
      expect(step(16).protectedBy['B'], ['A']);
      expect(step(16).protectedBy.containsKey('C'), isFalse);
      final end = step(20);
      expect(end.protectedBy, isEmpty);
      expect(step(26).speed..sort(), ['B', 'C']);
    });

    test('multiple explicit sources combine; input order cannot change the constraints', () {
      final segments = [a, seg('B', 12, 25), seg('C', 8, 30)];
      final orders = <List<RuleSegment>>[
        segments,
        [segments[2], segments[0], segments[1]],
        segments.reversed.toList(),
      ];
      for (final order in orders) {
        final step = Seq(segments: order);
        step(15, event: const RuleEvent(RuleEventKind.undo, id: 'A'));
        step(10, event: const RuleEvent.handoff());
        step(15, event: const RuleEvent(RuleEventKind.undo, id: 'B'));
        step(12, event: const RuleEvent.handoff());
        final both = step(15);
        expect(both.protectedBy['C'], ['A', 'B']);
        expect(both.speed, isEmpty);
        expect(step(20).protectedBy['C'], ['B']);
        expect(step(25).speed, ['C']);
      }
    });

    for (final change in ['shorten', 'remove']) {
      test('data $change of review source releases peers at the current position', () {
        final step = review();
        step(16);
        final segments = change == 'shorten' ? [seg('A', 10, 14), b] : [b];
        expect(step(16, event: const RuleEvent.data(), segments: segments).speed, ['B']);
      });
    }

    test('new overlapping data joins current protection without inheriting an exclusion', () {
      final step = review(segments: [a]);
      final plan = step(16, event: const RuleEvent.data(), segments: [a, b]);
      expect(plan.protectedBy['B'], ['A']);
      expect(plan.state.visits['B']!.excluded, isNull);
      expect(plan.speed, isEmpty);
    });

    test('failed return seek cannot leave indefinite protection outside its source', () {
      final step = Seq();
      step(22);
      expect(step(22, event: const RuleEvent(RuleEventKind.undo, id: 'A')).speed, isEmpty);
      expect(step(22).speed, ['B']);
    });

    test('pause and buffering preserve the source, without starting effects at its end', () {
      final step = review();
      expect(step(16, event: const RuleEvent.pause(), paused: true).protectedBy['B'], ['A']);
      expect(step(16, event: const RuleEvent.time(), waiting: true).speed, isEmpty);
      expect(step(20, event: const RuleEvent.seek(), paused: true).speed, isEmpty);
      expect(step(20, event: const RuleEvent.resume()).speed, ['B']);
    });

    test('undo mute constrains automatic mute only, while forced return protects skips', () {
      final segments = [
        seg('A', 10, 20, action: SegmentAction.mute),
        seg('B', 15, 30, action: SegmentAction.mute),
        seg('C', 15, 30),
      ];
      final step = Seq(segments: segments);
      step(16);
      final undo = step(16, event: const RuleEvent(RuleEventKind.undo, id: 'A'));
      expect(undo.seek, isNull);
      expect(undo.mute, isEmpty);
      expect(undo.speed, ['C']);
      expect(step(20).mute, ['B']);

      final forced = step(16, event: const RuleEvent(RuleEventKind.undo, id: 'A', forceSeek: true));
      expect(forced.protectedBy['C'], ['A']);
      expect(forced.seek?.timeMs, ms(10));
    });
  });
}
