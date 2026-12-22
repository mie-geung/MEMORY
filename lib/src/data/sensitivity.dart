import 'package:flutter/services.dart';

const _channel = MethodChannel('memory/sensitivity');

/// 휴대폰이 보기에 민감할 수 있는 그림이 있는지. iPhone 설정에서 '민감한 콘텐츠 경고'를
/// 켠 사람에게만 작동한다. 휴대폰 안에서만 보고 결과를 어디에도 보내지 않는다.
Future<bool> isSensitive(List<String> paths) async {
  try {
    return await _channel.invokeMethod<bool>('check', paths) ?? false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    // 살펴보지 못했다고 사진을 받지 않을 수는 없다.
    return false;
  }
}
