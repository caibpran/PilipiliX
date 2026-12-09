/// 规则引擎运行时：把播放器事件翻译成引擎事件，并把执行计划落回播放器。
///
/// 移植自 BilibiliSponsorBlock/plugin `src/content/skipRules/runtime.ts`（GPL-3.0），
/// 差异在于播放器由 [SkipPlaybackPort] 抽象，且以位置轮询替代 DOM 事件。
///
/// 三条不变式（任一被破坏都会产生用户可感知的缺陷）：
/// 1. **seek 回声抑制**：我方发起的跳转不得被判为「用户拖拽」；
/// 2. **效果所有权**：只恢复仍归我方所有的倍速与静音，用户手动改过就不覆盖；
/// 3. **暂停/缓冲不新起动作**：已生效效果保留，但不启动新的跳过或倍速。
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:PiliPlus/models/local/local_segment.dart';
import 'package:PiliPlus/models/local/sb_settings.dart';
import 'package:PiliPlus/services/sponsor_block/playback_port.dart';
import 'package:PiliPlus/services/sponsor_block/rule/engine.dart';
import 'package:PiliPlus/services/sponsor_block/rule/intents.dart';
import 'package:PiliPlus/services/sponsor_block/rule/playback.dart';
import 'package:PiliPlus/services/sponsor_block/rule/preferences.dart';
import 'package:PiliPlus/services/sponsor_block/rule/types.dart';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;

/// 位置轮询节流间隔。
const Duration _tickThrottle = Duration(milliseconds: 100);

/// 判定为「用户拖拽」的最小位置偏差（毫秒）。
const int _seekDeltaThresholdMs = 1200;

/// 我方 seek 回声的容差与时效。
const int _ownedSeekToleranceMs = 350;
const int _ownedSeekWindowMs = 700;

/// 运行时对外事件回调。
typedef SkipPlanListener =
    void Function(RulePlan plan, List<LocalSegment> segments);

class SkipRuntime {
  SkipRuntime({
    required this.port,
    required this.settings,
    this.onPlan,
    this.onSkipApplied,
  });

  final SkipPlaybackPort port;

  /// 每次取最新配置，避免运行期改设置后仍需重建运行时。
  final SbSettings Function() settings;

  final SkipPlanListener? onPlan;

  /// 自动跳过成功后的回调（用于提示与统计）。
  final void Function(List<String> segmentIds)? onSkipApplied;

  final List<StreamSubscription<dynamic>> _subscriptions = [];
  RuleState _state = emptyRuleState();

  List<LocalSegment> _local = const [];

  /// 规则片段缓存：仅当配置指纹变化时重建，避免每次求值都重新映射与解析策略。
  List<RuleSegment> _ruleSegments = const <RuleSegment>[];
  int _ruleStamp = 0;

  /// 是否含音乐区片段，载入时算一次。
  bool _hasMusic = false;

  RulePlan? _plan;

  SpeedOwnership? _speed;
  MuteOwnership? _mute;

  /// 静音前的音量，用于恢复（`media_kit` 无独立 mute 标志，以音量 0 模拟）。
  double? _volumeBeforeMute;

  int? _ownedSeekMs;
  int _ownedSeekAt = 0;
  int? _lastPositionMs;
  int _lastTickAt = 0;
  int _lastRunAt = 0;

  bool _waiting = false;
  bool _inRun = false;
  RuleEvent? _queued;

  /// 所有权检测产生的事件：优先级高于触发本轮求值的原始事件。
  RuleEvent? _ownershipEvent;
  bool _disposed = false;

  RulePlan? get plan => _plan;

  /// 当前精彩点片段 ID（用于进度条跳转按钮）。
  String? get poiId => _plan?.poi;

  List<LocalSegment> get segments => _local;

  RuleState get state => _state;

  /// 订阅播放器事件。可重复调用，重复订阅会被忽略。
  void attach() {
    if (_disposed || _subscriptions.isNotEmpty) return;
    _subscriptions
      ..add(port.positionStream.listen(_onPosition))
      ..add(port.playingStream.listen(_onPlaying))
      ..add(port.bufferingStream.listen(_onBuffering));
    _run(const RuleEvent.data());
  }

  /// 载入某视频的片段。会重置「经过」状态并立即求值一轮。
  void load(List<LocalSegment> segments) {
    _local = segments
        .where((segment) => isKnownCategory(segment.category))
        .toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    _hasMusic = _local.any((segment) => segment.category == 'music_offtopic');
    _ruleSegments = const <RuleSegment>[];
    _ruleStamp = 0;
    _state.visits.clear();
    _state.reviews.clear();
    _state.timeMs = null;
    _speed = null;
    _mute = null;
    _volumeBeforeMute = null;
    _ownedSeekMs = null;
    _lastPositionMs = null;
    _plan = null;
    _run(const RuleEvent.data());
  }

  /// 用户显式动作（卡片按钮、快捷键）。
  void action(RuleEvent event) => _run(event);

