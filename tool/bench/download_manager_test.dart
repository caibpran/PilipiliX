/// DownloadManager 真实 CDN 端到端测试（手动运行）。
///
/// 运行：
///   flutter test tool/bench/download_manager_test.dart
///
/// 覆盖三条路径：
///   1. 关闭加速 → 单流；
///   2. 固定 4 线程 → 走 RangeDownloader 并行；
///   3. 自动探测 → 由探测器决定（本机代理环境下通常判定为不启用）。
///
/// 使用 `.tmp/cdn_urls.txt`（短片 3.2MB 的多节点地址），流量约 15MB。
library;

import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/models/common/download/download_accel_mode.dart';
import 'package:PiliPlus/models_new/download/bili_download_entry_info.dart'
    show DownloadStatus;
import 'package:PiliPlus/services/download/download_manager.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

final _root = Platform.environment['PILIPILIX_ROOT'] ?? Directory.current.path;

List<String> _urls() => File('$_root/.tmp/cdn_urls.txt')
    .readAsLinesSync()
    .map((line) => line.trim())
    .where((line) => line.startsWith('http'))
    .toList();

Future<({DownloadStatus status, String md5, int bytes, Object? error})> _run(
  DownloadAccelMode mode,
  String path,
) async {
  Object? error;
  final completer = Completer<void>();

  final manager = DownloadManager(
    url: _urls().first,
    backupUrls: _urls().skip(1).toList(),
    accelMode: mode,
    dio: Dio(
      BaseOptions(
        headers: const {
          'Referer': 'https://www.bilibili.com',
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
              'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36',
        },
      ),
    ),
    path: path,
    onReceiveProgress: null,
    onDone: ([e]) {
      error = e;
      if (!completer.isCompleted) completer.complete();
    },
  );

  await manager.task.timeout(const Duration(minutes: 2));
  await completer.future.timeout(const Duration(seconds: 5));

  final file = File(path);
  final bytes = file.existsSync() ? file.readAsBytesSync() : <int>[];
  return (
    status: manager.status,
    md5: md5.convert(bytes).toString(),
    bytes: bytes.length,
    error: error,
  );
}

void main() {
  test('DownloadManager：关闭加速 → 单流完成', () async {
    final dir = Directory.systemTemp.createTempSync('dl_single');
    final path = '${dir.path}/a.m4s';

    final result = await _run(DownloadAccelMode.off, path);
    // ignore: avoid_print
    print('[off ] ${result.status} ${result.bytes}B md5=${result.md5}');

    expect(result.status, DownloadStatus.completed);
    expect(result.bytes, greaterThan(0));
    dir.deleteSync(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 4)));

  test('DownloadManager：固定 4 线程 → 并行完成且内容一致', () async {
    final dir = Directory.systemTemp.createTempSync('dl_fixed');
    final single = await _run(DownloadAccelMode.off, '${dir.path}/single.m4s');
    final parallel = await _run(
      DownloadAccelMode.fixed4,
      '${dir.path}/parallel.m4s',
    );
    // ignore: avoid_print
    print(
      '[fixed4] ${parallel.status} ${parallel.bytes}B '
      'md5=${parallel.md5} singleMd5=${single.md5}',
    );

    expect(parallel.status, DownloadStatus.completed);
    expect(parallel.bytes, single.bytes);
    expect(parallel.md5, single.md5);
    dir.deleteSync(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 6)));

  test('DownloadManager：自动探测 → 有结论且完成', () async {
    final dir = Directory.systemTemp.createTempSync('dl_auto');
    final path = '${dir.path}/auto.m4s';

    final result = await _run(DownloadAccelMode.auto, path);
    // ignore: avoid_print
    print('[auto ] ${result.status} ${result.bytes}B md5=${result.md5}');

    expect(result.status, DownloadStatus.completed);
    expect(result.bytes, greaterThan(0));
    dir.deleteSync(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 4)));
}
