import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:bazi_app/services/ai_service.dart';

const _settings = AiSettings(
    provider: 'gemini', keys: {'gemini': 'k'}, models: {}, otherBaseUrl: '');

Future<String> _messageFor(Future<http.Response> Function() reply) async {
  try {
    await AiService(client: MockClient((_) => reply()))
        .complete('问', _settings);
  } on AiException catch (e) {
    return e.message;
  }
  fail('no error');
}

void main() {
  test('each failure says what to do, not what the server printed', () async {
    for (final (code, body, expected) in [
      (429, '{"error":"quota"}', '额度'),
      (400, '{"error":"API key not valid"}', 'API Key 无效'),
      (400, '{"error":"User location is not supported"}', '地区'),
      (404, '{}', '模型'),
      (503, '<html>overloaded</html>', '繁忙'),
    ]) {
      final m = await _messageFor(() async => http.Response(body, code));
      expect(m, contains(expected));
      expect(m, contains('($code)')); // the backtest retries on 429
      expect(m, isNot(contains('{')));
    }
  });

  test('a dropped connection is an AiException too', () async {
    expect(
        await _messageFor(
            () async => throw http.ClientException('Failed to fetch')),
        contains('检查网络'));
  });

  test('an unreadable reply is an AiException too', () async {
    expect(await _messageFor(() async => http.Response('<html>', 200)),
        contains('无法识别'));
  });
}
