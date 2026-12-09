/// 本地跳广告片段的持久化模型。
///
/// 与 `media_kit` 及引擎（毫秒）不同，本模型对外统一使用 **秒（double）**，
/// 与 SponsorBlock 协议保持一致，便于导出为兼容数组。转换只在
/// [startMs] / [endMs] 两个 getter 中进行，禁止在他处手工乘除 1000。
library;

import 'package:PiliPlus/models/common/sponsor_block/segment_type.dart';

/// 片段来源，用于区分用户本地标注、导入文件与服务端历史数据。
enum SegmentSource {
  /// 应用内手动标注或从旧缓存迁移。
  local,

  /// 从导出文件导入。
  imported,

  /// 历史遗留的服务端数据（只读保留）。
  legacy;

  static SegmentSource fromName(String? name) => switch (name) {
    'imported' => SegmentSource.imported,
    'legacy' => SegmentSource.legacy,
    _ => SegmentSource.local,
  };
}

/// 一条本地片段。
class LocalSegment {
  const LocalSegment({
    required this.id,
    required this.bvid,
    required this.cid,
    required this.category,
    required this.action,
    required this.start,
    required this.end,
    required this.createdAt,
    required this.updatedAt,
    this.videoDuration,
    this.source = SegmentSource.local,
    this.votes = 0,
    this.title,
  });

  /// 稳定 ID：本地生成 UUID，导入沿用文件中的 UUID。
  final String id;
  final String bvid;
  final int cid;

  /// [SegmentType.name]，例如 `sponsor`。
  final String category;

  /// 动作：`skip` / `mute` / `poi` / `full`。
  final String action;

  /// 起始时间（秒，含）。
  final double start;

  /// 结束时间（秒，不含）。
  final double end;
  final double? videoDuration;
  final SegmentSource source;
  final int createdAt;
  final int updatedAt;
  final int votes;
  final String? title;

  /// 引擎使用的毫秒起点。
  int get startMs => (start * 1000).round();

  /// 引擎使用的毫秒终点。
  int get endMs => (end * 1000).round();

  int get durationMs => endMs - startMs;

  /// 结构合法性：区间非空、起点非负、不超视频时长（留 1 秒容差）。
  bool get isValid {
    if (start < 0 || end <= start) return false;
    final duration = videoDuration;
    if (duration != null && end > duration + 1) return false;
    return true;
  }

  LocalSegment copyWith({
    String? id,
    String? category,
    String? action,
    double? start,
    double? end,
    double? videoDuration,
    int? updatedAt,
    String? title,
    SegmentSource? source,
  }) => LocalSegment(
    id: id ?? this.id,
    bvid: bvid,
    cid: cid,
    category: category ?? this.category,
    action: action ?? this.action,
    start: start ?? this.start,
    end: end ?? this.end,
    videoDuration: videoDuration ?? this.videoDuration,
    source: source ?? this.source,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    votes: votes,
    title: title ?? this.title,
  );

  /// 内部存储格式（保持与导出字段同名，减少一次映射）。
  Map<String, dynamic> toJson() => {
    'id': id,
    'bvid': bvid,
    'cid': cid,
    'category': category,
    'action': action,
    'start': start,
    'end': end,
    if (videoDuration != null) 'videoDuration': videoDuration,
    'source': source.name,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
    if (votes != 0) 'votes': votes,
    if (title != null) 'title': title,
  };

  static LocalSegment? fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final bvid = json['bvid'];
    final cid = json['cid'];
    final category = json['category'];
    final start = json['start'];
    final end = json['end'];
    if (id is! String || bvid is! String || cid is! num || category is! String) {
      return null;
    }
    if (start is! num || end is! num) return null;
    final now = DateTime.now().millisecondsSinceEpoch;
    return LocalSegment(
      id: id,
      bvid: bvid,
      cid: cid.toInt(),
      category: category,
      action: json['action'] is String ? json['action'] as String : 'skip',
      start: start.toDouble(),
      end: end.toDouble(),
      videoDuration: json['videoDuration'] is num
          ? (json['videoDuration'] as num).toDouble()
          : null,
      source: SegmentSource.fromName(json['source'] as String?),
      createdAt: json['createdAt'] is num ? (json['createdAt'] as num).toInt() : now,
      updatedAt: json['updatedAt'] is num ? (json['updatedAt'] as num).toInt() : now,
      votes: json['votes'] is num ? (json['votes'] as num).toInt() : 0,
      title: json['title'] as String?,
    );
  }

  /// 导出为 SponsorBlock 兼容对象（`videoID` + `cid` + `segment` 秒）。
  Map<String, dynamic> toSponsorBlockJson() => {
    'videoID': bvid,
    'cid': cid.toString(),
    'UUID': id,
    'category': category,
    'actionType': action,
    'segment': [start, end],
    if (videoDuration != null) 'videoDuration': videoDuration,
    'votes': votes,
    'locked': 0,
    if (title != null) 'title': title,
  };

  /// 解析 SponsorBlock 兼容对象。`videoID`/`cid` 缺失时使用调用方提供的兜底值。
  static LocalSegment? fromSponsorBlockJson(
    Map<String, dynamic> json, {
    String? fallbackBvid,
    int? fallbackCid,
  }) {
    final segment = json['segment'];
    if (segment is! List || segment.length < 2) return null;
    final start = segment[0];
    final end = segment[1];
    if (start is! num || end is! num) return null;

    final bvid = json['videoID'] is String
        ? json['videoID'] as String
        : fallbackBvid;
    final cidRaw = json['cid'] ?? fallbackCid;
    final int? cid = cidRaw is num
        ? cidRaw.toInt()
        : int.tryParse(cidRaw?.toString() ?? '');
    if (bvid == null || bvid.isEmpty || cid == null) return null;

    final category = json['category'] is String ? json['category'] as String : 'sponsor';
    final now = DateTime.now().millisecondsSinceEpoch;
    final uuid = json['UUID'];
    return LocalSegment(
      id: uuid is String && uuid.isNotEmpty
          ? uuid
          : '${bvid}_${cid}_${(start * 1000).round()}_${(end * 1000).round()}',
      bvid: bvid,
      cid: cid,
      category: category,
      action: json['actionType'] is String ? json['actionType'] as String : 'skip',
      start: start.toDouble(),
      end: end.toDouble(),
      videoDuration: json['videoDuration'] is num
          ? (json['videoDuration'] as num).toDouble()
          : null,
      source: SegmentSource.imported,
      createdAt: now,
      updatedAt: now,
      votes: json['votes'] is num ? (json['votes'] as num).toInt() : 0,
      title: json['title'] as String?,
    );
  }
}

/// 去重键：同一视频内起点、终点与分类都相同视为重复。
String localSegmentIdentity(LocalSegment segment) {
  String bucket(double seconds) => ((seconds * 1000).round() ~/ 500).toString();
  return '${segment.bvid}|${segment.cid}|${bucket(segment.start)}|'
      '${bucket(segment.end)}|${segment.category}';
}

/// 分类是否在枚举范围内，防止脏数据进入 UI 取色时越界。
bool isKnownCategory(String name) =>
    SegmentType.values.any((type) => type.name == name);
