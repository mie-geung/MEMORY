import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_ko.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('ko'),
  ];

  /// No description provided for @homeTitle.
  ///
  /// In en, this message translates to:
  /// **'Photos'**
  String get homeTitle;

  /// No description provided for @recent.
  ///
  /// In en, this message translates to:
  /// **'Recent'**
  String get recent;

  /// No description provided for @draftBadge.
  ///
  /// In en, this message translates to:
  /// **'Draft'**
  String get draftBadge;

  /// No description provided for @emptyTitle.
  ///
  /// In en, this message translates to:
  /// **'Write on the back of a photo'**
  String get emptyTitle;

  /// No description provided for @emptyBody.
  ///
  /// In en, this message translates to:
  /// **'Pick one, turn it over, and write anywhere.'**
  String get emptyBody;

  /// No description provided for @pickPhoto.
  ///
  /// In en, this message translates to:
  /// **'Pick a photo'**
  String get pickPhoto;

  /// No description provided for @takePhoto.
  ///
  /// In en, this message translates to:
  /// **'Take a photo'**
  String get takePhoto;

  /// No description provided for @fromLibrary.
  ///
  /// In en, this message translates to:
  /// **'Choose from library'**
  String get fromLibrary;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @close.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get close;

  /// No description provided for @done.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get done;

  /// No description provided for @undo.
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get undo;

  /// No description provided for @redo.
  ///
  /// In en, this message translates to:
  /// **'Redo'**
  String get redo;

  /// No description provided for @flip.
  ///
  /// In en, this message translates to:
  /// **'Turn over'**
  String get flip;

  /// No description provided for @pen.
  ///
  /// In en, this message translates to:
  /// **'Pen'**
  String get pen;

  /// No description provided for @text.
  ///
  /// In en, this message translates to:
  /// **'Text'**
  String get text;

  /// No description provided for @paste.
  ///
  /// In en, this message translates to:
  /// **'Paste a photo'**
  String get paste;

  /// No description provided for @color.
  ///
  /// In en, this message translates to:
  /// **'Color'**
  String get color;

  /// No description provided for @delete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get delete;

  /// No description provided for @deleted.
  ///
  /// In en, this message translates to:
  /// **'Deleted'**
  String get deleted;

  /// No description provided for @back.
  ///
  /// In en, this message translates to:
  /// **'Flip'**
  String get back;

  /// No description provided for @front.
  ///
  /// In en, this message translates to:
  /// **'Flip'**
  String get front;

  /// No description provided for @edit.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get edit;

  /// No description provided for @hintText.
  ///
  /// In en, this message translates to:
  /// **'Tap anywhere to write'**
  String get hintText;

  /// No description provided for @hintTransform.
  ///
  /// In en, this message translates to:
  /// **'Use two fingers to turn, resize and move'**
  String get hintTransform;

  /// No description provided for @hintPen.
  ///
  /// In en, this message translates to:
  /// **'Hold to pick a color next to your finger'**
  String get hintPen;

  /// No description provided for @hintWidth.
  ///
  /// In en, this message translates to:
  /// **'Keep sliding up or down for thickness'**
  String get hintWidth;

  /// No description provided for @cutTitle.
  ///
  /// In en, this message translates to:
  /// **'Cut out'**
  String get cutTitle;

  /// No description provided for @cutFree.
  ///
  /// In en, this message translates to:
  /// **'Free'**
  String get cutFree;

  /// No description provided for @cutCircle.
  ///
  /// In en, this message translates to:
  /// **'Circle'**
  String get cutCircle;

  /// No description provided for @cutSquare.
  ///
  /// In en, this message translates to:
  /// **'Square'**
  String get cutSquare;

  /// No description provided for @cutHint.
  ///
  /// In en, this message translates to:
  /// **'Cutouts are kept so you can use them again'**
  String get cutHint;

  /// No description provided for @cutPaste.
  ///
  /// In en, this message translates to:
  /// **'Paste'**
  String get cutPaste;

  /// No description provided for @photoFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t open that photo. Please try another one.'**
  String get photoFailed;

  /// No description provided for @cameraDenied.
  ///
  /// In en, this message translates to:
  /// **'MEMORY can\'t use the camera. You can turn it on in Settings.'**
  String get cameraDenied;

  /// No description provided for @openSettings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get openSettings;

  /// No description provided for @cardUnreadable.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t open this photo.'**
  String get cardUnreadable;

  /// No description provided for @saveFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save. Free up some space and try again.'**
  String get saveFailed;

  /// No description provided for @leaveTitle.
  ///
  /// In en, this message translates to:
  /// **'Leave without saving?'**
  String get leaveTitle;

  /// No description provided for @leave.
  ///
  /// In en, this message translates to:
  /// **'Leave'**
  String get leave;

  /// No description provided for @keepEditing.
  ///
  /// In en, this message translates to:
  /// **'Keep editing'**
  String get keepEditing;

  /// No description provided for @startFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load your photos'**
  String get startFailed;

  /// No description provided for @startFailedBody.
  ///
  /// In en, this message translates to:
  /// **'Your photos are still here.\nCheck your storage and try again.'**
  String get startFailedBody;

  /// No description provided for @leaveBody.
  ///
  /// In en, this message translates to:
  /// **'Your latest changes couldn\'t be saved. If you leave now, you\'ll lose them.'**
  String get leaveBody;

  /// No description provided for @retry.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get retry;

  /// No description provided for @replay.
  ///
  /// In en, this message translates to:
  /// **'Replay'**
  String get replay;

  /// No description provided for @save.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// No description provided for @savedToPhotos.
  ///
  /// In en, this message translates to:
  /// **'Saved the front and back to Photos'**
  String get savedToPhotos;

  /// No description provided for @photosDenied.
  ///
  /// In en, this message translates to:
  /// **'Can\'t save to Photos. You can turn it on in Settings.'**
  String get photosDenied;

  /// No description provided for @cutObject.
  ///
  /// In en, this message translates to:
  /// **'Object'**
  String get cutObject;

  /// No description provided for @cutObjectNone.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t find an object. Try cutting it out by hand.'**
  String get cutObjectNone;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'ko'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'ko':
      return AppLocalizationsKo();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
