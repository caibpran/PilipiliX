/// 暂停后恢复偏好。
///
/// 移植自 BilibiliSponsorBlock/plugin `src/content/skipRules/resume.ts`（GPL-3.0）。
/// 只有真实暂停才记忆恢复偏好；缓冲/播放的配对本身不算恢复意向。
library;

import 'package:PiliPlus/services/sponsor_block/rule/rules.dart';
import 'package:PiliPlus/services/sponsor_block/rule/types.dart';

/// 记录并在恢复播放时应用暂停偏好。
void applyResumePreferences(RulePlan plan, RuleInput input, RuleEvent event) {
  for (final segment in input.segments) {
    final visit = plan.state.visits[segment.id]!;
    if (!visit.inside ||
        segment.action != SegmentAction.skip ||
        segment.draft ||
        input.previewId == segment.id ||
        visit.phase == CardPhase.completed) {
      visit.resumeFrom = null;
      continue;
    }

    // 暂停期间的显式卡片动作优先于恢复偏好。
    if (event.id == segment.id && event.isExplicitIntent) {
      visit.resumeFrom = (input.paused || input.waiting) ? ResumeFrom.explicit : null;
      continue;
    }

    if (!eligibility(segment, visit, input, plan.protectedBy[segment.id]).automatic) {
      visit.resumeFrom = null;
      continue;
    }

    if (input.paused) {
      visit.resumeFrom ??= visit.phase == CardPhase.speeding ? ResumeFrom.speed : ResumeFrom.pending;
      continue;
    }

    if (input.waiting || visit.resumeFrom == null) continue;

    final from = visit.resumeFrom!;
    visit.resumeFrom = null;
    if (from == ResumeFrom.explicit) continue;

    final manual =
        (from == ResumeFrom.speed ? input.speedUpResumeAction : input.resumeAction) == 'manual';
    if (manual) {
      visit.auto = false;
      // 复用既有的「暂停倍速」控件，允许用户显式重启。
      if (from == ResumeFrom.speed) {
        visit
          ..excluded = ExcludedReason.pauseSpeed
          ..phase = CardPhase.speedPaused;
      } else {
        visit.phase = CardPhase.pending;
      }
    }
    plan.trace.add(
      RuleTrace(
        segment.id,
        from == ResumeFrom.speed ? RuleIds.resumeSpeed : RuleIds.resumeEntry,
        manual ? 'manual-for-this-visit' : 'follow-segment-policy',
      ),
    );
  }
}
