/// 空降助手设置页（P4 重写）。
///
/// 与旧版的根本差异：配置写入 `sbSettings`（分类 → 四档策略），直接驱动规则引擎；
/// 不再写 `blockSettings`（旧 `SkipType`，仅保留只读以便回退）。
/// 片段数据完全本地化：本页提供导出、导入与清空，不涉及任何服务端。
library;

import 'dart:convert' show utf8;
import 'dart:typed_data' show Uint8List;

import 'package:PiliPlus/common/widgets/dialog/simple_dialog_option.dart';
import 'package:PiliPlus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_type.dart';
import 'package:PiliPlus/models/local/sb_settings.dart';
import 'package:PiliPlus/services/sponsor_block/local_store.dart';
import 'package:PiliPlus/services/sponsor_block/rule/types.dart';
import 'package:PiliPlus/utils/date_utils.dart';
import 'package:PiliPlus/utils/filtering_text.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/storage_utils.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_design_icons_flutter/material_design_icons_flutter.dart';
import 'package:material_ui/material_ui.dart';

class SponsorBlockPage extends StatefulWidget {
  const SponsorBlockPage({super.key});

  @override
  State<SponsorBlockPage> createState() => _SponsorBlockPageState();
}

class _SponsorBlockPageState extends State<SponsorBlockPage> {
  static const _sourceUrl = 'https://github.com/BilibiliSponsorBlock/plugin';

  SbSettings _config = Pref.sbSettings;
  int _videoCount = 0;
  int _segmentCount = 0;

  @override
  void initState() {
    super.initState();
    _refreshStats();
  }

  void _refreshStats() {
    setState(() {
      _videoCount = LocalSegmentStore.videoCount;
      _segmentCount = LocalSegmentStore.segmentCount;
    });
  }

  Future<void> _save(SbSettings next) async {
    setState(() => _config = next);
    await Pref.saveSbSettings(next);
  }

  // —— 通用行 ——

  Widget _switchTile({
    required String title,
    String? subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
    IconData? icon,
  }) => ListTile(
    dense: true,
    leading: icon == null ? null : Icon(icon, size: 22),
    title: Text(title, style: const TextStyle(fontSize: 15)),
    subtitle: subtitle == null
        ? null
        : Text(subtitle, style: const TextStyle(fontSize: 12)),
    trailing: Transform.scale(
      alignment: Alignment.centerRight,
      scale: 0.8,
      child: Switch(value: value, onChanged: onChanged),
    ),
    onTap: () => onChanged(!value),
  );

  Widget _valueTile({
    required String title,
    String? subtitle,
    required String value,
    required VoidCallback onTap,
    IconData? icon,
  }) => ListTile(
    dense: true,
    leading: icon == null ? null : Icon(icon, size: 22),
    title: Text(title, style: const TextStyle(fontSize: 15)),
    subtitle: subtitle == null
        ? null
        : Text(subtitle, style: const TextStyle(fontSize: 12)),
    trailing: Text(value, style: const TextStyle(fontSize: 13)),
    onTap: onTap,
  );

  Widget _actionTile({
    required String title,
    String? subtitle,
    required IconData icon,
    required VoidCallback onTap,
    Color? color,
  }) => ListTile(
    dense: true,
    leading: Icon(icon, size: 22, color: color),
    title: Text(title, style: TextStyle(fontSize: 15, color: color)),
    subtitle: subtitle == null
        ? null
        : Text(subtitle, style: const TextStyle(fontSize: 12)),
    onTap: onTap,
  );

  // —— 分类策略 ——

  String _policyLabel(Policy policy) => switch (policy) {
    Policy.auto => '自动跳过',
    Policy.manual => '手动跳过',
    Policy.mark => '仅标注',
    Policy.ignore => '忽略',
  };

  String _policyHint(Policy policy) => switch (policy) {
    Policy.auto => '每次经过都自动处理（与插件一致）',
    Policy.manual => '进入片段后等待点击',
    Policy.mark => '只在进度条上标注位置',
    Policy.ignore => '完全不处理该分类',
  };

