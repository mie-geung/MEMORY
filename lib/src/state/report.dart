import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;

import '../crypto/identity.dart';
import '../data/file_store.dart';
import '../models/photo_card.dart';
import '../net/post_office.dart';
import '../render/card_assets.dart';
import '../render/side_painter.dart';

/// 운영자가 신고를 여는 공개 열쇠. 빌드할 때 넣고, 비밀 열쇠는 운영자만 갖는다.
const operatorKey = String.fromEnvironment('MEMORY_REPORT_KEY');

/// 신고하는 까닭. 이름은 운영자의 도구가 아는 말이다.
enum ReportReason { abuse, sexual, danger, spam, other }

/// 신고를 보낼 수 없다. 운영자의 열쇠가 없는 빌드다.
class NoReports implements Exception {
  const NoReports();
}

/// [card]의 앞면과 뒷면을 그림으로 굳혀 운영자만 열 수 있게 잠가 보낸다.
///
/// 서버는 무엇을 누구 때문에 신고했는지 알 수 없다. 신고한 사람의 이름은 넣지 않는다.
Future<void> sendReport(
  PostOffice office,
  FileStore files,
  PhotoCard card, {
  required String from,
  required String name,
  required DateTime at,
  required ReportReason reason,
  String key = operatorKey,
}) async {
  if (key.isEmpty) throw const NoReports();
  final sodium = office.me.sodium;
  final public = decodeId(key, 32);

  final pictures = BytesBuilder(copy: false);
  final assets = CardAssets(pixelRatio: 2);
  try {
    await assets.load(card, files);
    for (final side in CardSide.values) {
      final image = snapshotSide(card, side, assets, 2);
      try {
        final jpeg = await encodeJpeg(image, 80);
        pictures
          ..add(Uint8List(4)..buffer.asByteData().setUint32(0, jpeg.length))
          ..add(jpeg);
      } finally {
        image.dispose();
      }
    }
  } finally {
    assets.dispose();
  }

  final box = sodium.crypto.secretBox;
  final secret = box.keygen();
  try {
    final nonce = sodium.randombytes.buf(box.nonceBytes);
    final locked = Uint8List.fromList([
      ...nonce,
      ...box.easy(message: pictures.takeBytes(), nonce: nonce, key: secret),
    ]);
    final blob = await office.reserve(locked);
    await office.upload(blob, locked);
    await office.send('POST', '/v1/reports', {
      'blob': blob,
      'sealed': base64.encode(
        sodium.crypto.box.seal(
          publicKey: public,
          message: utf8.encode(
            jsonEncode({
              'v': 1,
              'reason': reason.name,
              'from': from,
              'name': name,
              'key': encodeId(secret.extractBytes()),
              'sha': encodeId(sha256.convert(locked).bytes),
              'at': at.millisecondsSinceEpoch,
            }),
          ),
        ),
      ),
    });
  } finally {
    secret.dispose();
  }
}
