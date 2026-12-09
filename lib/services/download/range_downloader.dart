/// 多线程 Range 下载器（独立组件，不依赖应用的下载链路）。
///
/// 设计参考 Bilibili-thread-ripper（MIT）的分片与调度策略，用 Dart 重写：
/// 分片下载、并发上限、多 host 轮换、指数退避、断点续传、进度回调、限速。
///
/// **使用边界（重要）**：本组件只应服务于「当前登录用户本人在应用内正常下载」的场景。
/// 不提供批量抓取、不绕过任何权限校验；并内置域名白名单与令牌桶限速，
/// 避免对 B 站 CDN 造成异常压力。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;

/// 进度回调：已写入字节数与总字节数。
typedef RangeProgress = void Function(int received, int total);

/// 下载失败（重试耗尽或配置非法）。
class RangeDownloadException implements Exception {
  RangeDownloadException(this.message, [this.cause]);

  final String message;
  final Object? cause;

  @override
  String toString() =>
      'RangeDownloadException: $message${cause == null ? '' : ' ($cause)'}';
}

/// 用户取消。
class RangeDownloadCancelled implements Exception {
  const RangeDownloadCancelled();

  @override
  String toString() => 'RangeDownloadCancelled';
}

/// 下载结果。
class RangeDownloadResult {
  const RangeDownloadResult({
    required this.totalBytes,
    required this.writtenBytes,
    required this.chunks,
    required this.requests,
    required this.retries,
    required this.failovers,
    required this.resumed,
    required this.singleStream,
  });

  final int totalBytes;
  final int writtenBytes;
  final int chunks;
  final int requests;
  final int retries;
  final int failovers;
  final bool resumed;

  /// 服务端不支持 Range 时退回单流下载。
  final bool singleStream;

  @override
  String toString() =>
      'RangeDownloadResult($writtenBytes/$totalBytes, chunks=$chunks, '
      'requests=$requests, retries=$retries, failovers=$failovers, '
      'resumed=$resumed, singleStream=$singleStream)';
}

/// 单块计划。
class _Chunk {
  const _Chunk(this.index, this.start, this.end);

  final int index;
  final int start;
  final int end;

  int get length => end - start + 1;

  String get header => 'bytes=$start-$end';
}

/// 探测结果。
class _Probe {
  const _Probe({
    required this.url,
    required this.total,
    required this.ranges,
    this.etag,
  });

  final String url;
  final int total;
  final bool ranges;
  final String? etag;
}

/// 简易令牌桶：保证单位时间内的请求数不超过上限。
class _RateLimiter {
  _RateLimiter(int perSecond)
    : _interval = Duration(
        microseconds: perSecond <= 0 ? 0 : 1000000 ~/ perSecond,
      );

  final Duration _interval;
  DateTime _next = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> acquire() async {
    if (_interval == Duration.zero) return;
    final now = DateTime.now();
    if (_next.isAfter(now)) {
      await Future<void>.delayed(_next.difference(now));
    }
    _next = DateTime.now().add(_interval);
  }
}

/// 多线程 Range 下载器。
class RangeDownloader {
  RangeDownloader({
    Dio? dio,
    this.concurrency = 8,
    this.maxConcurrency = 16,
    this.minChunkBytes = 64 * 1024,
    this.maxChunkBytes = 8 * 1024 * 1024,
    this.maxChunks = 2048,
    this.maxAttemptsPerChunk = 5,
    this.requestsPerSecond = 32,
    this.receiveTimeout = const Duration(seconds: 30),
    this.allowedHostSuffixes = defaultAllowedHostSuffixes,
    this.headers = defaultHeaders,
  }) : _dio = dio ?? Dio(),
       assert(concurrency >= 1),
       assert(maxConcurrency >= 1);

  /// 允许访问的 CDN 域名后缀。默认仅 B 站自有点播域名。
  static const List<String> defaultAllowedHostSuffixes = [
    'bilivideo.com',
    'bilivideo.cn',
    'hdslb.com',
    'bilivideo.net',
    'akamaized.net',
    'bilibili.com',
  ];

