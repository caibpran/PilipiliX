/// 空降助手的播放侧执行层。
///
/// P3 起，跳过判定完全交给 `SkipRuntime` + 规则引擎：
/// 本 mixin 只负责「取数据 → 建视图模型 → 驱动运行时 → 展示提示」，
/// 不再自己轮询位置、不再持有跳过方式状态。
library;

import 'dart:async' show Timer;
import 'dart:math' as math;

import 'package:PiliPlus/common/widgets/progress_bar/segment_progress_bar.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_model.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_type.dart';
import 'package:PiliPlus/models/common/sponsor_block/skip_type.dart';
import 'package:PiliPlus/models/local/local_segment.dart';
import 'package:PiliPlus/models/local/sb_settings.dart';
import 'package:PiliPlus/models_new/sponsor_block/segment_item.dart';
import 'package:PiliPlus/services/sponsor_block/local_store.dart';
import 'package:PiliPlus/services/sponsor_block/playback_port.dart';
import 'package:PiliPlus/services/sponsor_block/rule/types.dart';
import 'package:PiliPlus/services/sponsor_block/segment_bridge.dart';
import 'package:PiliPlus/services/sponsor_block/skip_runtime.dart';
import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:easy_debounce/easy_throttle.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_design_icons_flutter/material_design_icons_flutter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

mixin BlockConfigMixin {
  late final pgcSkipType = Pref.pgcSkipType;
  late final enablePgcSkip = pgcSkipType != SkipType.disable;
  late final enableSponsorBlock = Pref.sbSettings.enabled;
  late final enableBlock = enableSponsorBlock || enablePgcSkip;
  late final blockColor = Pref.blockColor;

  Color _getColor(SegmentType segment) => blockColor[segment.index];
}

