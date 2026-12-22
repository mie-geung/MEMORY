import 'package:flutter/foundation.dart';

/// 빌드할 때 정하는 값. 출시용은 `--dart-define-from-file=release.json`으로 넣는다.
/// 순서는 docs/RELEASE.md에 있다.
abstract final class Config {
  /// 우체국 서버. 정하지 않으면 맥에서 켠 서버를 쓴다.
  static const server = String.fromEnvironment(
    'MEMORY_SERVER',
    defaultValue: _mac,
  );

  /// 신고를 여는 운영자의 공개 열쇠. 없으면 신고를 보낼 수 없다.
  static const reportKey = String.fromEnvironment('MEMORY_REPORT_KEY');

  /// 문의 이메일, 처리방침, 이용 약관. 없으면 설정에 그 줄이 나오지 않는다.
  static const contact = String.fromEnvironment('MEMORY_CONTACT');
  static const privacy = String.fromEnvironment('MEMORY_PRIVACY_URL');
  static const terms = String.fromEnvironment('MEMORY_TERMS_URL');

  static const _mac = 'http://localhost:8080';

  static const _complete =
      server != _mac &&
      server != '' &&
      reportKey != '' &&
      contact != '' &&
      privacy != '' &&
      terms != '';

  /// 출시용 빌드에서 위의 값이 하나라도 빠지면 여기서 빌드가 멈춘다.
  static const releaseValuesAreMissing = !kReleaseMode || _complete
      ? 0
      : 1 ~/ 0;

  /// 출시용 앱은 잠긴 연결(https)만 쓴다.
  static Uri serverUri([String address = server, bool release = kReleaseMode]) {
    final uri = Uri.parse(address);
    if (release && !(uri.isScheme('https') && uri.host.isNotEmpty)) {
      throw StateError('The release server must use https');
    }
    return uri;
  }
}
