/// 执行方式判定与播放状态迁移。
///
/// 移植自 BilibiliSponsorBlock/plugin `src/content/skipRules/playback.ts`（GPL-3.0）。
///
/// 本文件是「效果所有权」的唯一权威：倍速与静音的恢复条件必须逐字保持，
/// 否则会出现「跳完视频永久 2 倍速 / 永久静音」的高频缺陷。
library;

import 'dart:math' as math;

import 'package:PiliPlus/services/sponsor_block/rule/rules.dart';
import 'package:PiliPlus/services/sponsor_block/rule/types.dart';

/// 倍速模式判定阈值：短于该值的片段不足以倍速，改为直接跳转。
const int _minSpeedUpDurationMs = 500;

/// 执行方式。与「本次经过是否允许自动执行」相互独立。
String playbackMethod(RuleSegment segment, RuleInput input) {
  if (segment.action == SegmentAction.mute) return 'mute';
  return input.speedUp && segment.durationMs >= _minSpeedUpDurationMs && !segment.draft ? 'speed' : 'seek';
}

/// 暂停或缓冲时不允许新起自动动作。
bool canAutomaticallyPlay({required bool paused, required bool waiting}) => !paused && !waiting;

/// 目标倍速。保留插件的等基准特例：配置速率与当前速率几乎相等时按 `原速 + 配置` 计算。
double speedUpTarget(double original, double configuredRate) {
  final raw = (configuredRate == 0 || configuredRate.isNaN) ? 2.0 : configuredRate;
  final configured = math.min(16.0, math.max(1.1, raw));
  final target = (configured - original).abs() <= 0.05
      ? original + configured
      : math.max(configured, original);
  return math.min(16.0, target);
}

/// 在投影任何卡片之前决定经过阶段与生效效果。
void planSegmentPlayback(
  RulePlan plan,
  RuleSegment segment,
  RuleInput input,
  RuleEvent event,
  Eligibility decision,
) {
  final visit = plan.state.visits[segment.id]!;
  final id = segment.id;
  visit.automatic = decision.automatic;

  if (!decision.available) {
    visit.phase = null;
    return;
  }

  final canRun = canAutomaticallyPlay(paused: input.paused, waiting: input.waiting);

  if (visit.inside && visit.phase != CardPhase.completed) {
    final method = playbackMethod(segment, input);

    if (!canRun && decision.automatic) {
      plan.trace.add(RuleTrace(id, RuleIds.paused, 'wait-for-playback'));
    }

    if (decision.automatic && canRun) {
      visit.phase = switch (method) {
        'mute' => CardPhase.muted,
        'speed' => CardPhase.speeding,
        _ => CardPhase.pending,
      };
      plan.trace.add(RuleTrace(id, _methodRule(method), method));
    } else if (!canRun &&
        decision.automatic &&
        ((visit.phase == CardPhase.speeding && method == 'speed') ||
            (visit.phase == CardPhase.muted && method == 'mute'))) {
      // 仅保留当前片段与设置仍允许的效果，不主动变更阶段。
    } else if (visit.excluded == ExcludedReason.pauseSpeed ||
        visit.excluded == ExcludedReason.userRate) {
      visit.phase = CardPhase.speedPaused;
    } else if (visit.phase != CardPhase.muted || event.kind != RuleEventKind.skip) {
      visit.phase = CardPhase.pending;
    }

    if (visit.phase == CardPhase.speeding) plan.retain.speed = true;
    if (visit.phase == CardPhase.muted) plan.retain.mute = true;
    if (canRun && visit.phase == CardPhase.speeding) plan.speed.add(id);
    if (canRun && visit.phase == CardPhase.muted) plan.mute.add(id);
  } else if (!visit.inside && input.timeMs < segment.start) {
    visit.phase =
        input.previewLeadMs > 0 &&
            segment.start - input.timeMs <= input.previewLeadMs &&
            segment.policy == Policy.auto
        ? CardPhase.preview
        : null;
    if (visit.phase == CardPhase.preview) {
      plan.trace.add(RuleTrace(id, RuleIds.preview, 'before-start'));
    }
  }
}

String _methodRule(String method) => switch (method) {
  'mute' => RuleIds.mute,
  'speed' => RuleIds.speed,
  _ => RuleIds.seek,
};

/// 迁移播放状态的返回值：速率、静音与仍归我方所有的原值记录。
class PlaybackTransition {
  const PlaybackTransition({required this.rate, required this.muted, this.speed, this.mute});

  final double rate;
  final bool muted;
  final SpeedOwnership? speed;
  final MuteOwnership? mute;
}

/// 迁移播放状态。只恢复仍归我方所有的值。
///
/// 与视频适配层和模拟器共用同一实现。
PlaybackTransition transitionPlayback(
  PlaybackState current,
  RulePlan plan, {
  required bool running,
  required double configuredRate,
}) {
  var nextRate = current.rate;
  var nextMuted = current.muted;
  var nextSpeed = current.speed;
  var nextMute = current.mute;

  if (running && plan.speed.isNotEmpty) {
    final original = current.speed?.original ?? current.rate;
    final target = speedUpTarget(original, configuredRate);
    nextSpeed = SpeedOwnership(original: original, target: target);
    nextRate = target;
  } else if (running || !plan.retain.speed) {
    if (current.speed != null && current.rate == current.speed!.target) {
      nextRate = current.speed!.original;
    }
    nextSpeed = null;
  }

  if (running && plan.mute.isNotEmpty) {
    nextMute = current.mute ?? MuteOwnership(original: current.muted);
    nextMuted = true;
  } else if (running || !plan.retain.mute) {
    if (current.mute != null && current.muted) {
      nextMuted = current.mute!.original;
    }
    nextMute = null;
  }

  return PlaybackTransition(rate: nextRate, muted: nextMuted, speed: nextSpeed, mute: nextMute);
}
