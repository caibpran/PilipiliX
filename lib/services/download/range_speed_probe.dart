/// 下载加速的自适应探测。
///
/// 背景：多线程下载只在「单连接受 BDP 限制」的链路上有收益。实测在本地代理
/// 聚合限速环境下，8 并发只有单流的 0.85x。因此自动模式必须先测后决：
/// 用 2 MB 样本比较 1 连接与 4 连接的吞吐，达到阈值才启用并行。
library;

import 'package:dio/dio.dart';

/// 探测结论的缓存（同一 host + 样本大小 10 分钟内复用，避免每次下载都测）。
class RangeSpeedProbe {
  RangeSpeedProbe._();

  static const int sampleBytes = 2 * 1024 * 1024;

  /// 并行吞吐需达到单流的该倍数才启用。
  static const double threshold = 1.2;

  /// 小于该体积的文件不值得探测（探测流量占比过高）。
  static const int minFileBytes = 8 * 1024 * 1024;

  static const Duration _ttl = Duration(minutes: 10);

  static final Map<String, bool> _cache = {};
  static final Map<String, DateTime> _cachedAt = {};

  /// 返回是否值得启用并行。任何异常一律返回 false（退回单流最稳）。
  static Future<bool> shouldUseParallel(
    List<String> urls, {
    Dio? dio,
    Map<String, String>? headers,
  }) async {
    if (urls.isEmpty) return false;
    final url = urls.first;
    final host = Uri.tryParse(url)?.host ?? '';
    final key = '$host#$sampleBytes';

    final cachedAt = _cachedAt[key];
    if (cachedAt != null && DateTime.now().difference(cachedAt) < _ttl) {
      return _cache[key] ?? false;
    }

    final client = dio ?? Dio();
    final headHeaders = {...?headers};

    try {
      // 体积过小则不测：探测本身要花约 4 MB 流量。
      final head = await client.head<void>(
        url,
        options: Options(
          headers: headHeaders,
          validateStatus: (status) => status != null && status < 400,
        ),
      );
      final total = int.tryParse(
        head.headers.value('content-length') ?? '',
      );
      if (total != null && total < minFileBytes) {
        _remember(key, false);
        return false;
      }
    } catch (_) {
      // HEAD 失败不阻断，继续按小样本测。
    }

    try {
      final single = await _timeFetch(client, url, 0, sampleBytes - 1, headHeaders);
      final chunk = sampleBytes ~/ 4;
      final parallel = await _timeFetchParallel(
        client,
        url,
        chunk,
        headHeaders,
      );
      if (single <= 0 || parallel <= 0) {
        _remember(key, false);
        return false;
      }
      // 吞吐比 = 单流耗时 / 并行耗时
      final ratio = single / parallel;
      final use = ratio >= threshold;
      _remember(key, use);
      return use;
    } catch (_) {
      _remember(key, false);
      return false;
    }
  }

  static void _remember(String key, bool value) {
    _cache[key] = value;
    _cachedAt[key] = DateTime.now();
  }

  /// 清空缓存（切换网络后可由调用方触发）。
  static void clearCache() {
    _cache.clear();
    _cachedAt.clear();
  }

  static Future<double> _timeFetch(
    Dio dio,
    String url,
    int start,
    int end,
    Map<String, String> headers,
  ) async {
    final watch = Stopwatch()..start();
    final response = await dio.get<ResponseBody>(
      url,
      options: Options(
        headers: {...headers, 'Range': 'bytes=$start-$end'},
        responseType: ResponseType.stream,
        validateStatus: (status) => status == 206,
      ),
    );
    var received = 0;
    await for (final data in response.data!.stream) {
      received += data.length;
    }
    watch.stop();
    if (received < (end - start + 1) * 0.9) {
      throw StateError('样本未收满：$received');
    }
    return watch.elapsedMicroseconds / 1e6;
  }

  static Future<double> _timeFetchParallel(
    Dio dio,
    String url,
    int chunk,
    Map<String, String> headers,
  ) async {
    final watch = Stopwatch()..start();
    await Future.wait([
      for (var i = 0; i < 4; i++)
        _timeFetch(dio, url, i * chunk, (i + 1) * chunk - 1, headers),
    ]);
    watch.stop();
    return watch.elapsedMicroseconds / 1e6;
  }
}
