// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get homeTitle => 'Photos';

  @override
  String get recent => 'Recent';

  @override
  String get draftBadge => 'Draft';

  @override
  String get emptyTitle => 'Write on the back of a photo';

  @override
  String get emptyBody => 'Pick one, turn it over, and write anywhere.';

  @override
  String get pickPhoto => 'Pick a photo';

  @override
  String get takePhoto => 'Take a photo';

  @override
  String get fromLibrary => 'Choose from library';

  @override
  String get cancel => 'Cancel';

  @override
  String get close => 'Close';

  @override
  String get done => 'Done';

  @override
  String get undo => 'Undo';

  @override
  String get redo => 'Redo';

  @override
  String get flip => 'Turn over';

  @override
  String get pen => 'Pen';

  @override
  String get text => 'Text';

  @override
  String get paste => 'Paste a photo';

  @override
  String get color => 'Color';

  @override
  String get delete => 'Delete';

  @override
  String get deleted => 'Deleted';

  @override
  String get back => 'See back';

  @override
  String get front => 'See front';

  @override
  String get edit => 'Decorate';

  @override
  String get hintText => 'Tap anywhere to write';

  @override
  String get hintTransform => 'Use two fingers to turn, resize and move';

  @override
  String get hintPen => 'Hold to pick a color next to your finger';

  @override
  String get hintWidth => 'Keep sliding up or down for thickness';

  @override
  String get cutTitle => 'Cut out';

  @override
  String get cutFree => 'Free';

  @override
  String get cutCircle => 'Circle';

  @override
  String get cutSquare => 'Square';

  @override
  String get cutHint => 'Cutouts are kept so you can use them again';

  @override
  String get cutPaste => 'Paste';

  @override
  String get photoFailed =>
      'Couldn\'t open that photo. Please try another one.';

  @override
  String get cameraDenied =>
      'MEMORY can\'t use the camera. You can turn it on in Settings.';

  @override
  String get openSettings => 'Settings';

  @override
  String get cardUnreadable => 'Couldn\'t open this photo.';

  @override
  String get saveFailed => 'Couldn\'t save. Free up some space and try again.';

  @override
  String get leaveTitle => 'Leave without saving?';

  @override
  String get leave => 'Leave';

  @override
  String get keepEditing => 'Keep editing';

  @override
  String get startFailed =>
      'Couldn\'t load your photos.\nCheck your storage and try again.';

  @override
  String get retry => 'Try again';
}