  /// 并发硬上限：即便调用方传入更大值也不会突破。
  static const int hardConcurrencyCap = 16;

  /// 默认请求头：B 站 CDN 强制校验 Referer，缺失会直接 403（实测）。
  static const Map<String, String> defaultHeaders = {
    'Referer': 'https://www.bilibili.com',
  };

  final Dio _dio;

  /// 期望并发数（会被 [maxConcurrency] 与 [hardConcurrencyCap] 收敛）。
  final int concurrency;
  final int maxConcurrency;
  final int minChunkBytes;
  final int maxChunkBytes;
  final int maxChunks;
  final int maxAttemptsPerChunk;
  final int requestsPerSecond;
  final Duration receiveTimeout;
  final List<String> allowedHostSuffixes;

  /// 附加到每个请求的头部（Range 会在内部覆盖）。
  final Map<String, String> headers;

  final Map<String, DateTime> _bannedUntil = {};
  final Map<String, int> _hostFailures = {};

  int get effectiveConcurrency =>
      math.min(math.min(concurrency, maxConcurrency), hardConcurrencyCap);

  /// 下载到 [targetPath]。已存在同名 `.ranges.json` 时自动续传。
  ///
  /// [urls] 为主地址 + 备用地址（可跨 CDN 节点）；[expectedTotal] 已知文件大小时可传，
  /// 用于跳过探测。
  Future<RangeDownloadResult> download(
    List<String> urls, {
    required String targetPath,
    int? expectedTotal,
    RangeProgress? onProgress,
    CancelToken? cancelToken,
  }) async {
    if (urls.isEmpty) {
      throw RangeDownloadException('未提供下载地址');
    }
    final candidates = _sanitize(urls);
    if (candidates.isEmpty) {
      throw RangeDownloadException('地址不在允许的域名白名单内');
    }

    final limiter = _RateLimiter(requestsPerSecond);
    final stat = _Stats();

    final probe = await _resolveProbe(
      candidates,
      limiter: limiter,
      stat: stat,
      cancelToken: cancelToken,
      expectedTotal: expectedTotal,
    );

    if (probe == null || probe.total <= 0) {
      // 完全探测不到大小：退回单流，至少保证功能可用。
      return _downloadSingle(
        candidates,
        targetPath: targetPath,
        onProgress: onProgress,
        cancelToken: cancelToken,
        limiter: limiter,
        stat: stat,
        reason: '探测失败',
      );
    }

    if (!probe.ranges) {
      return _downloadSingle(
        candidates,
        targetPath: targetPath,
        onProgress: onProgress,
        cancelToken: cancelToken,
        limiter: limiter,
        stat: stat,
        reason: '服务端不支持 Range',
      );
    }

    final target = File(targetPath);
    target.parent.createSync(recursive: true);

    final chunks = _planChunks(probe.total);
    final statePath = '$targetPath.ranges.json';
    final resumed = await _loadState(statePath, probe, chunks);

    // Dart 没有「不截断的随机写」模式：若要续传，先把旧文件改名备份，
    // 重建目标后把已完成分片逐块拷回，再并行下载缺口。
    final backupPath = '$targetPath.prev';
    final hasBackup = resumed.done.isNotEmpty && target.existsSync();
    if (hasBackup) {
      await _deleteQuietly(backupPath);
      await target.rename(backupPath);
    } else if (resumed.done.isNotEmpty) {
      resumed.done.clear();
    }

    final raf = await target.open(mode: FileMode.writeOnly);
    await raf.truncate(probe.total);

    if (hasBackup) {
      for (final index in resumed.done.toList()) {
        final chunk = chunks[index];
        try {
          await _copyRange(backupPath, raf, chunk.start, chunk.length);
        } catch (error) {
          if (kDebugMode) {
            debugPrint('[RangeDownloader] copy chunk ${chunk.index} failed: $error');
          }
          resumed.done.remove(index);
        }
      }
      await _deleteQuietly(backupPath);
    }

    // 已续传的块计入进度，避免进度从 0 重新跳。
    var written = resumed.done.fold<int>(
      0,
      (sum, index) => sum + chunks[index].length,
    );
    onProgress?.call(written, probe.total);

    final pending = <int>[
      for (final chunk in chunks)
        if (!resumed.done.contains(chunk.index)) chunk.index,
    ];

    final writeLock = _WriteLock();
    var cursor = 0;
    final urlsInUse = <String>[...candidates];
    var preferred = 0;
    var lastStateSave = 0;

    Future<void> worker() async {
      while (true) {
        _throwIfCancelled(cancelToken);
        final int index;
        if (cursor >= pending.length) return;
        index = pending[cursor++];
        final chunk = chunks[index];

        await _fetchChunk(
          chunk: chunk,
          urls: urlsInUse,
          preferred: () => preferred,
          onPreferred: (value) => preferred = value,
          limiter: limiter,
          stat: stat,
          cancelToken: cancelToken,
          write: (bytes, offset) async {
            await writeLock.run(() async {
              await raf.setPosition(chunk.start + offset);
              await raf.writeFrom(bytes);
            });
            written += bytes.length;
            onProgress?.call(written, probe.total);
          },
        );

        resumed.done.add(index);
        // 去抖：状态文件最多每 300ms 落盘一次，避免高频小写入。
        final now = DateTime.now().millisecondsSinceEpoch;
        if (now - lastStateSave >= 300) {
          lastStateSave = now;
          await _saveState(statePath, probe, resumed.done, chunks.length);
        }
      }
    }

    try {
      final workers = math.min(effectiveConcurrency, pending.length);
      await Future.wait(List.generate(workers, (_) => worker()));
      await _saveState(statePath, probe, resumed.done, chunks.length);
      await raf.flush();
      await raf.close();
      await _deleteQuietly(statePath);
    } catch (error) {
      await raf.flush();
      await raf.close();
      await _saveState(statePath, probe, resumed.done, chunks.length);
      rethrow;
    }

    return RangeDownloadResult(
      totalBytes: probe.total,
      writtenBytes: written,
      chunks: chunks.length,
      requests: stat.requests,
      retries: stat.retries,
      failovers: stat.failovers,
      resumed: resumed.done.isNotEmpty && pending.length < chunks.length,
      singleStream: false,
    );
  }