  /// 复用插件的主动作判定：预览阶段是放行/取消，完成后是撤销，其余是跳过。
  bool toggleSkip([String? id, bool forceSeek = false]) {
    var target = id;
    if (target == null) {
      final cards = _plan?.cards.entries.toList() ?? const <MapEntry<String, RuleCard>>[];
      for (final entry in cards.reversed) {
        if (entry.value.show) {
          target = entry.key;
          break;
        }
      }
    }
    if (target == null) return false;
    final visit = _state.visits[target];
    if (visit == null || visit.phase == null) return false;
    _run(primaryAction(target, visit, forceSeek: forceSeek));
    return true;
  }

  void dispose() {
    _disposed = true;
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _subscriptions.clear();
    _restoreOwnedEffects();
  }

  // —— 事件入口 ——

  void _onPosition(Duration position) {
    if (_disposed) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final pos = position.inMilliseconds;

    // 1) 我方 seek 的回声：位置落在目标附近且在时效内，按普通时间事件处理。
    final owned = _ownedSeekMs;
    if (owned != null &&
        (pos - owned).abs() <= _ownedSeekToleranceMs &&
        now - _ownedSeekAt <= _ownedSeekWindowMs) {
      _ownedSeekMs = null;
      _lastPositionMs = pos;
      _lastTickAt = now;
      _run(const RuleEvent.time());
      return;
    }
    _ownedSeekMs = null;

    // 2) 位移与墙钟不符，判定为用户拖拽。
    final last = _lastPositionMs;
    final lastAt = _lastTickAt;
    _lastPositionMs = pos;
    _lastTickAt = now;
    if (last != null && now - lastAt > 40) {
      final expected = (now - lastAt) * port.rate;
      final delta = pos - last;
      if (delta.abs() > _seekDeltaThresholdMs &&
          (delta - expected).abs() > _seekDeltaThresholdMs) {
        _run(const RuleEvent.seek());
        return;
      }
    }

    // 3) 常规时间推进，节流到 100ms。
    if (now - _lastRunAt < _tickThrottle.inMilliseconds) return;
    _run(const RuleEvent.time());
  }

  void _onPlaying(bool playing) {
    if (_disposed) return;
    if (!playing) {
      _run(const RuleEvent.pause());
      return;
    }
    _waiting = false;
    _run(const RuleEvent.resume());
  }

  void _onBuffering(bool buffering) {
    if (_disposed) return;
    _waiting = buffering;
    _run(buffering ? const RuleEvent.pause() : const RuleEvent.resume());
  }

  /// 检测用户是否手动改速：仅当当前速率不再等于我方目标时成立。
  void _pollRateOwnership() {
    final owned = _speed;
    if (owned == null) return;
    if ((port.rate - owned.target).abs() < 0.01) return;
    _speed = null;
    final ids = _state.visits.entries
        .where((entry) => entry.value.phase == CardPhase.speeding)
        .map((entry) => entry.key)
        .toList();
    if (ids.isEmpty) return;
    _ownershipEvent = RuleEvent(RuleEventKind.userRate, ids: ids);
  }

  /// 检测用户是否自行恢复了音量：放弃静音占用。
  void _pollVolumeOwnership() {
    if (_mute == null) return;
    if (port.volume <= 0.01) return; // 仍是我方静音状态
    _mute = null;
    _volumeBeforeMute = null;
    for (final entry in _state.visits.entries.toList()) {
      if (entry.value.phase == CardPhase.muted) {
        _ownershipEvent = RuleEvent(RuleEventKind.deny, id: entry.key);
        break;
      }
    }
  }

  // —— 求值与执行 ——

  void _run(RuleEvent event) {
    if (_disposed) return;
    if (_inRun) {
      _queued = event;
      return;
    }
    _inRun = true;
    try {
      // 每轮求值前先核对效果所有权：用户可能在任何时刻改速或恢复音量。
      // 一旦检测到接管，本轮必须按该事件求值，否则会在同一轮里重新接管倍速。
      _pollRateOwnership();
      _pollVolumeOwnership();
      final effectiveEvent = _ownershipEvent ?? event;
      _ownershipEvent = null;

      // 空闲早退：没有片段、也没有待处理的经过/复核状态时，时间推进不会产生任何计划。
      // 直接返回可让「大多数没有片段的视频」完全不付出求值与配置读取成本。
      if (effectiveEvent.kind == RuleEventKind.time &&
          _local.isEmpty &&
          _state.visits.isEmpty &&
          _state.reviews.isEmpty) {
        _lastRunAt = DateTime.now().millisecondsSinceEpoch;
        return;
      }

      // 每轮只取一次配置：原实现会在每个片段上重复读取，10Hz 下是 O(N) 次 Hive 读取。
      final config = settings();
      final input = _snapshot(config);
      final plan = evaluateRules(_state, input, effectiveEvent);
      _state = plan.state;
      _plan = plan;
      _applyPlayback(plan, input, config);
      onPlan?.call(plan, _local);
      final seek = plan.seek;
      if (seek != null) {
        _applySeek(seek);
      }
      _lastRunAt = DateTime.now().millisecondsSinceEpoch;
    } catch (error) {
      if (kDebugMode) debugPrint('[SB] rule runtime stopped: $error');
    } finally {
      _inRun = false;
      final queued = _queued;
      _queued = null;
      if (queued != null) _run(queued);
    }
  }

