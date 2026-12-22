import 'package:flutter_test/flutter_test.dart';
import 'package:memory/src/config.dart';

void main() {
  test('출시용 앱은 https 서버만 쓴다', () {
    expect(Config.serverUri('https://a.example', true).host, 'a.example');
    for (final bad in ['http://a.example', 'https://', 'a.example', '']) {
      expect(() => Config.serverUri(bad, true), throwsStateError, reason: bad);
    }
    expect(Config.serverUri('http://localhost:8080', false).port, 8080);
  });
}
