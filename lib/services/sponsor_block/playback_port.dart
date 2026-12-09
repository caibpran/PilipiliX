/// 播放器端口：把 `media_kit` 的能力收敛成规则引擎可消费的最小接口。
///
/// 之所以抽出这一层，是为了让 `SkipRuntime` 能在**没有真机**的情况下单测：
/// 测试用内存假端口驱动位置、速率与音量事件，验证 seek 回声抑制、
/// 效果所有权（倍速/静音恢复）等易错逻辑。
library;

import 'package:media_kit/media_kit.dart';

/// 播放器抽象。
abstract interface class SkipPlaybackPort {
  int get positionMs;
  bool get paused;
  bool get buffering;

  /// 当前倍速（1.0 = 原速）。
  double get rate;

  /// 当前音量，取值 0–100（与 `media_kit` 一致）。
  ///
  /// 该分支的 `media_kit` 未暴露 rate/volume 流，故变化由运行时在
  /// 位置轮询中以 100ms 粒度检测。
  double get volume;

  Future<void> seekTo(int positionMs);
  Future<void> setRate(double rate);
  Future<void> setVolume(double volume);

  Stream<Duration> get positionStream;
  Stream<bool> get playingStream;
  Stream<bool> get bufferingStream;
}

/// 基于 `media_kit` 的实现。
///
/// 注意：跳转通过回调交给上层控制器，以保留应用自身的 seek 逻辑
/// （进度上报、缓冲策略等），不直接调用 `player.seek`。
class MediaKitPlaybackPort implements SkipPlaybackPort {
  MediaKitPlaybackPort({
    required this.player,
    required Future<void> Function(int positionMs) seek,
  }) : _seek = seek;

  final Player player;
  final Future<void> Function(int positionMs) _seek;

  @override
  int get positionMs => player.state.position.inMilliseconds;

  @override
  bool get paused => !player.state.playing;

  @override
  bool get buffering => player.state.buffering;

  @override
  double get rate => player.state.rate;

  @override
  double get volume => player.state.volume;

  @override
  Future<void> seekTo(int positionMs) => _seek(positionMs);

  @override
  Future<void> setRate(double rate) => player.setRate(rate);

  @override
  Future<void> setVolume(double volume) => player.setVolume(volume);

  @override
  Stream<Duration> get positionStream => player.stream.position;

  @override
  Stream<bool> get playingStream => player.stream.playing;

  @override
  Stream<bool> get bufferingStream => player.stream.buffering;
}
