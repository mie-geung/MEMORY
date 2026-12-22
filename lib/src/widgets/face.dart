import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../data/file_store.dart' show encodeJpeg;
import '../render/card_assets.dart' show decodeImage;
import '../theme/memory_colors.dart';

/// 동그란 얼굴. 사진이 없으면 이름 첫 글자를 쓴다.
class Face extends StatelessWidget {
  const Face({
    super.key,
    required this.name,
    this.uid,
    this.photo,
    this.size = 54,
  });

  final String name;

  /// 사진이 없을 때의 바탕색을 고른다. 없으면 회색이다.
  final String? uid;
  final Uint8List? photo;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = switch (uid) {
      final uid? =>
        MemoryColors.faces[uid.codeUnits.fold(0, (a, b) => a + b) %
            MemoryColors.faces.length],
      null => MemoryColors.line,
    };
    final letter = ColoredBox(
      color: color,
      child: Center(
        child: Text(
          name.characters.take(1).string,
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontSize: size * 0.36,
            fontWeight: FontWeight.w500,
            color: uid == null ? MemoryColors.secondary : MemoryColors.card,
          ),
        ),
      ),
    );
    return ExcludeSemantics(
      child: ClipOval(
        child: SizedBox.square(
          dimension: size,
          child: switch (photo) {
            final photo? => Image.memory(
              photo,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => letter,
            ),
            null => letter,
          },
        ),
      ),
    );
  }
}

const _faceSide = 256;

/// 잠긴 소개에 들어갈 수 있는 크기. 서버는 소개 하나를 96KB까지 받는다.
const _faceBytes = 48 * 1024;

/// 고른 사진의 가운데를 작은 정사각형 JPEG로 만든다. 촬영 위치는 남지 않는다.
Future<Uint8List> makeFace(Uint8List photo) async {
  final image = await decodeImage(photo, longSide: 1024);
  final side = image.width < image.height ? image.width : image.height;
  final recorder = ui.PictureRecorder();
  final square = Offset.zero & const Size.square(_faceSide * 1.0);
  Canvas(recorder)
    ..drawColor(MemoryColors.card, BlendMode.src)
    ..drawImageRect(
      image,
      Rect.fromCenter(
        center: Offset(image.width / 2, image.height / 2),
        width: side * 1.0,
        height: side * 1.0,
      ),
      square,
      Paint()..filterQuality = FilterQuality.medium,
    );
  final picture = recorder.endRecording();
  final small = await picture.toImage(_faceSide, _faceSide);
  picture.dispose();
  image.dispose();
  try {
    for (final quality in [80, 60, 40]) {
      final jpeg = await encodeJpeg(small, quality);
      if (jpeg.length <= _faceBytes) return jpeg;
    }
    return await encodeJpeg(small, 10);
  } finally {
    small.dispose();
  }
}
