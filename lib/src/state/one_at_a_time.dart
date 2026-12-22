/// 한 번에 하나만 도는 일. 도는 중에 또 부르면 끝난 뒤 한 번 더 한다.
///
/// 도는 일에 그냥 합류하면, 그 일이 이미 목록을 가져온 뒤에 생긴 것을 놓친다.
class OneAtATime<T> {
  OneAtATime(this._work);

  final Future<T> Function() _work;
  Future<T>? _running;
  Future<T>? _next;

  /// 지금 도는 일. 없으면 null.
  Future<T>? get running => _running;

  /// 도는 중에 여러 번 불러도 다음 한 번을 함께 기다린다.
  Future<T> call() {
    if (_next case final next?) return next;
    final running = _running;
    return running == null ? _start() : _next = _after(running);
  }

  Future<T> _after(Future<T> running) async {
    try {
      await running;
    } on Object {
      // 앞의 일이 실패한 것은 앞에서 부른 쪽이 안다.
    }
    _next = null;
    return _start();
  }

  Future<T> _start() => _running = _work().whenComplete(() => _running = null);
}