  Future<void> _pickPolicy(SegmentType type) async {
    final current = _config.policyOf(type.name);
    final selected = await showModalBottomSheet<Policy>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Pref.blockColor[type.index],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      type.title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                type.description,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.outline,
                ),
              ),
            ),
            const SizedBox(height: 8),
            for (final policy in Policy.values)
              ListTile(
                dense: true,
                title: Text(_policyLabel(policy)),
                subtitle: Text(
                  _policyHint(policy),
                  style: const TextStyle(fontSize: 12),
                ),
                trailing: policy == current
                    ? const Icon(Icons.check, size: 20)
                    : null,
                onTap: () => Navigator.of(context).pop(policy),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (selected == null || selected == current) return;
    await _save(
      _config.copyWith(policy: {..._config.policy, type.name: selected}),
    );
  }

  // —— 数值输入 ——

  Future<void> _editNumber({
    required String title,
    required String suffix,
    required double value,
    required ValueChanged<double> onDone,
  }) async {
    final controller = TextEditingController(text: value.toString());
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextFormField(
          controller: controller,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: FilteringText.decimal,
          decoration: InputDecoration(suffixText: suffix),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final parsed = double.tryParse(controller.text);
    if (parsed == null) {
      SmartDialog.showToast('请输入有效数字');
      return;
    }
    onDone(parsed);
  }

  // —— 导出 / 导入 / 清空 ——

  Future<void> _export() async {
    if (LocalSegmentStore.segmentCount == 0) {
      SmartDialog.showToast('本地片段库为空');
      return;
    }
    final json = LocalSegmentStore.exportJson();
    final stamp = DateFormatUtils.only0_9.format(DateTime.now());
    await StorageUtils.saveBytes2File(
      name: 'piliplus_sponsorblock_$stamp.json',
      bytes: Uint8List.fromList(utf8.encode(json)),
    );
  }

  Future<MergeStrategy?> _pickStrategy() => showDialog<MergeStrategy>(
    context: context,
    builder: (context) => SimpleDialog(
      contentPadding: const .symmetric(vertical: 10),
      children: [
        DialogOption(
          child: const Text('合并（推荐）'),
          onPressed: () => Navigator.of(context).pop(MergeStrategy.merge),
        ),
        DialogOption(
          child: const Text('覆盖同视频'),
          onPressed: () => Navigator.of(context).pop(MergeStrategy.overwrite),
        ),
        DialogOption(
          child: const Text('跳过已有视频'),
          onPressed: () =>
              Navigator.of(context).pop(MergeStrategy.skipExisting),
        ),
      ],
    ),
  );

  Future<void> _import() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['json'],
    );
    if (file == null) return;

    final Uint8List bytes;
    try {
      bytes = await file.readAsBytes();
    } catch (error) {
      SmartDialog.showToast('读取失败：$error');
      return;
    }

    final strategy = await _pickStrategy();
    if (strategy == null) return;

    final report = await LocalSegmentStore.importJson(
      utf8.decode(bytes, allowMalformed: true),
      strategy: strategy,
    );
    _refreshStats();
    SmartDialog.showToast('导入完成：$report');
  }

  Future<void> _clear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空本地片段库'),
        content: const Text('将删除本机保存的全部片段，且无法恢复。建议先导出备份。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await LocalSegmentStore.clear();
    _refreshStats();
    SmartDialog.showToast('已清空本地片段库');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final divider = Divider(
      height: 1,
      thickness: 1,
      color: theme.colorScheme.outlineVariant.withValues(alpha: 0.2),
    );
    final dividerL = Divider(
      height: 16,
      thickness: 8,
      color: theme.colorScheme.surfaceContainerLowest,
    );
    final sectionStyle = TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w600,
      color: theme.colorScheme.primary,
    );

    return SimpleScaffold(
      appBar: AppBar(title: const Text('空降助手')),
      body: ListView(
        padding: EdgeInsets.only(
          bottom: 24 + MediaQuery.viewPaddingOf(context).bottom,
        ),
        children: [
          _switchTile(
            title: '启用空降助手',
            subtitle: '处理本地标注或导入的片段',
            icon: Icons.shield_outlined,
            value: _config.enabled,
            onChanged: (value) => _save(_config.copyWith(enabled: value)),
          ),
          divider,
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text('本地片段库', style: sectionStyle),
          ),
          _valueTile(
            title: '已收录',
            value: '$_videoCount 个视频 / $_segmentCount 段',
            icon: Icons.storage_outlined,
            onTap: _refreshStats,
          ),
          _actionTile(
            title: '导出为 JSON',
            subtitle: 'SponsorBlock 兼容数组，可与浏览器插件互通',
            icon: Icons.upload_file,
            onTap: _export,
          ),
          _actionTile(
            title: '从文件导入',
            subtitle: '支持本应用导出格式与服务端原始数组',
            icon: Icons.download_outlined,
            onTap: _import,
          ),
          _actionTile(
            title: '清空本地片段库',
            icon: Icons.delete_outline,
            color: theme.colorScheme.error,
            onTap: _clear,
          ),
          dividerL,
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text('分类处理方式', style: sectionStyle),
          ),
          for (final type in SegmentType.values)
            ListTile(
              dense: true,
              leading: Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Pref.blockColor[type.index],
                ),
              ),
              title: Text(type.title, style: const TextStyle(fontSize: 15)),
              subtitle: Text(
                _policyHint(_config.policyOf(type.name)),
                style: const TextStyle(fontSize: 12),
              ),
              trailing: Text(
                _policyLabel(_config.policyOf(type.name)),
                style: const TextStyle(fontSize: 13),
              ),
              onTap: () => _pickPolicy(type),
            ),
          dividerL,
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text('处理规则', style: sectionStyle),
          ),
          _valueTile(
            title: '最短片段时长',
            subtitle: '短于该值的片段仅标注，不处理',
            value: '${(_config.minDurationMs / 1000).toStringAsFixed(1)} 秒',
            icon: Icons.timer_outlined,
            onTap: () => _editNumber(
              title: '最短片段时长',
              suffix: '秒',
              value: _config.minDurationMs / 1000,
              onDone: (value) => _save(
                _config.copyWith(
                  minDurationMs: (value.clamp(0, 60) * 1000).round(),
                ),
              ),
            ),
          ),
          _switchTile(
            title: '倍速代替跳过',
            subtitle: '片段内加速播放，而不是直接跳到段尾',
            icon: Icons.fast_forward_outlined,
            value: _config.enableSpeedUp,
            onChanged: (value) => _save(_config.copyWith(enableSpeedUp: value)),
          ),
          if (_config.enableSpeedUp)
            _valueTile(
              title: '倍速倍率',
              subtitle: '取值 1.1 – 16',
              value: '${_config.speedUpRate.toStringAsFixed(1)}x',
              icon: Icons.speed,
              onTap: () => _editNumber(
                title: '倍速倍率',
                suffix: 'x',
                value: _config.speedUpRate,
                onDone: (value) =>
                    _save(_config.copyWith(speedUpRate: value.clamp(1.1, 16))),
              ),
            ),
          _switchTile(
            title: '允许静音类片段',
            subtitle: '关闭后，标记为「静音」的片段将被忽略',
            icon: Icons.volume_off_outlined,
            value: _config.muteSegments,
            onChanged: (value) => _save(_config.copyWith(muteSegments: value)),
          ),
          _switchTile(
            title: '拖入片段时自动处理',
            subtitle: '关闭后，手动拖动进入片段不会自动跳过',
            icon: Icons.swipe_outlined,
            value: _config.skipOnSeekToSegment,
            onChanged: (value) =>
                _save(_config.copyWith(skipOnSeekToSegment: value)),
          ),
          _switchTile(
            title: '音乐视频自动跳过',
            subtitle: '音乐类视频的推广片段不等待手动确认',
            icon: Icons.music_note_outlined,
            value: _config.autoSkipOnMusicVideos,
            onChanged: (value) =>
                _save(_config.copyWith(autoSkipOnMusicVideos: value)),
          ),
          _switchTile(
            title: '整片标记改为手动',
            subtitle: '被标记为整片推广的视频，改为进入后手动确认',
            icon: Icons.flag_outlined,
            value: _config.manualSkipOnFullVideo,
            onChanged: (value) =>
                _save(_config.copyWith(manualSkipOnFullVideo: value)),
          ),
          dividerL,
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text('提示与恢复', style: sectionStyle),
          ),
          _switchTile(
            title: '跳过时显示提示',
            icon: Icons.notifications_none,
            value: !_config.dontShowNotice,
            onChanged: (value) =>
                _save(_config.copyWith(dontShowNotice: !value)),
          ),
          _switchTile(
            title: '到达前提前提示',
            subtitle: '在片段开始前弹出提示，可提前取消',
            icon: Icons.upcoming_outlined,
            value: _config.advanceSkipNotice,
            onChanged: (value) =>
                _save(_config.copyWith(advanceSkipNotice: value)),
          ),
          if (_config.advanceSkipNotice)
            _valueTile(
              title: '提前量',
              value: '${(_config.previewLeadMs / 1000).toStringAsFixed(1)} 秒',
              icon: Icons.hourglass_bottom,
              onTap: () => _editNumber(
                title: '提前量',
                suffix: '秒',
                value: _config.previewLeadMs / 1000,
                onDone: (value) => _save(
                  _config.copyWith(
                    previewLeadMs: (value.clamp(0, 30) * 1000).round(),
                  ),
                ),
              ),
            ),
          _valueTile(
            title: '暂停后恢复（跳过类）',
            subtitle: '自动跳过前若暂停了视频，恢复时的处理方式',
            value: _config.skipResumeAction == ResumeAction.follow
                ? '继续自动'
                : '改为手动',
            icon: Icons.play_circle_outline,
            onTap: () => _save(
              _config.copyWith(
                skipResumeAction:
                    _config.skipResumeAction == ResumeAction.follow
                    ? ResumeAction.manual
                    : ResumeAction.follow,
              ),
            ),
          ),
          _valueTile(
            title: '暂停后恢复（倍速类）',
            value: _config.speedUpResumeAction == ResumeAction.follow
                ? '继续自动'
                : '改为手动',
            icon: Icons.slow_motion_video,
            onTap: () => _save(
              _config.copyWith(
                speedUpResumeAction:
                    _config.speedUpResumeAction == ResumeAction.follow
                    ? ResumeAction.manual
                    : ResumeAction.follow,
              ),
            ),
          ),
          dividerL,
          const ListTile(
            dense: true,
            leading: Icon(Icons.info_outline, size: 22),
            title: Text('数据只存本机', style: TextStyle(fontSize: 15)),
            subtitle: Text(
              '片段不会上传到任何服务器，也不上报观看行为；换机请用导出/导入。',
              style: TextStyle(fontSize: 12),
            ),
          ),
          ListTile(
            dense: true,
            leading: const Icon(MdiIcons.github, size: 22),
            title: const Text('规则引擎来源', style: TextStyle(fontSize: 15)),
            subtitle: const Text(_sourceUrl, style: TextStyle(fontSize: 12)),
            onTap: () => PageUtils.handleWebview(_sourceUrl),
          ),
        ],
      ),
    );
  }
}
