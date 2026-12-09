/// 跳过规则引擎的类型定义。
///
/// 移植自 BilibiliSponsorBlock/plugin `src/content/skipRules/types.ts`（GPL-3.0）。
/// 唯一的结构性改动：时间单位统一为 **毫秒（int）**，与 PiliPlus 既有
/// `SegmentModel.segment` 元组、`media_kit` 的 `Duration` 保持一致。
/// 插件侧为秒（double），移植时所有时间常量已按毫秒换算，禁止再混用秒。
///
/// 引擎输入只含值类型：不读配置对象、不读 DOM、不读网络、不读系统时钟。
library;

/// 分类策略，对应插件 `Policy`。
enum Policy {
  /// 每次经过都自动处理。
  auto,

  /// 进入区间后等待用户动作。
  manual,

  /// 仅标注，不处理。
  mark,

  /// 完全忽略。
  ignore,
}

/// 片段动作，对应插件 `SegmentAction`。
enum SegmentAction { skip, mute, poi, full }

/// 提示卡片阶段，对应插件 `CardPhase`。
enum CardPhase {
  /// 区间开始前提前提示。
  preview,

  /// 等待处理。
  pending,

  /// 倍速中。
  speeding,

  /// 倍速被暂停。
  speedPaused,

  /// 静音中。
  muted,

  /// 已完成。
  completed,
}

/// 显式动作来源，对应插件 `Visit.manual`。
enum ManualMode { mute, speed }

/// 本次经过被排除的原因，对应插件 `Visit.excluded`。
enum ExcludedReason {
  dismiss,
  cancel,
  undo,
  pauseSpeed,
  userRate,
}

/// 暂停后恢复偏好来源，对应插件 `Visit.resumeFrom`。
enum ResumeFrom { pending, speed, explicit }

/// 规则引擎输入设置，对应插件 `PolicySettings`。
class PolicySettings {
  const PolicySettings({
    this.autoSkipOnMusicVideos = false,
    this.manualSkipOnFullVideo = false,
    this.muteSegments = true,
    this.minDurationMs = 0,
  });

  final bool autoSkipOnMusicVideos;
  final bool manualSkipOnFullVideo;
  final bool muteSegments;

  /// 短于该值的片段仅标注；0 表示不限制。
  final int minDurationMs;
}

/// 视频层面的事实，对应插件 `VideoPolicyFacts`。
class VideoPolicyFacts {
  const VideoPolicyFacts({
    this.hasMusic = false,
    this.fullVideoCategories = const {},
  });

  final bool hasMusic;
  final Set<String> fullVideoCategories;
}

/// 一条规则判定痕迹，用于调试页与测试断言。
class RuleTrace {
  const RuleTrace(this.id, this.rule, this.result, [this.relatedIds]);

  final String id;
  final String rule;
  final String result;
  final List<String>? relatedIds;

  @override
  String toString() => '$rule:$result';
}

/// 参与判定的片段。对应插件 `RuleSegment`。
class RuleSegment {
  const RuleSegment({
    required this.id,
    required this.start,
    required this.end,
    required this.action,
    required this.policy,
    this.category,
    this.hidden = false,
    this.externalSource = false,
    this.draft = false,
    this.policyTrace = const [],
  });

  final String id;

  /// 起始时间（毫秒，含）。
  final int start;

  /// 结束时间（毫秒，不含）。
  final int end;

  final SegmentAction action;

  /// 经 [prepareSegmentPolicies] 派生后的有效策略。
  final Policy policy;

  final String? category;
  final bool hidden;
  final bool externalSource;
  final bool draft;
  final List<RuleTrace> policyTrace;

  int get durationMs => end - start;

  RuleSegment copyWith({Policy? policy, List<RuleTrace>? policyTrace}) =>
      RuleSegment(
        id: id,
        start: start,
        end: end,
        action: action,
        policy: policy ?? this.policy,
        category: category,
        hidden: hidden,
        externalSource: externalSource,
        draft: draft,
        policyTrace: policyTrace ?? this.policyTrace,
      );

  /// 左闭右开区间判定，对应插件 `contains`。
  bool contains(int timeMs) => timeMs >= start && timeMs < end;
}

/// 单次「经过」的状态。对应插件 `Visit`。
class Visit {
  Visit({
    this.number = 0,
    this.inside = false,
    this.entered = false,
    this.auto = true,
    this.automatic,
    this.manual,
    this.resumeFrom,
    this.excluded,
    this.overlapOverride = false,
    this.phase,
    this.start = 0,
    this.end = 0,
  });

