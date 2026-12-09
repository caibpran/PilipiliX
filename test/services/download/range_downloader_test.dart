/// RangeDownloader 行为测试。
///
/// 用本地 HttpServer 模拟 CDN：支持/不支持 Range、间歇 500、429 限流、
/// 并发计数，用于验证分片、并发上限、host 轮换、退避、续传、取消。
library;

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:PiliPlus/services/download/range_downloader.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _payload(int size) {
  final random = Random(42);
  return Uint8List.fromList(List.generate(size, (_) => random.nextInt(256)));
}

class _TestServer {
  _TestServer(this.payload);

  final Uint8List payload;
  HttpServer? _server;

  int requests = 0;
  int inFlight = 0;
  int maxInFlight = 0;
  int rangeRequests = 0;

  int failFirst = 0;
  int rateLimitFirst = 0;
  bool supportRange = true;
  Duration responseDelay = Duration.zero;

  String get url => 'http://127.0.0.1:${_server!.port}/file';

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen(_handle);
  }

  Future<void> stop() async {
    await _server?.close(force: true);
  }

  Future<void> _handle(HttpRequest request) async {
    requests++;
    inFlight++;
    maxInFlight = max(maxInFlight, inFlight);
    try {
      if (responseDelay > Duration.zero) {
        await Future<void>.delayed(responseDelay);
      }
      if (failFirst > 0) {
        failFirst--;
        request.response.statusCode = 500;
        await request.response.close();
        return;
      }
      final rangeHeader = request.headers.value('range');
      // 只对「分片请求」限流，避免探测请求把额度耗尽，导致用例测不到分片重试。
      if (rateLimitFirst > 0 &&
          rangeHeader != null &&
          rangeHeader != 'bytes=0-0') {
        rateLimitFirst--;
        request.response.statusCode = 429;
        request.response.headers.set('retry-after', '0');
        await request.response.close();
        return;
      }

      if (request.method == 'HEAD') {
        request.response.headers.contentLength = payload.length;
        request.response.headers.set(
          'accept-ranges',
          supportRange ? 'bytes' : 'none',
        );
        await request.response.close();
        return;
      }

      if (supportRange && rangeHeader != null) {
        rangeRequests++;
        final match = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(rangeHeader)!;
        final start = int.parse(match.group(1)!);
        final end = match.group(2)!.isEmpty
            ? payload.length - 1
            : int.parse(match.group(2)!);
        final slice = payload.sublist(start, min(end + 1, payload.length));
        request.response.statusCode = 206;
        request.response.headers.set(
          'content-range',
          'bytes $start-${start + slice.length - 1}/${payload.length}',
        );
        request.response.headers.set('accept-ranges', 'bytes');
        request.response.add(slice);
        await request.response.close();
        return;
      }

      request.response.headers.contentLength = payload.length;
      request.response.add(payload);
      await request.response.close();
    } finally {
      inFlight--;
    }
  }
}

RangeDownloader _downloader({
  int concurrency = 4,
  int maxConcurrency = 8,
  int maxAttemptsPerChunk = 4,
}) => RangeDownloader(
  dio: Dio(),
  concurrency: concurrency,
  maxConcurrency: maxConcurrency,
  minChunkBytes: 1024,
  maxChunkBytes: 4096,
  maxAttemptsPerChunk: maxAttemptsPerChunk,
  requestsPerSecond: 0, // 测试中关闭限速，避免拖慢用例
  allowedHostSuffixes: const ['127.0.0.1'],
);

