/// 本地片段库：Hive 读写、导出与导入。
///
/// 存储结构（box `sb_segments`，键 `{bvid}_{cid}`）：
/// ```json
/// { "duration": 612.5, "segments": [ /* LocalSegment.toJson */ ] }
/// ```
/// 读写均为同步（box 在应用启动时打开），写操作返回 Future 供调用方 await。
library;

import 'dart:convert';

import 'package:PiliPlus/models/local/local_segment.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:hive_ce/hive.dart';

/// 导入冲突策略。
enum MergeStrategy {
  /// 合并：新增不存在的，重复项以导入文件为准（导入数据视为更新）。
  merge,

  /// 覆盖：文件中出现的视频，整体替换其片段列表。
  overwrite,

  /// 跳过：已存在的视频整体不导入。
  skipExisting,
}

/// 导入统计。
class ImportResult {
  const ImportResult({
    this.added = 0,
    this.updated = 0,
    this.skipped = 0,
    this.invalid = 0,
    this.videos = 0,
  });

  final int added;
  final int updated;
  final int skipped;
  final int invalid;

  /// 实际写入的视频数。
  final int videos;

  int get total => added + updated + skipped + invalid;

  @override
  String toString() =>
      '新增 $added / 更新 $updated / 跳过 $skipped / 非法 $invalid';
}

/// 本地片段库。
abstract final class LocalSegmentStore {
  static const String boxName = 'sb_segments';
  static const int schemaVersion = 1;

  /// 单文件导入的元素上限，防止误导入超大文件导致 OOM。
  static const int maxImportEntries = 200000;

  static Box<dynamic> get _box => GStorage.localSegments;

  static String keyOf(String bvid, int cid) => '${bvid}_$cid';

  /// 读取某视频的片段（已过滤非法项）。
  static List<LocalSegment> load(String bvid, int cid) {
    final raw = _box.get(keyOf(bvid, cid));
    if (raw is! Map) return const [];
    final list = raw['segments'];
    if (list is! List) return const [];
    final result = <LocalSegment>[];
    for (final item in list) {
      if (item is! Map) continue;
      final segment = LocalSegment.fromJson(Map<String, dynamic>.from(item));
      if (segment != null && segment.isValid) result.add(segment);
    }
    return result;
  }

  /// 读取记录的时长（秒）。
  static double? durationOf(String bvid, int cid) {
    final raw = _box.get(keyOf(bvid, cid));
    if (raw is! Map) return null;
    final duration = raw['duration'];
    return duration is num ? duration.toDouble() : null;
  }

  /// 整体替换某视频的片段。
  static Future<void> replace(
    String bvid,
    int cid,
    List<LocalSegment> segments, {
    double? duration,
  }) async {
    final key = keyOf(bvid, cid);
    if (segments.isEmpty) {
      await _box.delete(key);
      return;
    }
    await _box.put(key, {
      'v': schemaVersion,
      'duration': duration,
      'segments': segments.map((segment) => segment.toJson()).toList(),
    });
  }

  /// 新增或按 ID 更新单条片段。
  static Future<void> upsert(LocalSegment segment) async {
    final key = keyOf(segment.bvid, segment.cid);
    final existing = load(segment.bvid, segment.cid);
    final merged = [...existing];
    final index = merged.indexWhere((item) => item.id == segment.id);
    if (index >= 0) {
      merged[index] = segment;
    } else {
      merged.add(segment);
    }
    merged.sort((a, b) => a.start.compareTo(b.start));
    await _box.put(key, {
      'v': schemaVersion,
      'duration': segment.videoDuration ?? durationOf(segment.bvid, segment.cid),
      'segments': merged.map((item) => item.toJson()).toList(),
    });
  }

  /// 按 ID 删除单条片段。
  static Future<void> remove(String bvid, int cid, String id) async {
    final existing = load(bvid, cid)..removeWhere((item) => item.id == id);
    await replace(bvid, cid, existing, duration: durationOf(bvid, cid));
  }

  static Future<void> clear() => _box.clear();

  /// 已收录的视频数。
  static int get videoCount => _box.length;

  /// 片段总数。
  static int get segmentCount {
    var total = 0;
    for (final key in _box.keys) {
      final raw = _box.get(key);
      if (raw is Map && raw['segments'] is List) {
        total += (raw['segments'] as List).length;
      }
    }
    return total;
  }