  RuleInput _snapshot(SbSettings config) {
    // 配置指纹变化（例如设置页改了策略）时才重建规则片段，其余情况复用缓存。
    final stamp = _stampOf(config);
    if (stamp != _ruleStamp) {
      _ruleStamp = stamp;
      _ruleSegments = <RuleSegment>[
        for (final segment in _local) _toRuleSegment(segment, config),
      ];
    }
    final base = RuleInput(
      timeMs: port.positionMs,
      segments: _ruleSegments,
      paused: port.paused,
      waiting: _waiting || port.buffering,
      disabled: !config.enabled,
      videoFacts: VideoPolicyFacts(hasMusic: _hasMusic),
      editing: false,
      includeOtherSegments: true,
    );
    return applyRulePreferences(base, config.toRulePreferences());
  }

  /// 影响规则片段的配置指纹。仅覆盖引擎可见字段，避免无谓重建。
  int _stampOf(SbSettings c) {
    var h = c.enabled ? 1 : 2;
    h = h * 31 + c.minDurationMs;
    h = h * 31 + (c.enableSpeedUp ? 1 : 0);
    h = h * 31 + (c.speedUpRate * 1000).round();
    h = h * 31 + (c.muteSegments ? 1 : 0);
    h = h * 31 + (c.autoSkipOnMusicVideos ? 1 : 0);
    h = h * 31 + (c.manualSkipOnFullVideo ? 1 : 0);
    h = h * 31 + (c.skipOnSeekToSegment ? 1 : 0);
    h = h * 31 + c.previewLeadMs;
    h = h * 31 + (c.previewIncludeOtherSegments ? 1 : 0);
    h = h * 31 + c.skipResumeAction.index;
    h = h * 31 + c.speedUpResumeAction.index;
    h = h * 31 + (c.advanceSkipNotice ? 1 : 0);
    h = h * 31 + c.policy.length;
    for (final value in c.policy.values) {
      h = h * 31 + value.index;
    }
    return h;
  }

  RuleSegment _toRuleSegment(LocalSegment segment, SbSettings config) =>
      RuleSegment(
        id: segment.id,
        start: segment.startMs,
        end: segment.endMs,
        action: _actionOf(segment.action),
        policy: config.policyOf(segment.category),
        category: segment.category,
      );

  static SegmentAction _actionOf(String action) => switch (action) {
    'mute' => SegmentAction.mute,
    'poi' => SegmentAction.poi,
    'full' => SegmentAction.full,
    _ => SegmentAction.skip,
  };

  /// 落回播放器：跳转、倍速、静音。
  void _applyPlayback(RulePlan plan, RuleInput input, SbSettings config) {
    final running = !input.paused && !input.waiting;
    final current = PlaybackState(
      rate: port.rate,
      muted: _isMuted,
      speed: _speed,
      mute: _mute,
    );
    final next = transitionPlayback(
      current,
      plan,
      running: running,
      configuredRate: config.speedUpRate,
    );

    _speed = next.speed;
    _mute = next.mute;

    if ((port.rate - next.rate).abs() > 0.001) {
      unawaited(port.setRate(next.rate));
    }

    if (next.muted && !_isMuted) {
      _volumeBeforeMute = port.volume;
      unawaited(port.setVolume(0));
    } else if (!next.muted && _isMuted) {
      unawaited(port.setVolume(_volumeBeforeMute ?? 100));
      _volumeBeforeMute = null;
    }
  }

  bool get _isMuted => port.volume <= 0.01;

  void _applySeek(RuleSeek seek) {
    _ownedSeekMs = seek.timeMs;
    _ownedSeekAt = DateTime.now().millisecondsSinceEpoch;
    _lastPositionMs = null;
    unawaited(port.seekTo(seek.timeMs));
    if (seek.reason == 'skip') {
      onSkipApplied?.call(seek.ids);
      _run(RuleEvent(RuleEventKind.applied, ids: seek.ids));
    } else {
      _run(const RuleEvent.handoff());
    }
  }

  /// 释放仍归我方所有的效果（运行时销毁或视频切换时调用）。
  void _restoreOwnedEffects() {
    final speed = _speed;
    if (speed != null && (port.rate - speed.target).abs() < 0.01) {
      unawaited(port.setRate(speed.original));
    }
    _speed = null;
    if (_mute != null && _isMuted) {
      unawaited(port.setVolume(_volumeBeforeMute ?? 100));
    }
    _mute = null;
    _volumeBeforeMute = null;
  }

  /// 供调试面板显示当前生效的最大倍速（无倍速时返回 null）。
  double? get activeSpeedRate {
    final speed = _speed;
    if (speed == null || _plan?.speed.isEmpty != false) return null;
    return math.max(speed.target, 0);
  }
}