  // —— 内部实现 ——

  List<String> _sanitize(List<String> urls) {
    final seen = <String>{};
    final result = <String>[];
    for (final raw in urls) {
      final url = raw.trim();
      if (url.isEmpty) continue;
      final uri = Uri.tryParse(url);
      if (uri == null || !uri.hasScheme || uri.scheme != 'https' && uri.scheme != 'http') {
        continue;
      }
      if (!_isAllowed(uri.host)) continue;
      if (!seen.add(url)) continue;
      result.add(url);
    }
    return result;
  }

  bool _isAllowed(String host) {
    final lower = host.toLowerCase();
    for (final suffix in allowedHostSuffixes) {
      if (lower == suffix || lower.endsWith('.$suffix')) return true;
    }
    return false;
  }

  Future<_Probe?> _probe(
    String url,
    _RateLimiter limiter,
    _Stats stat,
    CancelToken? cancelToken,
  ) async {
    // 先用 Range 探测：能拿到 206 与 Content-Range 总长即确认支持分片。
    try {
      await limiter.acquire();
      stat.requests++;
      final response = await _dio.get<ResponseBody>(
        url,
        options: Options(
          headers: {...headers, 'Range': 'bytes=0-0'},
          responseType: ResponseType.stream,
          validateStatus: (status) => status == 206 || status == 200,
          receiveTimeout: receiveTimeout,
        ),
        cancelToken: cancelToken,
      );
      final status = response.statusCode;
      final body = response.data!;
      // 必须消费掉响应流，否则连接不释放。
      await body.stream.drain<void>();

      final contentRange = response.headers.value('content-range');
      final total = _parseContentRangeTotal(contentRange);
      if (status == 206 && total != null) {
        return _Probe(
          url: url,
          total: total,
          ranges: true,
          etag: response.headers.value('etag'),
        );
      }
      final length = int.tryParse(
        response.headers.value(Headers.contentLengthHeader) ?? '',
      );
      if (status == 200 && length != null) {
        return _Probe(
          url: url,
          total: length,
          ranges: false,
          etag: response.headers.value('etag'),
        );
      }
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) throw const RangeDownloadCancelled();
      if (kDebugMode) debugPrint('[RangeDownloader] probe failed: $url $error');
    }

