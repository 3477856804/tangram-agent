import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/cloud_error.dart';

void main() {
  group('isRateLimitError', () {
    test('识别 HTTP 429', () {
      expect(isRateLimitError('HTTP 429：{"error":{"code":429}}'), isTrue);
    });
    test('识别网关 temporarily 文案', () {
      expect(
        isRateLimitError(
          'HTTP 429：{"error":{"message":"baidu/ernie-5.5-flash-preview:free '
          'is temporarily unavailable"}}',
        ),
        isTrue,
      );
    });
    test('识别 rate limit / too many requests', () {
      expect(isRateLimitError('Error: rate limit exceeded'), isTrue);
      expect(isRateLimitError('Too Many Requests'), isTrue);
      expect(isRateLimitError('quota exhausted'), isTrue);
    });
    test('非限流错误返回 false', () {
      expect(isRateLimitError('HTTP 401 Unauthorized'), isFalse);
      expect(isRateLimitError('SocketException: network unreachable'), isFalse);
      expect(isRateLimitError('模型推理成功'), isFalse);
    });
  });

  group('friendlyCloudError', () {
    test('429 裸 JSON 转成人话，去掉模型名与裸 JSON', () {
      const raw =
          'HTTP 429：{"error":{"message":"baidu/ernie-5.5-flash-preview:free '
          'is tempor","code":429,"metadata":{}}}';
      final String out = friendlyCloudError(raw);
      expect(out, contains('429'));
      expect(out, contains('重新生成'));
      expect(out, isNot(contains('{')));
      expect(out, isNot(contains('ernie-5.5')));
    });
    test('401 转 API Key 提示', () {
      expect(
        friendlyCloudError('HTTP 401: invalid api key'),
        contains('API Key'),
      );
    });
    test('404 转模型不存在提示', () {
      expect(
        friendlyCloudError('HTTP 404: model does not exist'),
        contains('不存在'),
      );
    });
    test('网络错误转连接提示', () {
      expect(
        friendlyCloudError('SocketException: connection timed out'),
        contains('无法连接'),
      );
    });
    test('兜底去除裸 JSON 噪声', () {
      final String out = friendlyCloudError(
        'HTTP 500：{"error":{"message":"internal server error","code":500}}',
      );
      expect(out, contains('internal server error'));
      expect(out, isNot(contains('{"error"')));
      expect(out, isNot(contains('"code"')));
    });
  });

  group('provider JSON extraction', () {
    test('解包 error.message envelope', () {
      expect(
        extractCloudProviderMessage(
          'HTTP 429: {"error":{"message":"rate limit reached","code":429}}',
        ),
        'rate limit reached',
      );
    });

    test('递归解包转义的双层 JSON message', () {
      const raw = r'HTTP 429: {"error":{"message":"{\"error\":{\"message\":\"inner quota\"}}"}}';
      expect(extractCloudProviderMessage(raw), 'inner quota');
      expect(friendlyCloudError(raw), isNot(contains('inner quota')));
      expect(friendlyCloudError(raw), contains('额度'));
    });

    test('提取包装文本中的 HTTP 状态码', () {
      expect(extractCloudHttpStatus('HTTP 429 Too Many Requests'), 429);
      expect(extractCloudHttpStatus('provider failed (503)'), 503);
      expect(extractCloudHttpStatus('SocketException'), isNull);
    });
  });

  group('Retry-After and backoff', () {
    test('解析 delta-seconds 并钳顶到 5 分钟', () {
      expect(parseCloudRetryAfterMs('120'), 120000);
      expect(parseCloudRetryAfterMs('0'), 0);
      expect(parseCloudRetryAfterMs('999999'), kCloudMaxRetryAfterMs);
      expect(parseCloudRetryAfterMs('not-a-date'), isNull);
      expect(parseCloudRetryAfterMs(null), isNull);
    });

    test('解析 HTTP-date 差值', () {
      final now = DateTime.utc(2015, 10, 21, 7, 27, 50);
      expect(
        parseCloudRetryAfterMs('Wed, 21 Oct 2015 07:28:00 GMT', now: now),
        10000,
      );
    });

    test('指数退避有上限且负数 attempt 安全', () {
      expect(cloudRateLimitBackoff(0).inMilliseconds, 900);
      expect(cloudRateLimitBackoff(1).inMilliseconds, 1800);
      expect(cloudRateLimitBackoff(10).inMilliseconds, 4000);
      expect(cloudRateLimitBackoff(-3).inMilliseconds, 900);
    });

    test('自动重试等待优先使用短 Retry-After，长等待钳到前台上限', () {
      expect(
        cloudRateLimitAutoRetryDelay(retryAfterHeader: '1', attempt: 0)
            .inMilliseconds,
        1000,
      );
      expect(
        cloudRateLimitAutoRetryDelay(retryAfterHeader: '999', attempt: 0)
            .inMilliseconds,
        2500,
      );
      expect(
        cloudRateLimitAutoRetryDelay(attempt: 1).inMilliseconds,
        1800,
      );
    });
  });
}
