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

  /// 이 휴대폰에 알림이 있는지.
  bool get supported => _supported;
  bool _supported = false;

  /// 지금 알림을 받는지.
  bool get on => _on;
  bool _on = false;

  /// 휴대폰이 권한을 이미 물어봤다. 바꾸려면 휴대폰 설정으로 가야 한다.
  bool get asked => _asked;
  bool _asked = false;

  Map<Object?, Object?>? _address;
  String? _sent;
  bool _sending = false;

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
    _set(
      supported: true,
      canAsk: answer?['canAsk'] ?? false,
      on: answer?['on'] ?? false,
      asked: answer?['asked'] ?? false,
    );
    await _register();
    return answer?['opened'] ?? false;
  }

  /// 휴대폰이 권한을 묻는 창을 띄운다.
  Future<void> ask() async {
    final on = await _channel.invokeMethod<bool>('ask') ?? false;
    _set(canAsk: false, on: on, asked: true);
  }

  /// 먼저 묻지 않는다. 앱의 설정에서 켤 수 있다. 휴대폰이 아직 묻지 않아서
  /// 휴대폰 설정에는 켜는 곳이 없다.
  Future<void> later() async {
    await _channel.invokeMethod<void>('later');
    _set(canAsk: false);
  }

  void _set({bool? supported, bool? canAsk, bool? on, bool? asked}) {
    if (_disposed) return;
    final before = (_supported, _canAsk, _on, _asked);
    _supported = supported ?? _supported;
    _canAsk = canAsk ?? _canAsk;
    _on = on ?? _on;
    _asked = asked ?? _asked;
    if (before != (_supported, _canAsk, _on, _asked)) notifyListeners();
  }

  /// 알림 주소를 서버에 적고, 알림을 껐으면 지운다. 안 되면 다음에 돌아올 때 다시 한다.
  /// 적는 것과 지우는 것이 엇갈리지 않게 한 번에 하나씩 보낸다.
  Future<void> _register() async {
    if (_sending) return;
    _sending = true;
    try {
      while (_friends.ready) {
        final off = _asked && !_on;
        final address = _address;
        if (address == null && !off) return;
        // 다른 이름표로 다시 시작했으면 새로 적는다.
        final uid = _friends.office.me.uid;
        final now = off ? '$uid off' : '$uid ${address!['token']}';
        // iPhone은 같은 주소를 잇달아 여러 번 알려 주기도 한다.
        if (_sent == now) return;
        await (off
            ? _friends.office.send('DELETE', '/v1/push-token')
            : _friends.office.send('PUT', '/v1/push-token', {
                'platform': address!['platform'],
                'token': address['token'],
              }));
        _sent = now;
      }
    } on PostError catch (e) {
      _sent = null;
      debugPrint('push address failed: ${e.code}');
    } finally {
      _sending = false;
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

  static Push read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PushScope>()!.notifier!;

  static Push of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PushScope>()!.notifier!;
}