    // 退一步用 HEAD 拿大小（部分 CDN 对 HEAD 更友好）。
    try {
      await limiter.acquire();
      stat.requests++;
      final response = await _dio.head<void>(
        url,
        options: Options(
          headers: headers,
          validateStatus: (status) => status != null && status < 400,
          receiveTimeout: receiveTimeout,
        ),
        cancelToken: cancelToken,
      );
      final length = int.tryParse(
        response.headers.value(Headers.contentLengthHeader) ?? '',
      );
      if (length != null && length > 0) {
        final ranges = (response.headers.value('accept-ranges') ?? '')
            .toLowerCase()
            .contains('bytes');
        return _Probe(
          url: url,
          total: length,
          ranges: ranges,
          etag: response.headers.value('etag'),
        );
      }
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) throw const RangeDownloadCancelled();
      if (kDebugMode) debugPrint('[RangeDownloader] head failed: $url $error');
    }
    return null;
  }

  Future<_Probe?> _resolveProbe(
    List<String> candidates, {
    required _RateLimiter limiter,
    required _Stats stat,
    required CancelToken? cancelToken,
    int? expectedTotal,
  }) async {
    if (expectedTotal != null && expectedTotal > 0) {
      return _Probe(url: candidates.first, total: expectedTotal, ranges: true);
    }
    for (final url in candidates) {
      for (var attempt = 1; attempt <= maxAttemptsPerChunk; attempt++) {
        _throwIfCancelled(cancelToken);
        final probe = await _probe(url, limiter, stat, cancelToken);
        if (probe != null && probe.total > 0) return probe;
        // 探测失败多为限流或瞬时故障，退避后重试同一地址。
        await _backoff(attempt, null);
      }
    }
    return null;
  }

  int? _parseContentRangeTotal(String? value) {
    if (value == null) return null;
    // 形如 `bytes 0-0/12345`
    final slash = value.lastIndexOf('/');
    if (slash < 0) return null;
    final tail = value.substring(slash + 1).trim();
    if (tail == '*') return null;
    return int.tryParse(tail);
  }

  List<_Chunk> _planChunks(int total) {
    var chunkSize = math.max(
      minChunkBytes,
      (total / (effectiveConcurrency * 4)).ceil(),
    );
    chunkSize = math.min(chunkSize, maxChunkBytes);

    var count = (total / chunkSize).ceil();
    if (count > maxChunks) {
      chunkSize = (total / maxChunks).ceil();
      count = (total / chunkSize).ceil();
    }

    final chunks = <_Chunk>[];
    var start = 0;
    var index = 0;
    while (start < total) {
      final end = math.min(start + chunkSize, total) - 1;
      chunks.add(_Chunk(index++, start, end));
      start = end + 1;
    }
    return chunks;
  }

  Future<void> _fetchChunk({
    required _Chunk chunk,
    required List<String> urls,
    required int Function() preferred,
    required void Function(int) onPreferred,
    required _RateLimiter limiter,
    required _Stats stat,
    required CancelToken? cancelToken,
    required Future<void> Function(Uint8List bytes, int offset) write,
  }) async {
    var attempt = 0;
    var offset = 0;
    while (attempt < maxAttemptsPerChunk) {
      _throwIfCancelled(cancelToken);
      final url = _pickUrl(urls, preferred());
      try {
        await limiter.acquire();
        stat.requests++;
        final response = await _dio.get<ResponseBody>(
          url,
          options: Options(
            headers: {...headers, 'Range': chunk.header},
            responseType: ResponseType.stream,
            validateStatus: (status) => status == 206,
            receiveTimeout: receiveTimeout,
          ),
          cancelToken: cancelToken,
        );
        final body = response.data!;
        final start = _parseContentRangeStart(
          response.headers.value('content-range'),
        );
        if (start != null && start != chunk.start + offset) {
          throw RangeDownloadException(
            '服务端返回的起点不符：${chunk.start + offset} vs $start',
          );
        }

        await for (final data in body.stream) {
          if (data.isEmpty) continue;
          if (offset + data.length > chunk.length) {
            throw RangeDownloadException('返回数据超出分片长度');
          }
          await write(data, offset);
          offset += data.length;
        }

        if (offset != chunk.length) {
          throw RangeDownloadException(
            '分片未收满：$offset/${chunk.length}',
          );
        }
        _onHostSuccess(url);
        return;
      } on DioException catch (error) {
        if (CancelToken.isCancel(error)) throw const RangeDownloadCancelled();
        attempt++;
        stat.retries++;
        _onHostFailure(url, error);
        await _backoff(attempt, error);
      } on RangeDownloadException catch (error) {
        attempt++;
        stat.retries++;
        _onHostFailure(url);
        if (kDebugMode) debugPrint('[RangeDownloader] $error');
        await _backoff(attempt, null);
      }
      // 换一个 host 继续
      _rotate(urls, preferred(), onPreferred, stat);
      offset = 0;
    }
    throw RangeDownloadException(
      '分片 ${chunk.index} 重试 $maxAttemptsPerChunk 次仍失败',
    );
  }

  int? _parseContentRangeStart(String? value) {
    if (value == null) return null;
    final match = RegExp(r'bytes\s+(\d+)-').firstMatch(value);
    return match == null ? null : int.tryParse(match.group(1)!);
  }

  String _pickUrl(List<String> urls, int preferredIndex) {
    final now = DateTime.now();
    for (var i = 0; i < urls.length; i++) {
      final url = urls[(preferredIndex + i) % urls.length];
      final banned = _bannedUntil[url];
      if (banned != null && banned.isAfter(now)) continue;
      return url;
    }
    return urls[preferredIndex % urls.length];
  }

  void _rotate(
    List<String> urls,
    int current,
    void Function(int) onPreferred,
    _Stats stat,
  ) {
    if (urls.length <= 1) return;
    onPreferred((current + 1) % urls.length);
    stat.failovers++;
  }

  /// 记录一次主机失败：连续两次失败即短暂封禁，让并发 worker 迅速收敛到可用节点。
  void _onHostFailure(String url, [DioException? error]) {
    final status = error?.response?.statusCode;
    final hardFail = status == 403 || status == 404 || status == 429;
    final failures = (_hostFailures[url] ?? 0) + 1;
    _hostFailures[url] = failures;
    if (hardFail || failures >= 2) {
      _bannedUntil[url] = DateTime.now().add(const Duration(seconds: 30));
    }
  }

  void _onHostSuccess(String url) {
    _hostFailures.remove(url);
    _bannedUntil.remove(url);
  }

  Future<void> _backoff(int attempt, DioException? error) async {
    final retryAfter = error?.response?.headers.value('retry-after');
    final seconds = retryAfter == null ? null : int.tryParse(retryAfter.trim());
    final base = seconds != null
        ? Duration(seconds: math.min(seconds, 10))
        : Duration(milliseconds: math.min(5000, 200 * (1 << (attempt - 1))));
    final jitter = Duration(milliseconds: math.Random().nextInt(120));
    await Future<void>.delayed(base + jitter);
  }

  Future<RangeDownloadResult> _downloadSingle(
    List<String> urls, {
    required String targetPath,
    required RangeProgress? onProgress,
    required CancelToken? cancelToken,
    required _RateLimiter limiter,
    required _Stats stat,
    required String reason,
  }) async {
    if (kDebugMode) {
      debugPrint('[RangeDownloader] fallback to single stream: $reason');
    }
    final target = File(targetPath);
    target.parent.createSync(recursive: true);
    final raf = await target.open(mode: FileMode.write);
    var written = 0;
    try {
      for (final url in urls) {
        for (var attempt = 1; attempt <= maxAttemptsPerChunk; attempt++) {
        try {
          await limiter.acquire();
          stat.requests++;
          final response = await _dio.get<ResponseBody>(
            url,
            options: Options(
              headers: headers,
              responseType: ResponseType.stream,
              validateStatus: (status) => status == 200,
              receiveTimeout: receiveTimeout,
            ),
            cancelToken: cancelToken,
          );
          final total =
              int.tryParse(
                response.headers.value(Headers.contentLengthHeader) ?? '',
              ) ??
              0;
          await for (final data in response.data!.stream) {
            _throwIfCancelled(cancelToken);
            await raf.writeFrom(data);
            written += data.length;
            onProgress?.call(written, total);
          }
          await raf.flush();
          await raf.close();
          return RangeDownloadResult(
            totalBytes: total,
            writtenBytes: written,
            chunks: 1,
            requests: stat.requests,
            retries: stat.retries,
            failovers: stat.failovers,
            resumed: false,
            singleStream: true,
          );
        } on DioException catch (error) {
          if (CancelToken.isCancel(error)) throw const RangeDownloadCancelled();
          stat.retries++;
          await _backoff(attempt, error);
          written = 0;
          await raf.setPosition(0);
          if (attempt >= maxAttemptsPerChunk) rethrow;
        }
        }
      }
    } finally {
      try {
        await raf.close();
      } catch (_) {}
    }
    throw RangeDownloadException('单流下载失败：$reason');
  }

  // —— 断点续传状态 ——

  Future<_ResumeState> _loadState(
    String statePath,
    _Probe probe,
    List<_Chunk> chunks,
  ) async {
    final state = _ResumeState(done: <int>{});
    final file = File(statePath);
    if (!file.existsSync()) return state;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return state;
      final total = decoded['total'];
      final etag = decoded['etag'];
      if (total != probe.total) return state;
      if (etag != null && probe.etag != null && etag != probe.etag) return state;
      final done = decoded['done'];
      if (done is List) {
        for (final item in done) {
          if (item is int && item >= 0 && item < chunks.length) {
            state.done.add(item);
          }
        }
      }
    } catch (error) {
      if (kDebugMode) debugPrint('[RangeDownloader] state unreadable: $error');
    }
    return state;
  }

  Future<void> _saveState(
    String statePath,
    _Probe probe,
    Set<int> done,
    int chunkCount,
  ) async {
    try {
      final payload = jsonEncode({
        'total': probe.total,
        'etag': probe.etag,
        'chunks': chunkCount,
        'done': done.toList()..sort(),
      });
      await File(statePath).writeAsString(payload, flush: true);
    } catch (error) {
      if (kDebugMode) debugPrint('[RangeDownloader] state write failed: $error');
    }
  }

  /// 从 [sourcePath] 拷贝 [length] 字节到已打开的 [target] 的 [offset] 处。
  Future<void> _copyRange(
    String sourcePath,
    RandomAccessFile target,
    int offset,
    int length,
  ) async {
    final source = File(sourcePath).openRead(offset, offset + length);
    await target.setPosition(offset);
    await for (final data in source) {
      if (data.isEmpty) continue;
      await target.writeFrom(data);
    }
  }

  Future<void> _deleteQuietly(String path) async {
    try {
      final file = File(path);
      if (file.existsSync()) file.deleteSync();
    } catch (_) {}
  }

  void _throwIfCancelled(CancelToken? token) {
    if (token != null && token.isCancelled) {
      throw const RangeDownloadCancelled();
    }
  }
}

class _ResumeState {
  _ResumeState({required this.done});

  final Set<int> done;
}

class _Stats {
  int requests = 0;
  int retries = 0;
  int failovers = 0;
}

/// 串行化对同一文件句柄的写入（并发分片共用 `RandomAccessFile`）。
class _WriteLock {
  Future<void> _tail = Future<void>.value();

  Future<void> run(Future<void> Function() action) {
    final previous = _tail;
    final completer = Completer<void>();
    _tail = completer.future;
    return previous.then((_) => action()).whenComplete(completer.complete);
  }
}
