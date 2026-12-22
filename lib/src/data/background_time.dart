import 'package:flutter/services.dart';

const _channel = MethodChannel('memory/background');

/// 앱을 나간 뒤에도 iPhone이 [work]를 끝낼 시간을 조금(약 30초) 준다.
/// 다 못 하면 다음에 앱을 켤 때 이어서 한다.
Future<void> finishInBackground(Future<void> Function() work) async {
  int? task;
  try {
    task = await _channel.invokeMethod<int>('begin');
  } on MissingPluginException {
    // Android는 따로 부탁하지 않아도 잠시 더 돈다.
  }
  try {
    await work();
  } finally {
    if (task != null) await _channel.invokeMethod<void>('end', task);
  }
}
