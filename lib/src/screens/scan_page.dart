import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../l10n/app_localizations.dart';
import '../models/friend.dart';
import '../state/friends.dart';
import '../theme/memory_colors.dart';
import '../widgets/common.dart';
import '../widgets/paste_link.dart';

/// 친구의 QR을 찍는다. 찾은 초대를 돌려주며 닫힌다.
class ScanPage extends StatefulWidget {
  const ScanPage({super.key});

  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  bool _found = false;

  void _done(InviteLink link) {
    if (_found) return;
    _found = true;
    closePage<InviteLink>(context, link);
  }

  void _onDetect(BarcodeCapture capture) {
    final server = FriendsScope.read(context).server;
    for (final code in capture.barcodes) {
      if (InviteLink.find(code.rawValue ?? '', server) case final link?) {
        return _done(link);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            MobileScanner(
              onDetect: _onDetect,
              placeholderBuilder: (_) => const SizedBox(),
              errorBuilder: (_, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(48),
                  child: Text(
                    l.cameraDenied,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: MemoryColors.card),
                  ),
                ),
              ),
            ),
            IgnorePointer(
              child: Center(
                child: Container(
                  width: 261,
                  height: 261,
                  decoration: BoxDecoration(
                    border: Border.all(color: MemoryColors.card, width: 3),
                    borderRadius: BorderRadius.circular(28),
                  ),
                ),
              ),
            ),
            SafeArea(
              child: Column(
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: BarButton(
                      label: l.close,
                      onTap: () => Navigator.pop(context),
                      color: MemoryColors.card,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    l.scanBody,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 16,
                      color: MemoryColors.card,
                    ),
                  ),
                  const SizedBox(height: 16),
                  PasteLinkButton(onLink: _done, color: MemoryColors.card),
                  const SizedBox(height: 40),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
