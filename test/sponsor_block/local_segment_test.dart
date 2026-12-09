/// 本地片段模型与配置迁移测试。
///
/// 重点守护两处高风险约定：
/// 1. 存储/导出用秒，引擎用毫秒，转换只能发生在 `startMs`/`endMs`；
/// 2. 旧 `SkipType` → 新 `Policy` 的映射（含 `skipOnce → auto` 的既定决策）。
library;

import 'package:PiliPlus/models/local/local_segment.dart';
import 'package:PiliPlus/models/local/sb_settings.dart';
import 'package:PiliPlus/services/sponsor_block/rule/types.dart';
import 'package:flutter_test/flutter_test.dart';

LocalSegment segment({
  String id = 'S1',
  double start = 12.345,
  double end = 45.678,
  double? duration = 600,
}) => LocalSegment(
  id: id,
  bvid: 'BV1xx411c7mD',
  cid: 123456789,
  category: 'sponsor',
  action: 'skip',
  start: start,
  end: end,
  videoDuration: duration,
  createdAt: 1000,
  updatedAt: 2000,
);

void main() {
  group('LocalSegment', () {
    test('internal json round-trips without precision loss', () {
      final original = segment();
      final restored = LocalSegment.fromJson(
        Map<String, dynamic>.from(original.toJson()),
      )!;
      expect(restored.id, original.id);
      expect(restored.bvid, original.bvid);
      expect(restored.cid, original.cid);
      expect(restored.start, original.start);
      expect(restored.end, original.end);
      expect(restored.videoDuration, original.videoDuration);
      expect(restored.source, SegmentSource.local);
    });

    test('millisecond accessors convert seconds exactly once', () {
      final item = segment(start: 12.345, end: 45.678);
      expect(item.startMs, 12345);
      expect(item.endMs, 45678);
      expect(item.durationMs, 33333);
    });

    test('sponsorblock export uses videoID, string cid and seconds', () {
      final json = segment().toSponsorBlockJson();
      expect(json['videoID'], 'BV1xx411c7mD');
      expect(json['cid'], '123456789');
      expect(json['UUID'], 'S1');
      expect(json['category'], 'sponsor');
      expect(json['actionType'], 'skip');
      expect(json['segment'], [12.345, 45.678]);
      expect(json['locked'], 0);
    });

    test('sponsorblock import accepts server shape with fallbacks', () {
      final imported = LocalSegment.fromSponsorBlockJson(
        {
          'UUID': 'uuid-1',
          'category': 'intro',
          'actionType': 'skip',
          'segment': [1, 9.5],
          'videoDuration': 100,
        },
        fallbackBvid: 'BVfallback',
        fallbackCid: 42,
      )!;
      expect(imported.bvid, 'BVfallback');
      expect(imported.cid, 42);
      expect(imported.start, 1);
      expect(imported.end, 9.5);
      expect(imported.source, SegmentSource.imported);
    });

    test('import rejects entries without locator or segment', () {
      expect(LocalSegment.fromSponsorBlockJson({'segment': [1, 2]}), isNull);
      expect(
        LocalSegment.fromSponsorBlockJson({'videoID': 'BV1', 'cid': '1'}),
        isNull,
      );
      expect(
        LocalSegment.fromSponsorBlockJson({'videoID': 'BV1', 'cid': 1, 'segment': ['a', 'b']}),
        isNull,
      );
    });

    test('validity rejects empty, negative and out-of-duration ranges', () {
      expect(segment(start: 10, end: 10).isValid, isFalse);
      expect(segment(start: -1, end: 10).isValid, isFalse);
      expect(segment(start: 10, end: 20, duration: 10).isValid, isFalse);
      expect(segment(start: 10, end: 20, duration: 600).isValid, isTrue);
    });

    test('identity buckets start and end to 500ms', () {
      final a = segment(start: 10.0, end: 20.0);
      final b = segment(start: 10.2, end: 20.3);
      final c = segment(start: 10.9, end: 20.0);
      expect(localSegmentIdentity(a), localSegmentIdentity(b));
      expect(localSegmentIdentity(a) == localSegmentIdentity(c), isFalse);
    });

    test('unknown category guard protects color lookup', () {
      expect(isKnownCategory('sponsor'), isTrue);
      expect(isKnownCategory('not_a_category'), isFalse);
    });
  });

  group('SbSettings legacy migration', () {
    test('skipOnce maps to auto per confirmed decision', () {
      final settings = SbSettings.migrateFromLegacy(
        enabled: true,
        // 顺序：sponsor, selfpromo, exclusive_access, interaction, ...
        legacySkipTypes: [1, 2, 3, 4, 0],
        legacyMinDurationSeconds: 1.5,
        toast: false,
      );
      expect(settings.enabled, isTrue);
      expect(settings.policyOf('sponsor'), Policy.auto);
      expect(settings.policyOf('selfpromo'), Policy.manual);
      expect(settings.policyOf('exclusive_access'), Policy.mark);
      expect(settings.policyOf('interaction'), Policy.ignore);
      expect(settings.minDurationMs, 1500);
      expect(settings.toast, isFalse);
    });

    test('missing legacy list falls back to default policy', () {
      final settings = SbSettings.migrateFromLegacy(
        enabled: false,
        legacySkipTypes: null,
        legacyMinDurationSeconds: 0,
        toast: true,
      );
      expect(settings.policyOf('sponsor'), SbSettings.defaultPolicy);
      expect(settings.policyOf('anything_else'), SbSettings.defaultPolicy);
      expect(settings.minDurationMs, 0);
    });

    test('map round-trip preserves policy and resume actions', () {
      const original = SbSettings(
        enabled: true,
        policy: {'sponsor': Policy.manual, 'intro': Policy.ignore},
        minDurationMs: 2000,
        enableSpeedUp: true,
        speedUpRate: 2.5,
        skipResumeAction: ResumeAction.manual,
      );
      final restored = SbSettings.fromMap(original.toMap());
      expect(restored.enabled, isTrue);
      expect(restored.policyOf('sponsor'), Policy.manual);
      expect(restored.policyOf('intro'), Policy.ignore);
      expect(restored.minDurationMs, 2000);
      expect(restored.enableSpeedUp, isTrue);
      expect(restored.speedUpRate, 2.5);
      expect(restored.skipResumeAction, ResumeAction.manual);
      expect(restored.speedUpResumeAction, ResumeAction.follow);
    });

    test('preferences map to engine input without unit drift', () {
      const settings = SbSettings(
        enableSpeedUp: true,
        speedUpRate: 3,
        minDurationMs: 1500,
        advanceSkipNotice: true,
        previewLeadMs: 4000,
        dontShowNotice: true,
      );
      final prefs = settings.toRulePreferences();
      expect(prefs.enableSpeedUp, isTrue);
      expect(prefs.speedUpPlaybackRate, 3);
      expect(prefs.minDurationMs, 1500);
      expect(prefs.previewLeadMs, 4000);
      expect(prefs.dontShowNotice, isTrue);
      expect(prefs.skipResumeAction, 'continue');
    });
  });
}