  /// 第几次进入该区间。
  int number;

  bool inside;
  bool entered;

  /// 本次进入是否允许自动判定（受拖入策略控制）。
  bool auto;

  /// 经过策略、意图与重叠限制后的有效自动资格。
  bool? automatic;

  ManualMode? manual;
  ResumeFrom? resumeFrom;
  ExcludedReason? excluded;
  bool overlapOverride;
  CardPhase? phase;
  int start;
  int end;

  Visit copy() => Visit(
    number: number,
    inside: inside,
    entered: entered,
    auto: auto,
    automatic: automatic,
    manual: manual,
    resumeFrom: resumeFrom,
    excluded: excluded,
    overlapOverride: overlapOverride,
    phase: phase,
    start: start,
    end: end,
  );
}

/// 用户正在复核的区间，用于撤销后的回看保护。
class Review {
  const Review(this.action);

  final SegmentAction action;
}

/// 引擎的持久状态。对应插件 `RuleState`；每轮由调用方保存 `plan.state`。
class RuleState {
  RuleState({this.timeMs, Map<String, Visit>? visits, Map<String, Review>? reviews})
    : visits = visits ?? <String, Visit>{},
      reviews = reviews ?? <String, Review>{};

  int? timeMs;
  final Map<String, Visit> visits;
  final Map<String, Review> reviews;

  RuleState copy() => RuleState(
    timeMs: timeMs,
    visits: visits.map((key, value) => MapEntry(key, value.copy())),
    reviews: Map<String, Review>.from(reviews),
  );
}

RuleState emptyRuleState() => RuleState();

/// 卡片计时方式，对应插件 `RuleCardClock`。
enum CardClockKind { media, display }

class RuleCardClock {
  const RuleCardClock.media({required this.deadline, required this.boundary})
    : kind = CardClockKind.media;

  const RuleCardClock.display()
    : kind = CardClockKind.display,
      deadline = null,
      boundary = null;

  final CardClockKind kind;

  /// 媒体时间轴上的截止点（毫秒）。
  final int? deadline;

  /// `start` 或 `end`。
  final String? boundary;
}

/// 提示卡片，对应插件 `RuleCard`。仅由执行计划派生，不反向影响播放。
class RuleCard {
  const RuleCard({
    required this.show,
    required this.clock,
    required this.visit,
    required this.phase,
    this.deadline,
    this.automatic,
  });

  final bool show;
  final RuleCardClock clock;
  final int visit;
  final CardPhase phase;
  final int? deadline;
  final bool? automatic;
}

/// 待执行的位置跳转。
class RuleSeek {
  const RuleSeek({required this.timeMs, required this.ids, required this.reason});

  final int timeMs;
  final List<String> ids;

  /// `skip`（跳过）或 `undo`（撤销回退）。
  final String reason;
}

/// 引擎输入。对应插件 `RuleInput`。
class RuleInput {
  const RuleInput({
    required this.timeMs,
    required this.segments,
    this.policySettings = const PolicySettings(),
    this.videoFacts = const VideoPolicyFacts(),
    this.paused = false,
    this.waiting = false,
    this.disabled = false,
    this.speedUp = false,
    this.speedUpRate = 2.0,
    this.skipOnEntry = true,
    this.resumeAction = 'continue',
    this.speedUpResumeAction = 'continue',
    this.previewLeadMs = 0,
    this.showNotices = true,
    this.editing = false,
    this.includeOtherSegments = true,
    this.previewId,
  });

  final PolicySettings policySettings;
  final VideoPolicyFacts videoFacts;
  final int timeMs;
  final List<RuleSegment> segments;
  final bool paused;
  final bool waiting;
  final bool disabled;
  final bool speedUp;
  final double speedUpRate;

  /// 拖入区间内是否允许自动处理。
  final bool skipOnEntry;

  /// `continue` 或 `manual`。
  final String resumeAction;
  final String speedUpResumeAction;

  /// 区间开始前提前提示的提前量（毫秒）。
  final int previewLeadMs;

  final bool showNotices;
  final bool editing;
  final bool includeOtherSegments;
  final String? previewId;

