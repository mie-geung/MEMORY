import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

const _channel = MethodChannel('memory/object_cutter');

/// '물건만' 오리기를 쓸 수 있는지. iPhone의 iOS 17부터 된다.
Future<bool> canCutObject() async {
  try {
    return await _channel.invokeMethod<bool>('isSupported') ?? false;
  } on MissingPluginException {
    return false;
  }
}

/// [photo]에서 물건만 남기고 나머지를 투명하게 한 같은 크기의 그림.
/// 물건을 찾지 못하면 null. 사진은 휴대폰 밖으로 나가지 않는다.
Future<ui.Image?> cutObject(ui.Image photo) async {
  final data = await photo.toByteData();
  if (data == null) return null;
  final pixels = await _channel.invokeMethod<Uint8List>('cut', {
    'pixels': data.buffer.asUint8List(),
    'width': photo.width,
    'height': photo.height,
  });
  if (pixels == null) return null;
  final done = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    pixels,
    photo.width,
    photo.height,
    ui.PixelFormat.rgba8888,
    done.complete,
  );
  return done.future;
}
