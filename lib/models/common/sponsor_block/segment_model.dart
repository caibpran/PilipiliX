/// 片段视图模型：供进度条、详情弹窗与提示卡片使用。
///
/// 与执行层的关系：**只读展示**。真正的跳过判定由 `SkipRuntime` + 规则引擎完成，
/// 本模型不参与决策，因此不再持有「跳过方式」这类可执行状态。
library;

import 'package:PiliPlus/models/common/sponsor_block/segment_type.dart';
import 'package:PiliPlus/models/local/local_segment.dart';
import 'package:PiliPlus/services/sponsor_block/rule/types.dart';
import 'package:get/get.dart';

class SegmentModel implements Comparable<SegmentModel> {
  SegmentModel({
    required this.uuid,
    required this.segmentType,
    required this.segment,
    required this.policy,
  });

  /// 与本地片段一致的稳定 ID。
  final String uuid;
  final SegmentType segmentType;

  /// 毫秒区间 `[start, end)`。
  final (int, int) segment;

  final Policy policy;

  /// 卡片是否已入列，避免同一片段重复提示。
  bool hasSkipped = false;

  /// 当前阶段，由运行时按执行计划写入；卡片标签据此实时变化。
  final Rx<CardPhase> phase = CardPhase.pending.obs;

  /// 本片段是否处于自动处理资格（用于卡片文案区分）。
  bool automatic = false;

  String get policyLabel => switch (policy) {
    Policy.auto => '自动跳过',
    Policy.manual => '手动跳过',
    Policy.mark => '仅标注',
    Policy.ignore => '已禁用',
  };

  /// 标记与忽略类不提供跳转按钮。
  bool get canJump => policy == Policy.auto || policy == Policy.manual;

  /// 卡片文案：随阶段变化，点击行为由运行时按阶段决定（跳过/撤销/放行）。
  String get cardLabel => switch (phase.value) {
    CardPhase.preview => '即将跳过: ${segmentType.shortTitle}',
    CardPhase.pending => '跳过: ${segmentType.shortTitle}',
    CardPhase.speeding => '倍速中: ${segmentType.shortTitle}',
    CardPhase.speedPaused => '倍速已暂停: ${segmentType.shortTitle}',
    CardPhase.muted => '已静音: ${segmentType.shortTitle}',
    CardPhase.completed => '已跳过: ${segmentType.shortTitle}',
  };

  static SegmentModel fromLocal(LocalSegment source, Policy policy) =>
      SegmentModel(
        uuid: source.id,
        segmentType: SegmentType.values.firstWhere(
          (type) => type.name == source.category,
          orElse: () => SegmentType.sponsor,
        ),
        segment: (source.startMs, source.endMs),
        policy: policy,
      );

  @override
  int compareTo(SegmentModel other) => segment.$1.compareTo(other.segment.$1);
}

extension IntRecordExt on (int, int) {
  bool get isEq => $1 == $2;
  int get length => $2 - $1;
  bool contains(num other) => $1 <= other && other < $2;
}
