import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/models/common/download/download_accel_mode.dart';
import 'package:PiliPlus/models_new/download/bili_download_entry_info.dart';
import 'package:PiliPlus/services/download/range_downloader.dart';
import 'package:PiliPlus/services/download/range_speed_probe.dart';
import 'package:PiliPlus/utils/extension/file_ext.dart';
import 'package:PiliPlus/utils/extension/string_ext.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;

class DownloadManager {
  final String url;

  /// 备用地址（可跨 CDN 节点）。并行模式与故障转移都会用到。
  final List<String> backupUrls;

  /// 加速模式。默认关闭：由调用方按用户设置传入。
  final DownloadAccelMode accelMode;

  /// 可注入的 Dio（测试用）；默认走应用全局的 HTTP/1.1 客户端。
  final Dio? _injectedDio;

  Dio get _dio => _injectedDio ?? Request.http11Dio;

  final String path;
  final void Function(int, int)? onReceiveProgress;
  final void Function([Object? error]) onDone;

  DownloadStatus _status = DownloadStatus.downloading;

  DownloadStatus get status => _status;
  final _cancelToken = CancelToken();
  late Future<void> task;

  DownloadManager({
    required this.url,
    this.backupUrls = const [],
    this.accelMode = DownloadAccelMode.off,
    Dio? dio,
    required this.path,
    required this.onReceiveProgress,
    required this.onDone,
  }) : _injectedDio = dio {
    task = _start();
  }

  /// 去重后的绝对地址列表（首选在前）。
  List<String> get _urls {
    final seen = <String>{};
    final result = <String>[];
    for (final raw in [url, ...backupUrls]) {
      final normalized = raw.http2https;
      if (normalized.isEmpty) continue;
      final uri = Uri.tryParse(normalized);
      if (uri == null || !(uri.scheme == 'https' || uri.scheme == 'http')) {
        continue;
      }
      if (seen.add(normalized)) result.add(normalized);
    }
    return result;
  }

  Future<void> _start() async {
    final file = File(path);
    var received = file.existsSync() ? await file.length() : 0;
    if (!file.existsSync()) file.createSync(recursive: true);

    // 断点续传的旧半成品由单流逻辑负责追加，此时不再走并行（避免两套续传冲突）。
    if (accelMode.enabled && received == 0) {
      final parallel = await _tryParallel();
      if (parallel) return;
      // 并行失败：清理残留（含续传状态）后回退单流，保证下载不中断。
      if (kDebugMode) debugPrint('[DownloadManager] fallback to single stream');
      try {
        if (file.existsSync()) file.deleteSync();
        final stateFile = File('$path.ranges.json');
        if (stateFile.existsSync()) stateFile.deleteSync();
      } catch (_) {}
      received = 0;
    }

    await _startSingle(received);
  }

  /// 尝试并行下载。返回 true 表示已结束（成功或用户取消），false 表示应回退单流。
  Future<bool> _tryParallel() async {
    final urls = _urls;
    if (urls.isEmpty) return false;

    final fixedThreads = accelMode.threads;
    final shouldRun = fixedThreads != null ||
        await RangeSpeedProbe.shouldUseParallel(urls, dio: _dio);
    if (!shouldRun) return false;

    final downloader = RangeDownloader(
      dio: _dio,
      concurrency: fixedThreads ?? accelMode.autoThreads,
    );

    try {
      final result = await downloader.download(
        urls,
        targetPath: path,
        onProgress: (received, total) => onReceiveProgress?.call(received, total),
        cancelToken: _cancelToken,
      );
      if (kDebugMode) debugPrint('[DownloadManager] $result');
      _status = DownloadStatus.completed;
      onDone();
      return true;
    } on RangeDownloadCancelled {
      if (_status == DownloadStatus.downloading) {
        _status = DownloadStatus.pause;
      }
      onDone();
      return true;
    } catch (error) {
      // 域名白名单、服务端不支持 Range、探测/分片失败等一律回退单流。
      if (kDebugMode) debugPrint('[DownloadManager] parallel failed: $error');
      if (error is DioException && CancelToken.isCancel(error)) {
        if (_status == DownloadStatus.downloading) {
          _status = DownloadStatus.pause;
        }
        onDone();
        return true;
      }
      return false;
    }
  }

  Future<void> _startSingle(int received) async {
    final file = File(path);
    if (!file.existsSync()) {
      file.createSync(recursive: true);
      received = 0;
    }

    final sink = file.openWrite(
      mode: received == 0 ? FileMode.writeOnly : FileMode.writeOnlyAppend,
    );

    Future<void> onError(Object e, {bool delete = false}) async {
      try {
        await sink.close();
      } catch (_) {}
      if (_status == DownloadStatus.downloading) {
        _status = DownloadStatus.failDownload;
        if (delete && file.existsSync()) {
          await file.tryDel();
        }
      }
      onDone(e);
    }

    Response<ResponseBody> response;
    try {
      response = await _dio.get<ResponseBody>(
        url.http2https,
        options: Options(
          headers: {'range': 'bytes=$received-'},
          responseType: ResponseType.stream,
          validateStatus: (status) =>
              status != null &&
              (status == 416 || (status >= 200 && status < 300)),
        ),
        cancelToken: _cancelToken,
      );
    } on DioException catch (e) {
      await onError(e, delete: true);
      return;
    }
    final data = response.data!;
    final contentLength = data.contentLength + received;

    if (received == 0) {
      onReceiveProgress?.call(0, contentLength);
    }

    int? last;
    try {
      await for (final chunk in data.stream) {
        sink.add(chunk);
        received += chunk.length;
        final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        if (last != now) {
          last = now;
          onReceiveProgress?.call(received, contentLength);
        }
      }
      await sink.close();
      _status = DownloadStatus.completed;
      onDone();
    } catch (e) {
      await onError(e);
      return;
    }
  }

  Future<void> cancel({required bool isDelete}) {
    if (!isDelete && _status == DownloadStatus.downloading) {
      _status = DownloadStatus.pause;
    }
    if (!_cancelToken.isCancelled) {
      _cancelToken.cancel();
    }
    return task;
  }
}
