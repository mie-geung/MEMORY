import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// 비밀 열쇠를 두는 곳. 읽지 못한 것(오류)과 없는 것(null)을 꼭 구별한다.
abstract interface class KeyStore {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> delete();
}

/// iPhone은 Keychain, Android는 Keystore로 잠근 파일.
/// 백업이나 다른 기기로 옮겨 가지 않고, 휴대폰을 켜고 한 번 잠금을 푼 뒤에 읽힌다.
class SecureKeyStore implements KeyStore {
  const SecureKeyStore([this._key = 'identity']);

  final String _key;
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
    // 읽기 오류가 났다고 열쇠를 지우지 않는다.
    aOptions: AndroidOptions(resetOnError: false),
  );

  @override
  Future<String?> read() => _storage.read(key: _key);

  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);

  @override
  Future<void> delete() => _storage.delete(key: _key);
}
