/// 播放状态迁移与策略映射测试。
///
/// 移植自 BilibiliSponsorBlock/plugin `test/rulePlayback.test.ts`、
/// `test/skipRulePreferences.test.ts`（GPL-3.0）。
library;

import 'package:PiliPlus/services/sponsor_block/rule/intents.dart';
import 'package:PiliPlus/services/sponsor_block/rule/playback.dart';
import 'package:PiliPlus/services/sponsor_block/rule/policy.dart';
import 'package:PiliPlus/services/sponsor_block/rule/preferences.dart';
import 'package:PiliPlus/services/sponsor_block/rule/rules.dart';
import 'package:PiliPlus/services/sponsor_block/rule/types.dart';
import 'package:flutter_test/flutter_test.dart';

RulePlan _plan({required bool retainSpeed, required bool retainMute, List<String> speed = const [], List<String> mute = const []}) {
  final plan = RulePlan(state: emptyRuleState(), trace: []);
  plan.retain
    ..speed = retainSpeed
    ..mute = retainMute;
  plan.speed.addAll(speed);
  plan.mute.addAll(mute);
  return plan;
}

void main() {
  for (final muted in [false, true]) {
    test('shared playback restores the original speed and mute=$muted after overlapping effects', () {
      final original = PlaybackState(rate: 1.5, muted: muted);
      final active = _plan(retainSpeed: true, retainMute: true, speed: ['A'], mute: ['B']);
      final running = transitionPlayback(original, active, running: true, configuredRate: 4);
      expect(running.rate, 4);
      expect(running.muted, isTrue);

      for (final stopped in [(paused: true, waiting: false), (paused: false, waiting: true)]) {
        final running2 = PlaybackState(rate: running.rate, muted: running.muted, speed: running.speed, mute: running.mute);
        final kept = transitionPlayback(
          running2,
          active,
          running: !(stopped.paused || stopped.waiting),
          configuredRate: 8,
        );
        expect(kept.rate, running.rate);
        expect(kept.muted, running.muted);
        expect(kept.speed, isNotNull);

        final untouched = transitionPlayback(
          original,
          active,
          running: !(stopped.paused || stopped.waiting),
          configuredRate: 4,
        );
        expect(untouched.rate, original.rate);
        expect(untouched.muted, original.muted);
        expect(untouched.speed, isNull);

        final idle = _plan(retainSpeed: false, retainMute: false);
        final restored = transitionPlayback(
          running2,
          idle,
          running: !(stopped.paused || stopped.waiting),
          configuredRate: 4,
        );
        expect(restored.rate, original.rate);
        expect(restored.muted, original.muted);
        expect(restored.speed, isNull);
        expect(restored.mute, isNull);
      }

      final idle = _plan(retainSpeed: false, retainMute: false);
      final release = transitionPlayback(
        PlaybackState(rate: running.rate, muted: running.muted, speed: running.speed, mute: running.mute),
        idle,
        running: true,
        configuredRate: 4,
      );
      expect(release.rate, original.rate);
      expect(release.muted, original.muted);
      expect(release.speed, isNull);
      expect(release.mute, isNull);
    });
  }

  test('releasing effects preserves a user rate and unmute', () {
    final active = _plan(retainSpeed: true, retainMute: true, speed: ['A'], mute: ['B']);
    final owned = transitionPlayback(
      const PlaybackState(rate: 1, muted: false),
      active,
      running: true,
      configuredRate: 4,
    );
    final idle = _plan(retainSpeed: false, retainMute: false);
    final result = transitionPlayback(
      PlaybackState(rate: 2, muted: false, speed: owned.speed, mute: owned.mute),
      idle,
      running: true,
      configuredRate: 4,
    );
    expect(result.rate, 2);
    expect(result.muted, isFalse);
    expect(result.speed, isNull);
    expect(result.mute, isNull);
  });

  const cases = <(CardPhase, bool, bool, RuleEventKind)>[
    (CardPhase.preview, true, false, RuleEventKind.deny),
    (CardPhase.preview, false, false, RuleEventKind.allow),
    (CardPhase.preview, true, true, RuleEventKind.allow),
    (CardPhase.pending, false, false, RuleEventKind.skip),
    (CardPhase.speeding, true, false, RuleEventKind.skip),
    (CardPhase.speedPaused, false, false, RuleEventKind.skip),
    (CardPhase.completed, false, false, RuleEventKind.undo),
    (CardPhase.muted, true, false, RuleEventKind.undo),
    (CardPhase.muted, true, true, RuleEventKind.skip),
  ];
  for (final (phase, automatic, forceSeek, kind) in cases) {
    test('primary action for ${phase.name} automatic=$automatic forceSeek=$forceSeek is ${kind.name}', () {
      final visit = Visit(phase: phase, automatic: automatic);
      final action = primaryAction('A', visit, forceSeek: forceSeek);
      expect(action.kind, kind);
      expect(action.id, 'A');
      expect(action.forceSeek, forceSeek);
    });
  }

  test('global speed option keeps instant exceptions for short segments and drafts', () {
    const speedUp = RuleInput(timeMs: 0, segments: [], speedUp: true);
    const base = RuleSegment(
      id: 'A',
      start: 10000,
      end: 20000,
      action: SegmentAction.skip,
      policy: Policy.auto,
    );
    expect(playbackMethod(base, speedUp), 'speed');
    expect(
      playbackMethod(
        const RuleSegment(id: 'A', start: 10000, end: 10400, action: SegmentAction.skip, policy: Policy.auto),
        speedUp,
      ),
      'seek',
    );
    expect(
      playbackMethod(
        const RuleSegment(id: 'A', start: 10000, end: 20000, action: SegmentAction.skip, policy: Policy.auto, draft: true),
        speedUp,
      ),
      'seek',
    );
    expect(
      playbackMethod(
        const RuleSegment(id: 'A', start: 10000, end: 20000, action: SegmentAction.mute, policy: Policy.auto),
        speedUp,
      ),
      'mute',
    );
  });

  const rateCases = <(double, double, double)>[
    (1, 4, 4),
    (4, 4, 8),
    (8, 4, 8),
    (10, 10, 16),
    (1, double.nan, 2),
  ];
  for (final (original, configured, expected) in rateCases) {
    test('rate policy preserves existing behavior: baseline $original, configured $configured -> $expected', () {
      expect(speedUpTarget(original, configured), expected);
    });
  }

  test('source policies compose in the existing order and explain overrides', () {
    const context = PolicyContext(
      id: 'A',
      categoryPolicy: Policy.manual,
      action: SegmentAction.skip,
      videoHasMusic: true,
      categoryHasFullLabel: true,
      hidden: false,
      externalSource: false,
    );
    const settings = PolicySettings(
      autoSkipOnMusicVideos: true,
      manualSkipOnFullVideo: true,
      muteSegments: true,
    );
    final result = resolveSegmentPolicy(context, settings);
    expect(result.policy, Policy.manual);
    expect(
      result.trace.map((trace) => (trace.rule, trace.result)).toList(),
      [(RuleIds.music, 'auto'), (RuleIds.fullVideo, 'manual')],
    );
    expect(
      resolveSegmentPolicy(
        const PolicyContext(
          id: 'A',
          categoryPolicy: Policy.manual,
          action: SegmentAction.skip,
          videoHasMusic: true,
          categoryHasFullLabel: true,
          hidden: true,
          externalSource: false,
        ),
        settings,
      ).policy,
      Policy.ignore,
    );
  });

  test('only existing preferences map into configurable engine inputs', () {
    const preferences = SponsorBlockPreferences(
      enableSpeedUp: true,
      skipOnSeekToSegment: false,
      skipNoticeDurationBeforeMs: 7000,
      dontShowNotice: true,
      previewIncludeOtherSegments: true,
    );
    final input = applyRulePreferences(
      const RuleInput(timeMs: 0, segments: []),
      preferences,
    );
    expect(input.speedUp, isTrue);
    expect(input.resumeAction, 'continue');
    expect(input.speedUpResumeAction, 'continue');
    expect(input.skipOnEntry, isFalse);
    expect(input.previewLeadMs, 0);
    expect(input.showNotices, isFalse);
    expect(input.includeOtherSegments, isTrue);
  });

  test('advance notice maps configured lead into milliseconds', () {
    const preferences = SponsorBlockPreferences(advanceSkipNotice: true, skipNoticeDurationBeforeMs: 7000);
    final input = applyRulePreferences(const RuleInput(timeMs: 0, segments: []), preferences);
    expect(input.previewLeadMs, 7000);
  });
}
