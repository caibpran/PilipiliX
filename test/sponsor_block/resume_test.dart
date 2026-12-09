/// 暂停恢复偏好测试。
///
/// 移植自 BilibiliSponsorBlock/plugin `test/skipRuleResume.test.ts`（GPL-3.0）。
library;

import 'package:PiliPlus/services/sponsor_block/rule/engine.dart';
import 'package:PiliPlus/services/sponsor_block/rule/types.dart';
import 'package:flutter_test/flutter_test.dart';

int ms(num seconds) => (seconds * 1000).round();

RuleSegment seg(
  String id,
  num start,
  num end, {
  SegmentAction action = SegmentAction.skip,
  Policy policy = Policy.auto,
  bool draft = false,
}) => RuleSegment(
  id: id,
  start: ms(start),
  end: ms(end),
  action: action,
  policy: policy,
  draft: draft,
);

/// 与上游 `session()` 一致：输入变更在后续调用中持续累积。
class Session {
  Session({
    List<RuleSegment>? segments,
    String resumeAction = 'continue',
    String speedUpResumeAction = 'continue',
    bool speedUp = false,
    String? previewId,
  }) : input = RuleInput(
         timeMs: 0,
         segments: segments ?? [seg('A', 10, 30)],
         speedUp: speedUp,
         resumeAction: resumeAction,
         speedUpResumeAction: speedUpResumeAction,
         previewId: previewId,
         includeOtherSegments: false,
       );

  RuleInput input;
  RuleState state = emptyRuleState();

  RulePlan call({
    num? time,
    bool? paused,
    bool? waiting,
    RuleEvent event = const RuleEvent.time(),
  }) {
    input = input.copyWith(
      timeMs: time == null ? null : ms(time),
      paused: paused,
      waiting: waiting,
    );
    final plan = evaluateRules(state, input, event);
    state = plan.state;
    return plan;
  }
}

