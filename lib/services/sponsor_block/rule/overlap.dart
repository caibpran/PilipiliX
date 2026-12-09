/// 重叠片段互相保护。
///
/// 移植自 BilibiliSponsorBlock/plugin `src/content/skipRules/overlap.ts`（GPL-3.0）。
/// 在「经过」与显式意向之后、任何效果投影之前解析跨片段约束。
library;

import 'package:PiliPlus/services/sponsor_block/rule/rules.dart';
import 'package:PiliPlus/services/sponsor_block/rule/types.dart';

/// 两区间是否相交。
bool overlaps(RuleSegment a, RuleSegment b) => a.start < b.end && b.start < a.end;

/// 解析跨片段约束，写入 `plan.protectedBy`。
void resolveOverlap(RulePlan plan, RuleInput input, RuleEvent event) {
  final reviews = plan.state.reviews;
  final segments = {for (final segment in input.segments) segment.id: segment};

  for (final id in reviews.keys.toList()) {
    final source = segments[id];
    if (source == null || !source.contains(input.timeMs)) reviews.remove(id);
  }

  if (event.hasId && segments.containsKey(event.id)) {
    final source = segments[event.id]!;
    final visit = plan.state.visits[event.id]!;
    if (event.kind == RuleEventKind.undo) {
      // 撤销同样约束当前帧，早于回退 seek 被确认。
      reviews[event.id!] = Review(
        source.action == SegmentAction.mute && !event.forceSeek
            ? SegmentAction.mute
            : SegmentAction.skip,
      );
      visit.overlapOverride = false;
      // 新的复核比先前的同伴重启更晚，故清除其覆盖标记。
      for (final target in input.segments) {
        if (target.action == reviews[event.id!]!.action && overlaps(source, target)) {
          plan.state.visits[target.id]!.overlapOverride = false;
        }
      }
    } else if (event.isExplicitIntent) {
      reviews.remove(event.id);
      visit.overlapOverride = true;
    }
  }

  for (final target in input.segments) {
    final visit = plan.state.visits[target.id]!;
    if (target.policy != Policy.auto ||
        visit.overlapOverride ||
        input.previewId == target.id) {
      continue;
    }
    final sources = reviews.keys
        .where((id) => id != target.id && reviews[id]!.action == target.action && overlaps(segments[id]!, target))
        .toList()
      ..sort();
    if (sources.isEmpty) continue;
    plan.protectedBy[target.id] = sources;
    plan.trace.add(
      RuleTrace(target.id, RuleIds.overlap, 'protect-return-position', sources),
    );
  }
}
