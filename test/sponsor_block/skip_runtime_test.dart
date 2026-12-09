/// 运行时行为测试（假播放器端口）。
///
/// 覆盖三条不变式：自动跳过与撤销、倍速/静音所有权、暂停与 seek 回声。
library;

import 'dart:async';

import 'package:PiliPlus/models/local/local_segment.dart';
import 'package:PiliPlus/models/local/sb_settings.dart';
import 'package:PiliPlus/services/sponsor_block/playback_port.dart';
import 'package:PiliPlus/services/sponsor_block/rule/types.dart';
import 'package:PiliPlus/services/sponsor_block/skip_runtime.dart';
import 'package:flutter_test/flutter_test.dart';

class FakePort implements SkipPlaybackPort {
  FakePort({this.rate = 1.0, this.volume = 100});

  @override
  int positionMs = 0;

  @override
  bool playing = true;

  @override
  bool buffering = false;

  @override
  double rate;

  @override
  double volume;

  final List<int> seeks = [];
  final List<double> rates = [];
  final List<double> volumes = [];

  final _position = StreamController<Duration>.broadcast();
  final _playing = StreamController<bool>.broadcast();
  final _buffering = StreamController<bool>.broadcast();

  @override
  Future<void> seekTo(int positionMs) async {
    seeks.add(positionMs);
    this.positionMs = positionMs;
  }

  @override
  Future<void> setRate(double rate) async {
    rates.add(rate);
    this.rate = rate;
  }

  @override
  Future<void> setVolume(double volume) async {
    volumes.add(volume);
    this.volume = volume;
  }

  @override
  Stream<Duration> get positionStream => _position.stream;

  @override
  Stream<bool> get playingStream => _playing.stream;

  @override
  Stream<bool> get bufferingStream => _buffering.stream;

  @override
  bool get paused => !playing;

  void emitPosition(int positionMs) {
    this.positionMs = positionMs;
    _position.add(Duration(milliseconds: positionMs));
  }

  void emitPlaying(bool value) {
    playing = value;
    _playing.add(value);
  }

  void emitBuffering(bool value) {
    buffering = value;
    _buffering.add(value);
  }

}

LocalSegment segment({
  String id = 'S1',
  double start = 10,
  double end = 20,
  String action = 'skip',
  String category = 'sponsor',
}) => LocalSegment(
  id: id,
  bvid: 'BV1',
  cid: 1,
  category: category,
  action: action,
  start: start,
  end: end,
  videoDuration: 600,
  createdAt: 0,
  updatedAt: 0,
);

(SkipRuntime, FakePort) build({
  List<LocalSegment>? segments,
  SbSettings? settings,
  int positionMs = 12000,
  bool playing = true,
}) {
  final port = FakePort()..positionMs = positionMs;
  port.playing = playing;
  var config = settings ?? const SbSettings(enabled: true);
  final runtime = SkipRuntime(port: port, settings: () => config);
  runtime
    ..attach()
    ..load(segments ?? [segment()]);
  return (runtime, port);
}