  /// 遍历全部片段。
  static List<LocalSegment> all() {
    final result = <LocalSegment>[];
    for (final key in _box.keys) {
      final raw = _box.get(key);
      if (raw is! Map) continue;
      final list = raw['segments'];
      if (list is! List) continue;
      for (final item in list) {
        if (item is! Map) continue;
        final segment = LocalSegment.fromJson(Map<String, dynamic>.from(item));
        if (segment != null) result.add(segment);
      }
    }
    return result;
  }

  /// 导出为 SponsorBlock 兼容数组。
  static List<Map<String, dynamic>> exportSponsorBlock() =>
      all().map((segment) => segment.toSponsorBlockJson()).toList();

  /// 导出为 JSON 字符串。
  static String exportJson({bool pretty = true}) {
    final data = exportSponsorBlock();
    if (pretty) {
      return const JsonEncoder.withIndent('  ').convert(data);
    }
    return jsonEncode(data);
  }

  /// 解析文件内容并导入。支持 SponsorBlock 兼容数组，也接受
  /// `{"segments": [...]}` 包装形式。
  static Future<ImportResult> importJson(
    String content, {
    MergeStrategy strategy = MergeStrategy.merge,
  }) async {
    dynamic decoded;
    try {
      decoded = jsonDecode(content);
    } catch (error) {
      if (kDebugMode) debugPrint('import: invalid json $error');
      return const ImportResult(invalid: 1);
    }
    final List<dynamic> entries;
    if (decoded is List) {
      entries = decoded;
    } else if (decoded is Map && decoded['segments'] is List) {
      entries = decoded['segments'] as List;
    } else {
      return const ImportResult(invalid: 1);
    }
    if (entries.length > maxImportEntries) {
      return ImportResult(invalid: entries.length);
    }
    return importEntries(entries, strategy: strategy);
  }

  /// 导入已解析的条目列表。
  static Future<ImportResult> importEntries(
    List<dynamic> entries, {
    MergeStrategy strategy = MergeStrategy.merge,
  }) async {
    var invalid = 0;
    final grouped = <String, List<LocalSegment>>{};
    final durations = <String, double?>{};

    for (final entry in entries) {
      if (entry is! Map) {
        invalid++;
        continue;
      }
      final segment = LocalSegment.fromSponsorBlockJson(
        Map<String, dynamic>.from(entry),
      );
      if (segment == null || !segment.isValid || !isKnownCategory(segment.category)) {
        invalid++;
        continue;
      }
      final key = keyOf(segment.bvid, segment.cid);
      grouped.putIfAbsent(key, () => []).add(segment);
      durations[key] = segment.videoDuration ?? durations[key];
    }

    var added = 0;
    var updated = 0;
    var skipped = 0;
    var videos = 0;

    for (final entry in grouped.entries) {
      final incoming = entry.value;
      final bvid = incoming.first.bvid;
      final cid = incoming.first.cid;
      final existing = load(bvid, cid);

      if (existing.isEmpty) {
        await replace(bvid, cid, incoming, duration: durations[entry.key]);
        added += incoming.length;
        videos++;
        continue;
      }

      switch (strategy) {
        case MergeStrategy.skipExisting:
          skipped += incoming.length;
        case MergeStrategy.overwrite:
          await replace(bvid, cid, incoming, duration: durations[entry.key]);
          updated += incoming.length;
          videos++;
        case MergeStrategy.merge:
          final byIdentity = {
            for (final segment in existing) localSegmentIdentity(segment): segment,
          };
          var touched = 0;
          for (final segment in incoming) {
            final identity = localSegmentIdentity(segment);
            if (byIdentity.containsKey(identity)) {
              updated++;
            } else {
              added++;
            }
            byIdentity[identity] = segment;
            touched++;
          }
          skipped += incoming.length - touched;
          if (touched > 0) {
            final merged = byIdentity.values.toList()
              ..sort((a, b) => a.start.compareTo(b.start));
            await replace(
              bvid,
              cid,
              merged,
              duration: durations[entry.key] ?? durationOf(bvid, cid),
            );
            videos++;
          }
      }
    }

    return ImportResult(
      added: added,
      updated: updated,
      skipped: skipped,
      invalid: invalid,
      videos: videos,
    );
  }
}