void main() {
  for (final resumeAction in ['continue', 'manual']) {
    test('paused entry resumes with $resumeAction policy', () {
      final step = Session(resumeAction: resumeAction);
      step(time: 0, paused: true, event: const RuleEvent.pause());
      step(time: 15, event: const RuleEvent.seek());
      final resumed = step(paused: false, event: const RuleEvent.resume());
      expect(resumed.seek?.timeMs, resumeAction == 'continue' ? ms(30) : isNull);
      expect(resumed.cards['A']!.phase, CardPhase.pending);
      expect(resumed.cards['A']!.clock.kind, CardClockKind.media);
      expect(resumed.cards['A']!.clock.boundary, 'end');
      expect(resumed.cards['A']!.clock.deadline, ms(30));
      expect(
        resumed.trace.any(
          (trace) =>
              trace.id == 'A' &&
              trace.rule == 'RESUME-ENTRY' &&
              trace.result == (resumeAction == 'manual' ? 'manual-for-this-visit' : 'follow-segment-policy'),
        ),
        isTrue,
      );
    });
  }

  test('resume preference runs on first unpaused observation, before playing may arrive', () {
    final step = Session(resumeAction: 'manual');
    step(time: 15, paused: true);
    expect(step(paused: false).seek, isNull);
    expect(step(event: const RuleEvent.resume()).seek, isNull);
    expect(step(time: 18, event: const RuleEvent.seek()).seek, isNull);
    expect(step(event: const RuleEvent.data()).seek, isNull);
    step(time: 35, event: const RuleEvent.seek());
    expect(step(time: 15, event: const RuleEvent.seek()).seek?.timeMs, ms(30));
  });

  test('paused entry that leaves before resume cannot suppress a later visit', () {
    final step = Session(resumeAction: 'manual');
    step(time: 15, paused: true, event: const RuleEvent.seek());
    step(time: 35, event: const RuleEvent.seek());
    expect(step(paused: false, event: const RuleEvent.resume()).seek, isNull);
    expect(step(time: 15, event: const RuleEvent.seek()).seek?.timeMs, ms(30));
  });

  for (final speedUpResumeAction in ['continue', 'manual']) {
    test('previously active speed resumes with $speedUpResumeAction policy', () {
      final step = Session(
        speedUp: true,
        speedUpResumeAction: speedUpResumeAction,
        resumeAction: 'manual',
      );
      expect(step(time: 15).speed, ['A']);
      step(paused: true, event: const RuleEvent.pause());
      final result = step(paused: false, event: const RuleEvent.resume());
      expect(result.speed, speedUpResumeAction == 'continue' ? ['A'] : isEmpty);
      expect(
        result.cards['A']!.phase,
        speedUpResumeAction == 'continue' ? CardPhase.speeding : CardPhase.speedPaused,
      );
    });
  }

  test('fast segment entered while paused uses entry preference, not speed resumption', () {
    final step = Session(
      speedUp: true,
      resumeAction: 'manual',
      speedUpResumeAction: 'continue',
    );
    step(time: 15, paused: true, event: const RuleEvent.seek());
    expect(step(paused: false, event: const RuleEvent.resume()).speed, isEmpty);
  });

  test('leaving a paused fast visit and entering another uses the new visit rule', () {
    final step = Session(
      speedUp: true,
      resumeAction: 'continue',
      speedUpResumeAction: 'manual',
    );
    step(time: 15);
    step(paused: true, event: const RuleEvent.pause());
    step(time: 35, event: const RuleEvent.seek());
    step(time: 15, event: const RuleEvent.seek());
    expect(step(paused: false, event: const RuleEvent.resume()).speed, ['A']);
  });

  test('buffering alone is not a video pause', () {
    final step = Session(
      speedUp: true,
      resumeAction: 'manual',
      speedUpResumeAction: 'manual',
    );
    step(time: 15);
    step(waiting: true, event: const RuleEvent.pause());
    expect(step(waiting: false, event: const RuleEvent.resume()).speed, ['A']);
  });

  test('actual pause followed by buffering retains preference until playback can run', () {
    final step = Session(resumeAction: 'manual');
    step(time: 15, paused: true);
    expect(step(paused: false, waiting: true).seek, isNull);
    expect(step(waiting: false, event: const RuleEvent.resume()).seek, isNull);
    expect(step().state.visits['A']!.auto, isFalse);
  });

  test('explicit skip still executes while paused', () {
    final step = Session(resumeAction: 'manual');
    step(time: 15, paused: true);
    expect(step(event: const RuleEvent(RuleEventKind.skip, id: 'A')).seek?.timeMs, ms(30));
    expect(
      step(time: 30, event: const RuleEvent(RuleEventKind.applied, ids: ['A'])).cards['A']!.phase,
      CardPhase.completed,
    );
  });

  test('explicit restart while paused survives polling and overrides manual-on-resume', () {
    final step = Session(
      speedUp: true,
      resumeAction: 'manual',
      speedUpResumeAction: 'manual',
    );
    step(time: 15);
    step(paused: true, event: const RuleEvent.pause());
    step(event: const RuleEvent(RuleEventKind.pauseSpeed, id: 'A'));
    step(event: const RuleEvent(RuleEventKind.resumeSpeed, id: 'A'));
    step();
    step();
    expect(step(paused: false, event: const RuleEvent.resume()).speed, ['A']);
  });

  test('resume preferences do not undo explicit cancellation or closure', () {
    for (final kind in [RuleEventKind.dismiss, RuleEventKind.deny, RuleEventKind.userRate]) {
      final step = Session(speedUp: true);
      step(time: 15);
      step(paused: true, event: const RuleEvent.pause());
      if (kind == RuleEventKind.userRate) {
        step(event: const RuleEvent(RuleEventKind.userRate, ids: ['A']));
      } else {
        step(event: RuleEvent(kind, id: 'A'));
      }
      final result = step(paused: false, event: const RuleEvent.resume());
      expect(result.speed, isEmpty);
      if (kind == RuleEventKind.dismiss) expect(result.cards['A'], isNull);
    }
  });

  test('overlapping members apply resume preference independently', () {
    final step = Session(
      resumeAction: 'manual',
      segments: [seg('A', 10, 30), seg('B', 15, 40)],
    );
    step(time: 20, paused: true);
    final result = step(paused: false, event: const RuleEvent.resume());
    expect(result.seek, isNull);
    expect(result.cards.values.map((card) => card.phase).toList(), [
      CardPhase.pending,
      CardPhase.pending,
    ]);
  });

  test('manual, mute, preview and completed states do not acquire a resume override', () {
    final step = Session(
      resumeAction: 'manual',
      speedUpResumeAction: 'manual',
      previewId: 'draft',
      segments: [
        seg('manual', 10, 30, policy: Policy.manual),
        seg('mute', 10, 30, action: SegmentAction.mute),
        seg('draft', 10, 30, draft: true),
      ],
    );
    step(time: 15, paused: true);
    final result = step(paused: false, event: const RuleEvent.resume());
    expect(result.seek?.ids, ['draft']);
    expect(result.mute, ['mute']);
    expect(result.trace.any((trace) => trace.rule.startsWith('RESUME-')), isFalse);
  });
}
