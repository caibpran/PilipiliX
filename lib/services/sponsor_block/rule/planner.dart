/// 相邻授权区间的跳转合并。
///
/// 移植自 BilibiliSponsorBlock/plugin `src/content/skipRules/planner.ts`（GPL-3.0）。
library;

import 'package:PiliPlus/services/sponsor_block/rule/types.dart';

/// 从起始片段出发合并所有相邻的授权成员。
///
/// 只允许授权成员延长跳转，**绝不跨越普通内容间隙**。
List<RuleSegment> mergeSeek(RuleSegment start, List<RuleSegment> candidates) {
  final members = <String, RuleSegment>{start.id: start};
  var end = start.end;
  var changed = true;

  while (changed) {
    changed = false;
    for (final segment in candidates) {
      if (members.containsKey(segment.id)) continue;
      if (segment.start <= end && segment.end > start.start) {
        members[segment.id] = segment;
        if (segment.end > end) {
          end = segment.end;
          changed = true;
        }
      }
    }
  }

  final list = members.values.toList()
    ..sort((a, b) {
      final byStart = a.start.compareTo(b.start);
      return byStart != 0 ? byStart : a.id.compareTo(b.id);
    });
  return list;
}