void main() {
  test('auto policy skips to segment end and marks the visit completed', () {
    final (runtime, port) = build();
    expect(port.seeks, [20000]);
    expect(runtime.state.visits['S1']!.phase, CardPhase.completed);
  });

  test('disabled settings perform no actions', () {
    final (_, port) = build(settings: const SbSettings(enabled: false));
    expect(port.seeks, isEmpty);
  });

  test('undo returns to start and protects the return position', () {
    final (runtime, port) = build();
    port.positionMs = 20000;
    runtime.action(const RuleEvent(RuleEventKind.undo, id: 'S1'));
    expect(port.seeks.last, 10000);

    port.positionMs = 15000;
    runtime.action(const RuleEvent.time());
    expect(port.seeks, [20000, 10000]);
    expect(runtime.state.visits['S1']!.excluded, ExcludedReason.undo);
  });

  test('paused video does not start an automatic skip', () {
    final (runtime, port) = build(playing: false);
    expect(port.seeks, isEmpty);
    port.playing = true;
    runtime.action(const RuleEvent.resume());
    expect(port.seeks, [20000]);
  });

  test('buffering keeps pending but does not start actions', () {
    final (runtime, port) = build(positionMs: 0);
    port.positionMs = 12000;
    port.buffering = true;
    runtime.action(const RuleEvent.pause());
    expect(port.seeks, isEmpty);
    port.buffering = false;
    runtime.action(const RuleEvent.resume());
    expect(port.seeks, [20000]);
  });

  test('speed-up owns the rate and restores the original on leave', () {
    final (runtime, port) = build(
      settings: const SbSettings(enabled: true, enableSpeedUp: true, speedUpRate: 2),
    );
    expect(port.rates, [2.0]);

    port.positionMs = 25000;
    runtime.action(const RuleEvent.time());
    expect(port.rates.last, 1.0);
    expect(runtime.plan!.speed, isEmpty);
  });

  test('user rate change releases ownership without overriding the new rate', () {
    final (runtime, port) = build(
      settings: const SbSettings(enabled: true, enableSpeedUp: true, speedUpRate: 2),
    );
    expect(port.rates, [2.0]);

    port.rate = 1.5;
    runtime.action(const RuleEvent.time());
    expect(runtime.plan!.speed, isEmpty);
    expect(port.rates, [2.0], reason: '不应把用户的 1.5 覆盖回原速');
  });

  test('mute action zeroes volume and restores the previous level', () {
    final (runtime, port) = build(
      segments: [segment(action: 'mute')],
      positionMs: 12000,
    );
    expect(port.volumes, [0.0]);

    port.positionMs = 25000;
    runtime.action(const RuleEvent.time());
    expect(port.volumes.last, 100.0);
    expect(runtime.plan!.mute, isEmpty);
  });

  test('seek echo is not treated as a user drag', () {
    final (runtime, port) = build();
    // 模拟：我方跳到 20s 后，播放器回报 20s。
    port.emitPosition(20000);
    expect(runtime.state.visits['S1']!.phase, CardPhase.completed);
    // 不应因为「位置突变」而再次触发 seek。
    expect(port.seeks, [20000]);
  });

  test('a genuine jump into the segment triggers evaluation', () async {
    final (_, port) = build(positionMs: 0);
    expect(port.seeks, isEmpty);
    port.emitPosition(5000);
    // 两次上报需间隔 40ms 以上，才不会被防抖逻辑当作同一帧。
    await Future<void>.delayed(const Duration(milliseconds: 60));
    port.emitPosition(15000);
    await Future<void>.delayed(Duration.zero);
    expect(port.seeks, [20000]);
  });

  test('manual toggle advances a pending manual visit', () {
    final (runtime, port) = build(
      segments: [segment(category: 'selfpromo')],
      settings: const SbSettings(
        enabled: true,
        policy: {'selfpromo': Policy.manual},
      ),
    );
    expect(port.seeks, isEmpty);
    expect(runtime.state.visits['S1']!.phase, CardPhase.pending);
    expect(runtime.toggleSkip('S1'), isTrue);
    expect(port.seeks, [20000]);
  });

  test('每轮求值只读取一次配置，不随片段数放大', () {
    var calls = 0;
    final port = FakePort()..positionMs = 0;
    const config = SbSettings(enabled: true);
    final runtime = SkipRuntime(
      port: port,
      settings: () {
        calls++;
        return config;
      },
    );
    runtime
      ..attach()
      ..load(
        List<LocalSegment>.generate(
          20,
          (i) => segment(id: 'S$i', start: 100.0 + i * 10, end: 105.0 + i * 10),
        ),
      );

    calls = 0;
    for (var tick = 0; tick < 10; tick++) {
      runtime.action(const RuleEvent.time());
    }

    // 旧实现为 (20 片段 + 2) × 10 轮 ≈ 220 次配置读取；现应为每轮 ≤ 1 次。
    expect(calls, lessThanOrEqualTo(12));
  });

  test('无片段时时间推进完全不读取配置（空闲早退）', () {
    var calls = 0;
    final port = FakePort();
    final runtime = SkipRuntime(
      port: port,
      settings: () {
        calls++;
        return const SbSettings(enabled: true);
      },
    );
    runtime
      ..attach()
      ..load(const []);
    calls = 0;

    for (var tick = 0; tick < 5; tick++) {
      runtime.action(const RuleEvent.time());
    }

    expect(calls, 0);
  });
}
