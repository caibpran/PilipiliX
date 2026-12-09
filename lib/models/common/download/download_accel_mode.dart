/// 下载加速模式。
///
/// 默认关闭：多线程并非在任何链路上都更快——实测在代理聚合限速环境下
/// 反而更慢（0.85x），因此交给用户显式选择，或由「自动探测」先测后决。
library;

import 'package:PiliPlus/models/common/enum_with_label.dart';

enum DownloadAccelMode with EnumWithLabel {
  off('关闭（单流）'),
  auto('自动探测'),
  fixed4('固定 4 线程'),
  fixed8('固定 8 线程'),
  fixed16('固定 16 线程');

  const DownloadAccelMode(this.label);

  @override
  final String label;

  /// 固定线程数；[auto] 由探测器决定，[off] 不使用并行。
  int? get threads => switch (this) {
    DownloadAccelMode.fixed4 => 4,
    DownloadAccelMode.fixed8 => 8,
    DownloadAccelMode.fixed16 => 16,
    _ => null,
  };

  bool get enabled => this != DownloadAccelMode.off;

  /// 自动模式下实际使用的并发数（探测通过时）。
  int get autoThreads => 8;

  static DownloadAccelMode fromName(String? name) => values.firstWhere(
    (mode) => mode.name == name,
    orElse: () => DownloadAccelMode.off,
  );
}
