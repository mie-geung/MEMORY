import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../net/post_office.dart';
import 'friends.dart';

/// 새 우편이 왔다는 알림. 권한을 묻고 이 휴대폰의 알림 주소를 서버에 적는다.
/// iPhone에만 있고, 다른 휴대폰에서는 아무것도 하지 않는다.
class Push extends ChangeNotifier {
  Push(this._friends);

  static const _channel = MethodChannel('memory/push');

  final Friends _friends;
  bool _disposed = false;

  /// 알림을 받을지 아직 물어보지 않았다.
  bool get canAsk => _canAsk;
  bool _canAsk = false;

  Map<Object?, Object?>? _address;
  String? _sent;

  /// 앱을 쓰는 중에 새 우편이 오면 [onArrived], 알림을 누르면 [onOpened]를 부른다.
  void listen({
    required VoidCallback onArrived,
    required VoidCallback onOpened,
  }) => _channel.setMethodCallHandler((call) async {
    switch (call.method) {
      case 'token':
        _address = call.arguments as Map<Object?, Object?>;
        await _register();
      case 'arrived':
        onArrived();
      case 'opened':
        onOpened();
        return true;
    }
    return null;
  });

  /// 앱을 켜거나 돌아올 때. 알림을 눌러 켠 것이면 true.
  Future<bool> start() async {
    final Map<String, bool>? answer;
    try {
      answer = await _channel.invokeMapMethod<String, bool>('start');
    } on MissingPluginException {
      return false;
    }
    _setCanAsk(answer?['canAsk'] ?? false);
    await _register();
    return answer?['opened'] ?? false;
  }

  /// 휴대폰이 권한을 묻는 창을 띄운다.
  Future<void> ask() async {
    await _channel.invokeMethod<bool>('ask');
    _setCanAsk(false);
  }

  /// 다시 묻지 않는다. 나중에 휴대폰 설정에서 켤 수 있다.
  Future<void> later() async {
    await _channel.invokeMethod<void>('later');
    _setCanAsk(false);
  }

  void _setCanAsk(bool value) {
    if (_canAsk == value || _disposed) return;
    _canAsk = value;
    notifyListeners();
  }

  /// 알림 주소를 서버에 적는다. 안 되면 다음에 돌아올 때 다시 한다.
  Future<void> _register() async {
    final address = _address;
    if (address == null || !_friends.ready) return;
    // 다른 이름표로 다시 시작했으면 새로 적는다.
    final now = '${_friends.office.me.uid} ${address['token']}';
    if (_sent == now) return;
    // iPhone은 같은 주소를 잇달아 여러 번 알려 주기도 한다.
    _sent = now;
    try {
      await _friends.office.send('PUT', '/v1/push-token', {
        'platform': address['platform'],
        'token': address['token'],
      });
    } on PostError catch (e) {
      _sent = null;
      debugPrint('push address failed: ${e.code}');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _channel.setMethodCallHandler(null);
    super.dispose();
  }
}

class PushScope extends InheritedNotifier<Push> {
  const PushScope({super.key, required Push push, required super.child})
    : super(notifier: push);

  static Push of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PushScope>()!.notifier!;
}
