/// 本地片段与既有 UI 模型之间的转换桥。
///
/// P2 阶段保持既有播放链路不变（仍使用 `SegmentItemModel` + `SkipType`），
/// 因此需要把 `LocalSegment`（秒）转换为 `SegmentItemModel`（毫秒）。
/// P3 换成规则引擎后，该桥仅保留「服务端格式 → 本地模型」的导入用途。
library;

import 'package:PiliPlus/models/local/local_segment.dart';
import 'package:PiliPlus/models_new/sponsor_block/segment_item.dart';

/// 本地片段 → 既有播放链路模型（时间转毫秒）。
SegmentItemModel itemModelFromLocal(LocalSegment segment) => SegmentItemModel(
  cid: segment.cid.toString(),
  category: segment.category,
  actionType: segment.action,
  segment: [segment.startMs, segment.endMs],
  uuid: segment.id,
  videoDuration: segment.videoDuration == null
      ? null
      : (segment.videoDuration! * 1000).round(),
);

/// 既有模型 → 本地片段（用于把界面标注结果落库）。
LocalSegment localFromItemModel(
  SegmentItemModel model, {
  required String bvid,
  required int cid,
  String? title,
}) {
  final now = DateTime.now().millisecondsSinceEpoch;
  return LocalSegment(
    id: model.uuid.isEmpty
        ? '${bvid}_${cid}_${model.segment.first}_${model.segment.last}'
        : model.uuid,
    bvid: bvid,
    cid: cid,
    category: model.category,
    action: model.actionType ?? 'skip',
    start: model.segment.first / 1000,
    end: model.segment.last / 1000,
    videoDuration: model.videoDuration == null
        ? null
        : model.videoDuration! / 1000,
    createdAt: now,
    updatedAt: now,
    title: title,
  );
}
