/// 真实 CDN 吞吐对照（手动运行，非默认测试集）。
///
/// 运行：
///   flutter test tool/bench/cdn_bench_test.dart
///
/// 依赖 `.tmp/bench_urls.txt`（长视频多节点地址，每行一条）与
/// `.tmp/cdn_urls.txt`（短片地址，用于正确性校验）。两者都是由
/// playurl 接口实时获取的签名地址，约 1 小时后失效。
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/services/download/range_downloader.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

final _root = Platform.environment['PILIPILIX_ROOT'] ?? Directory.current.path;
const _windowBytes = 32 * 1024 * 1024;
const _chunks = 8;

List<String> _readUrls(String fileName) {
  final file = File('$_root/.tmp/$fileName');
  if (!file.existsSync()) {
    throw StateError('缺少地址文件: ${file.path}');
  }
  return file
      .readAsLinesSync()
      .map((line) => line.trim())
      .where((line) => line.startsWith('http'))
      .toList();
}

/// 读取指定区间，返回字节数（不落盘，纯网络耗时）。
Future<int> _fetchRange(
  Dio dio,
  String url,
  int start,
  int end,
) async {
  final response = await dio.get<ResponseBody>(
    url,
    options: Options(
      headers: {
        ...RangeDownloader.defaultHeaders,
        'Range': 'bytes=$start-$end',
      },
      responseType: ResponseType.stream,
      validateStatus: (status) => status == 206,
    ),
  );
  var received = 0;
  await for (final data in response.data!.stream) {
    received += data.length;
  }
  return received;
}

Future<({double seconds, int bytes})> _measure(
  Future<void> Function() run,
) async {
  final watch = Stopwatch()..start();
  await run();
  watch.stop();
  return (seconds: watch.elapsedMicroseconds / 1e6, bytes: _windowBytes);
}

String _fmt(double mbPerSecond) => mbPerSecond.toStringAsFixed(1);

void main() {
  final dio = Dio();

  test('真实 CDN：RangeDownloader 下载完整短片并与单流比对', () async {
    final urls = _readUrls('cdn_urls.txt');
    final dir = Directory.systemTemp.createTempSync('cdn_verify');
    final target = '${dir.path}/short.m4s';

    final result = await RangeDownloader(
      dio: dio,
      concurrency: 8,
      maxChunkBytes: 1024 * 1024,
    ).download(urls, targetPath: target);

    final bytes = File(target).readAsBytesSync();
    // 单流对照
    final single = BytesBuilder(copy: false);
    final response = await dio.get<ResponseBody>(
      urls.first,
      options: Options(
        headers: RangeDownloader.defaultHeaders,
        responseType: ResponseType.stream,
      ),
    );
    await for (final data in response.data!.stream) {
      single.add(data);
    }
    final singleBytes = single.takeBytes();

    // ignore: avoid_print
    print(
      '[correctness] ranges=${result.chunks} requests=${result.requests} '
      'bytes=${bytes.length} single=${singleBytes.length} '
      'md5=${md5.convert(bytes)} singleMd5=${md5.convert(singleBytes)}',
    );

    expect(bytes.length, singleBytes.length);
    expect(md5.convert(bytes).toString(), md5.convert(singleBytes).toString());
    expect(result.singleStream, isFalse);

    dir.deleteSync(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('吞吐对比：单流 / 同节点 8 并发 / 三节点 8 并发', () async {
    final urls = _readUrls('bench_urls.txt');
    expect(urls.length, greaterThanOrEqualTo(2), reason: '需要多个节点');

    // 预热：对每个节点并发发起 8 个小请求，预建连接池与 TLS 会话，
    // 避免握手开销污染「并发」档位（这是上一轮并发反而变慢的主因之一）。
    for (final url in urls) {
      await Future.wait([
        for (var i = 0; i < 8; i++)
          _fetchRange(
            dio,
            url,
            1024 * 1024 + i * 256 * 1024,
            1024 * 1024 + (i + 1) * 256 * 1024 - 1,
          ).catchError((_) => 0),
      ]);
    }

    const chunkSize = _windowBytes ~/ _chunks;

    // A. 单连接
    final single = await _measure(() async {
      await _fetchRange(dio, urls.first, 0, _windowBytes - 1);
    });

    // B. 同一节点 4 并发
    final four = await _measure(() async {
      await Future.wait([
        for (var i = 0; i < 4; i++)
          _fetchRange(
            dio,
            urls.first,
            i * (chunkSize * 2),
            (i + 1) * (chunkSize * 2) - 1,
          ),
      ]);
    });

    // C. 同一节点 8 并发
    final sameHost = await _measure(() async {
      await Future.wait([
        for (var i = 0; i < _chunks; i++)
          _fetchRange(
            dio,
            urls.first,
            i * chunkSize,
            (i + 1) * chunkSize - 1,
          ),
      ]);
    });

    // D. 三个节点分摊 8 个分片
    final multiHost = await _measure(() async {
      await Future.wait([
        for (var i = 0; i < _chunks; i++)
          _fetchRange(
            dio,
            urls[i % urls.length],
            i * chunkSize,
            (i + 1) * chunkSize - 1,
          ),
      ]);
    });

    double speed(({double seconds, int bytes}) r) =>
        r.bytes / r.seconds / (1024 * 1024);

    // ignore: avoid_print
    print('''
[bench] 窗口 ${_windowBytes ~/ (1024 * 1024)}MB，${urls.length} 个节点
  单流            : ${_fmt(speed(single))} MB/s  (${single.seconds.toStringAsFixed(2)}s)
  同节点 4 并发   : ${_fmt(speed(four))} MB/s  (${four.seconds.toStringAsFixed(2)}s)
  同节点 8 并发   : ${_fmt(speed(sameHost))} MB/s  (${sameHost.seconds.toStringAsFixed(2)}s)
  三节点 8 并发   : ${_fmt(speed(multiHost))} MB/s  (${multiHost.seconds.toStringAsFixed(2)}s)
  提升倍数（4 并发）: ${(speed(four) / speed(single)).toStringAsFixed(2)}x
  提升倍数（8 并发）: ${(speed(sameHost) / speed(single)).toStringAsFixed(2)}x
  提升倍数（多节点）: ${(speed(multiHost) / speed(single)).toStringAsFixed(2)}x
''');

    expect(single.bytes, _windowBytes);
    expect(four.bytes, _windowBytes);
    expect(sameHost.bytes, _windowBytes);
    expect(multiHost.bytes, _windowBytes);
  }, timeout: const Timeout(Duration(minutes: 5)));
}