void main() {
  late Directory tmp;
  late _TestServer server;
  final payload = _payload(64 * 1024);

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('range_dl_test');
    server = _TestServer(payload);
    await server.start();
  });

  tearDown(() async {
    await server.stop();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('分片下载内容正确，且并发不超过上限', () async {
    final target = '${tmp.path}/out.bin';
    final result = await _downloader(concurrency: 4).download(
      [server.url],
      targetPath: target,
    );

    expect(File(target).readAsBytesSync(), payload);
    expect(result.writtenBytes, payload.length);
    expect(result.singleStream, isFalse);
    expect(server.maxInFlight, lessThanOrEqualTo(4));
    expect(result.chunks, greaterThan(1));
  });

  test('首选 host 持续失败时自动切换到备用地址', () async {
    final deadServer = _TestServer(payload)..failFirst = 999;
    await deadServer.start();
    addTearDown(deadServer.stop);

    final target = '${tmp.path}/failover.bin';
    final result = await _downloader().download(
      [deadServer.url, server.url],
      targetPath: target,
    );

    expect(File(target).readAsBytesSync(), payload);
    expect(deadServer.requests, greaterThan(0));
    expect(result.failovers, greaterThan(0));
  });

  test('断点续传只补齐缺失分片', () async {
    final target = '${tmp.path}/resume.bin';
    const chunkSize = 4096;
    const doneChunks = 8;
    const doneBytes = doneChunks * chunkSize;

    // 预置已完成的半成品与状态文件（模拟上次中断）。
    final file = File(target)..writeAsBytesSync(payload.sublist(0, doneBytes));
    expect(file.lengthSync(), doneBytes);
    await File('$target.ranges.json').writeAsString(
      '{"total":${payload.length},"etag":null,'
      '"chunks":${(payload.length / chunkSize).ceil()},'
      '"done":[${List.generate(doneChunks, (i) => i).join(',')}]}',
    );

    final before = server.rangeRequests;
    final result = await _downloader().download([server.url], targetPath: target);

    expect(File(target).readAsBytesSync(), payload);
    expect(result.resumed, isTrue);
    // 只应请求剩余分片（外加 1 次探测请求）。
    expect(server.rangeRequests - before, lessThanOrEqualTo(9));
    expect(File('$target.ranges.json').existsSync(), isFalse);
  });

  test('服务端不支持 Range 时退回单流下载', () async {
    server.supportRange = false;
    final target = '${tmp.path}/single.bin';
    final result = await _downloader().download(
      [server.url],
      targetPath: target,
    );

    expect(File(target).readAsBytesSync(), payload);
    expect(result.singleStream, isTrue);
    expect(server.rangeRequests, 0);
  });

  test('429 限流后退避重试成功', () async {
    server.rateLimitFirst = 2;
    final target = '${tmp.path}/retry.bin';
    final result = await _downloader().download(
      [server.url],
      targetPath: target,
    );

    expect(File(target).readAsBytesSync(), payload);
    expect(result.retries, greaterThan(0));
  });

  test('取消后抛出取消异常并保留续传状态', () async {
    server.responseDelay = const Duration(milliseconds: 30);
    final target = '${tmp.path}/cancel.bin';
    final token = CancelToken();

    final future = _downloader(concurrency: 2).download(
      [server.url],
      targetPath: target,
      cancelToken: token,
    );

    await Future<void>.delayed(const Duration(milliseconds: 120));
    token.cancel();

    await expectLater(future, throwsA(isA<RangeDownloadCancelled>()));
    expect(File('$target.ranges.json').existsSync(), isTrue);
  });

  test('拒绝白名单外的域名', () async {
    final target = '${tmp.path}/blocked.bin';
    await expectLater(
      _downloader().download(
        ['https://evil.example.com/video.m4s'],
        targetPath: target,
      ),
      throwsA(isA<RangeDownloadException>()),
    );
  });

  test('进度单调递增且最终等于总长', () async {
    final target = '${tmp.path}/progress.bin';
    final seen = <int>[];
    final result = await _downloader().download(
      [server.url],
      targetPath: target,
      onProgress: (received, total) => seen.add(received),
    );

    expect(seen, isNotEmpty);
    for (var i = 1; i < seen.length; i++) {
      expect(seen[i], greaterThanOrEqualTo(seen[i - 1]));
    }
    expect(seen.last, payload.length);
    expect(result.totalBytes, payload.length);
  });

  test('并发请求上限被硬顶截断', () {
    final downloader = RangeDownloader(concurrency: 999, maxConcurrency: 999);
    expect(downloader.effectiveConcurrency, RangeDownloader.hardConcurrencyCap);
  });
}