  RuleInput copyWith({
    PolicySettings? policySettings,
    VideoPolicyFacts? videoFacts,
    int? timeMs,
    List<RuleSegment>? segments,
    bool? paused,
    bool? waiting,
    bool? disabled,
    bool? speedUp,
    double? speedUpRate,
    bool? skipOnEntry,
    String? resumeAction,
    String? speedUpResumeAction,
    int? previewLeadMs,
    bool? showNotices,
    bool? editing,
    bool? includeOtherSegments,
    String? previewId,
  }) => RuleInput(
    policySettings: policySettings ?? this.policySettings,
    videoFacts: videoFacts ?? this.videoFacts,
    timeMs: timeMs ?? this.timeMs,
    segments: segments ?? this.segments,
    paused: paused ?? this.paused,
    waiting: waiting ?? this.waiting,
    disabled: disabled ?? this.disabled,
    speedUp: speedUp ?? this.speedUp,
    speedUpRate: speedUpRate ?? this.speedUpRate,
    skipOnEntry: skipOnEntry ?? this.skipOnEntry,
    resumeAction: resumeAction ?? this.resumeAction,
    speedUpResumeAction: speedUpResumeAction ?? this.speedUpResumeAction,
    previewLeadMs: previewLeadMs ?? this.previewLeadMs,
    showNotices: showNotices ?? this.showNotices,
    editing: editing ?? this.editing,
    includeOtherSegments: includeOtherSegments ?? this.includeOtherSegments,
    previewId: previewId ?? this.previewId,
  );
}

/// 事件类型，对应插件 `RuleEvent` 的 `kind` 联合。
enum RuleEventKind {
  time,
  seek,
  resume,
  data,
  pause,
  handoff,
  editEnd,
  dismiss,
  undo,
  skip,
  pauseSpeed,
  resumeSpeed,
  allow,
  deny,
  applied,
  userRate,
}

/// 事件。对应插件 `RuleEvent` 联合类型，用单一类型承载可选字段。
class RuleEvent {
  const RuleEvent(this.kind, {this.id, this.forceSeek = false, this.ids = const []});

  const RuleEvent.time() : this(RuleEventKind.time);
  const RuleEvent.seek() : this(RuleEventKind.seek);
  const RuleEvent.resume() : this(RuleEventKind.resume);
  const RuleEvent.data() : this(RuleEventKind.data);
  const RuleEvent.pause() : this(RuleEventKind.pause);
  const RuleEvent.handoff() : this(RuleEventKind.handoff);
  const RuleEvent.editEnd() : this(RuleEventKind.editEnd);

  final RuleEventKind kind;
  final String? id;
  final bool forceSeek;
  final List<String> ids;

  /// 对应 TS 的 `'id' in event`。
  bool get hasId => id != null;

  /// 跳过/撤销/放行/恢复倍速这类「用户显式意向」事件。
  bool get isExplicitIntent =>
      kind == RuleEventKind.skip ||
      kind == RuleEventKind.allow ||
      kind == RuleEventKind.resumeSpeed;
}

/// 播放效果保留状态：暂停或缓冲期间不得新起动作，但已生效效果可保留。
class RetainEffects {
  RetainEffects({this.speed = false, this.mute = false});

  bool speed;
  bool mute;
}

/// 一轮判定结果。对应插件 `RulePlan`。
class RulePlan {
  RulePlan({required this.state, required this.trace})
    : cards = <String, RuleCard>{},
      speed = <String>[],
      mute = <String>[],
      protectedBy = <String, List<String>>{},
      retain = RetainEffects();

  final RuleState state;
  final Map<String, RuleCard> cards;
  final List<String> speed;
  final List<String> mute;
  RuleSeek? seek;
  String? poi;
  final RetainEffects retain;

  /// 被其他「复核中」区间保护、从而失去自动资格的片段。
  final Map<String, List<String>> protectedBy;

  final List<RuleTrace> trace;
}

/// 播放器状态快照，对应插件 `PlaybackState`。
class PlaybackState {
  const PlaybackState({required this.rate, required this.muted, this.speed, this.mute});

  final double rate;
  final bool muted;
  final SpeedOwnership? speed;
  final MuteOwnership? mute;

  double get effectiveRate => rate;
}

/// 我方对播放速率的所有权记录。
class SpeedOwnership {
  const SpeedOwnership({required this.original, required this.target});

  final double original;
  final double target;
}

/// 我方对静音的所有权记录。
class MuteOwnership {
  const MuteOwnership({required this.original});

  final bool original;
}