mixin BlockMixin on GetxController {
  BlockConfigMixin get blockConfig;

  late final List<SegmentModel> _segmentList = <SegmentModel>[];

  /// uuid → 模型索引，避免卡片投影时对列表做全量线性查找。
  final Map<String, SegmentModel> _modelIndex = <String, SegmentModel>{};
  late final RxList<Segment> segmentProgressList = <Segment>[].obs;

  /// 提示卡片停留时长：到期自动移除，期间用户可点击（撤销/跳过）或左滑关闭。
  static const _cardTtl = Duration(seconds: 12);

  final Map<Object, Timer> _cardTimers = <Object, Timer>{};
  late final listKey = GlobalKey<AnimatedListState>();
  late final List<Object> listData = [];

  SkipRuntime? _runtime;
  List<LocalSegment> _currentSegments = const [];

  /// 已入列的卡片（`id#visit`），避免同一段重复提示。
  final Set<String> _notifiedCards = <String>{};

  RxString? get videoLabel => null;
  Player? get player;
  bool get autoPlay;
  int? get timeLength;
  bool get preInitPlayer;
  int get currPosInMilliseconds;
  bool get isFullScreen => false;

  bool get isUgc;
  bool get isFileSource => false;
  late final isBlock = isUgc || !blockConfig.enablePgcSkip;

  SbSettings? _cfgCache;
  int _cfgCacheAt = 0;

  /// 运行时读取的配置。`enabled` 兼顾旧开关，避免升级瞬间功能被关闭。
  ///
  /// 运行时每 100ms 读取一次；这里做 300ms 记忆化，把「每轮两次 Hive 读取 +
  /// 两次对象构造」降为约每秒 3 次，同时保证设置页改动在 0.3 秒内生效。
  SbSettings get _settings {
    final now = DateTime.now().millisecondsSinceEpoch;
    final cached = _cfgCache;
    if (cached != null && now - _cfgCacheAt < 300) return cached;
    final base = Pref.sbSettings;
    final config = base.copyWith(
      enabled: base.enabled || blockConfig.enablePgcSkip,
    );
    _cfgCache = config;
    _cfgCacheAt = now;
    return config;
  }

  /// 从本地片段库读取片段。数据只存本机，不向任何服务端拉取或上报。
  Future<void> querySponsorBlock({
    required String bvid,
    required int cid,
  }) async {
    resetBlock();
    final segments = LocalSegmentStore.load(bvid, cid);
    if (segments.isEmpty) return;
    _applySegments(segments);
  }

  /// 接受既有模型（离线下载、番剧 clipInfo、提交面板回显）。
  ///
  /// [bvid]/[cid] 缺失时使用空值，仅影响片段 ID 的合成，不影响本视频播放。
  void handleSBData(List<SegmentItemModel> list, {String? bvid, int? cid}) {
    if (isClosed || list.isEmpty) return;
    final segments = <LocalSegment>[];
    for (final item in list) {
      if (item.segment.length < 2 || item.segment[1] < item.segment[0]) continue;
      if (!isKnownCategory(item.category)) continue;
      segments.add(
        localFromItemModel(
          item,
          bvid: bvid ?? '',
          cid: cid ?? 0,
        ),
      );
    }
    if (segments.isEmpty) return;
    _applySegments(segments);
  }

  void _applySegments(List<LocalSegment> segments) {
    if (isClosed) return;
    _currentSegments = segments
        .where((segment) => segment.isValid)
        .toList()
      ..sort((a, b) => a.start.compareTo(b.start));

    final config = Pref.sbSettings;
    _segmentList
      ..clear()
      ..addAll(
        _currentSegments.map(
          (segment) => SegmentModel.fromLocal(segment, config.policyOf(segment.category)),
        ),
      );
    _modelIndex
      ..clear()
      ..addEntries(_segmentList.map((model) => MapEntry(model.uuid, model)));

    final duration = timeLength ??
        (_currentSegments.isEmpty ? 0 : _currentSegments.last.endMs);
    if (duration > 0) {
      segmentProgressList
        ..clear()
        ..addAll(
          _segmentList.map(
            (item) => Segment(
              start: (item.segment.$1 / duration).clamp(0.0, 1.0),
              end: (item.segment.$2 / duration).clamp(0.0, 1.0),
              color: blockConfig._getColor(item.segmentType),
            ),
          ),
        );
    }

    _syncRuntime();
  }

  /// 建立或复用运行时，并载入当前片段。
  void _syncRuntime() {
    if (isClosed || _currentSegments.isEmpty) return;
    final player = this.player;
    if (player == null) return;

    final runtime = _runtime ??= SkipRuntime(
      port: MediaKitPlaybackPort(player: player, seek: _seekToMs),
      settings: () => _settings,
      onPlan: _onPlan,
      onSkipApplied: _onSkipApplied,
    );
    runtime
      ..attach()
      ..load(_currentSegments);
  }

  Future<void> initSkip() async {
    if (isClosed || _currentSegments.isEmpty) return;
    _syncRuntime();
  }

  Future<void> _seekToMs(int positionMs) async {
    final future = seekTo(Duration(milliseconds: positionMs));
    if (future != null) await future;
  }

  /// 卡片投影：把执行计划的阶段写回视图模型，并在关键阶段入列。
  ///
  /// 入列只发生在需要用户注意的阶段（提前提示 / 等待点击 / 已完成），
  /// 倍速与静音阶段只更新标签，避免卡片刷屏。
  void _onPlan(RulePlan plan, List<LocalSegment> segments) {
    for (final entry in plan.cards.entries) {
      final card = entry.value;
      final model = _modelOf(entry.key);
      if (model == null) continue;
      if (!card.show) continue;

      model.automatic = card.automatic == true;
      // Rx 赋值会触发监听者重建，值未变时不写入。
      if (model.phase.value != card.phase) {
        model.phase.value = card.phase;
      }

      if (card.phase != CardPhase.preview &&
          card.phase != CardPhase.pending &&
          card.phase != CardPhase.completed) {
        continue;
      }
      final key = '${entry.key}#${card.visit}#${card.phase.name}';
      if (!_notifiedCards.add(key)) continue;
      onAddItem(model);
    }
  }

  /// 自动跳过成功：仅提示。卡片由 `_onPlan` 的完成阶段统一入列，
  /// 避免「提示」和「卡片」两套逻辑各自维护一份状态。
  void _onSkipApplied(List<String> ids) {
    for (final id in ids) {
      final model = _modelOf(id);
      if (model == null) continue;
      _skipToast(model);
    }
  }

  SegmentModel? _modelOf(String id) => _modelIndex[id];

  void onAddItem(Object item) {
    if (listData.contains(item)) return;
    listData.insert(0, item);
    listKey.currentState?.insertItem(0);
    _cardTimers.remove(item)?.cancel();
    _cardTimers[item] = Timer(_cardTtl, () {
      _cardTimers.remove(item);
      final index = listData.indexOf(item);
      if (index >= 0) onRemoveItem(index, item);
    });
  }

  void onRemoveItem(int index, Object item) {
    _cardTimers.remove(item)?.cancel();
    EasyThrottle.throttle(
      'onRemoveItem',
      const Duration(milliseconds: 500),
      () {
        try {
          listData.removeAt(index);
          if (listData.isEmpty) {
            _stopSkipTimer();
          }
          listKey.currentState?.removeItem(
            index,
            (context, animation) => buildItem(item, animation),
          );
        } catch (_) {}
      },
    );
  }

  Widget buildItem(Object item, Animation<double> animation) =>
      throw UnimplementedError();

  void _stopSkipTimer() {
    for (final timer in _cardTimers.values) {
      timer.cancel();
    }
    _cardTimers.clear();
  }

  Future<void>? seekTo(Duration duration);

  void _skipToast(SegmentModel item) {
    if (autoPlay && Pref.sbSettings.toast) {
      _showBlockToast('已跳过${item.segmentType.shortTitle}片段');
    }
  }

  /// 卡片点击：已完成则撤销，等待中则执行跳过。
  Future<void> onSkip(SegmentModel item, {bool isSkip = true}) async {
    if (!isSkip) {
      // 仅标注类：只把播放位置移到片段起点。
      try {
        await _seekToMs(item.segment.$1);
        _showBlockToast('已跳至${item.segmentType.shortTitle}');
      } catch (e) {
        if (kDebugMode) debugPrint('failed to jump: $e');
        _showBlockToast('跳转失败');
      }
      return;
    }

    if (_runtime?.toggleSkip(item.uuid) == true) return;

    // 运行时尚未建立（例如播放器未就绪）时退化为直接跳转。
    try {
      await _seekToMs(item.segment.$2);
      _skipToast(item);
    } catch (e) {
      if (kDebugMode) debugPrint('failed to skip: $e');
      _showBlockToast('${item.segmentType.shortTitle}片段跳过失败');
    }
  }

  void _showBlockToast(String msg) {
    SmartDialog.showToast(
      msg,
      alignment: isFullScreen ? const Alignment(0, 0.7) : null,
    );
  }

  void showSBDetail() {
    showDialog(
      context: Get.context!,
      builder: (context) => SimpleDialog(
        clipBehavior: .hardEdge,
        contentPadding: const .symmetric(vertical: 10),
        children: _segmentList
            .map(
              (item) => ListTile(
                dense: true,
                title: Text.rich(
                  TextSpan(
                    children: [
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Container(
                          height: 10,
                          width: 10,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: blockConfig._getColor(item.segmentType),
                          ),
                        ),
                        style: const TextStyle(fontSize: 14, height: 1),
                      ),
                      TextSpan(
                        text: ' ${item.segmentType.title}',
                        style: const TextStyle(fontSize: 14, height: 1),
                      ),
                    ],
                  ),
                ),
                contentPadding: const EdgeInsets.only(left: 16, right: 8),
                subtitle: Text(
                  '${DurationUtils.formatDuration(item.segment.$1 / 1000)} 至 '
                  '${DurationUtils.formatDuration(item.segment.$2 / 1000)}',
                  style: const TextStyle(fontSize: 13),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      item.policyLabel,
                      style: const TextStyle(fontSize: 13),
                    ),
                    if (item.segment.$2 != 0 && item.canJump)
                      SizedBox(
                        width: 36,
                        height: 36,
                        child: IconButton(
                          tooltip: item.policy == Policy.mark
                              ? '跳至此片段'
                              : '跳过此片段',
                          onPressed: () {
                            Get.back();
                            onSkip(item, isSkip: item.policy != Policy.mark);
                          },
                          style: IconButton.styleFrom(
                            padding: EdgeInsets.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          icon: Icon(
                            item.policy == Policy.mark
                                ? Icons.my_location
                                : MdiIcons.debugStepOver,
                            size: 18,
                            color: ColorScheme.of(
                              context,
                            ).onSurface.withValues(alpha: 0.7),
                          ),
                        ),
                      )
                    else
                      const SizedBox(width: 10),
                  ],
                ),
              ),
            )
            .toList(),
      ),
    );
  }

  /// 释放运行时并恢复我方占用的倍速/音量。
  void cancelBlockListener() {
    _runtime?.dispose();
    _runtime = null;
  }

  void resetBlock() {
    cancelBlockListener();
    _currentSegments = const [];
    _notifiedCards.clear();
    videoLabel?.value = '';
    _segmentList.clear();
    _modelIndex.clear();
    segmentProgressList.clear();
  }

  /// 首段预跳：仅对自动策略且尚未处理过的片段生效。
  Duration? getFirstSegment([int pos = 0]) {
    for (final item in _segmentList..sort()) {
      final (start, end) = item.segment;
      if (start == end) continue;
      if (start - pos < 100) {
        if (item.policy == Policy.auto && !item.hasSkipped) {
          _skipToast(item);
          item.hasSkipped = true;
          pos = math.max(pos, end);
        }
      } else {
        break;
      }
    }
    if (pos != 0) return Duration(milliseconds: pos);
    return null;
  }

  @override
  void onClose() {
    _stopSkipTimer();
    if (blockConfig.enableBlock) {
      resetBlock();
    }
    super.onClose();
  }
}
