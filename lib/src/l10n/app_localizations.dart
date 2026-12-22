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

  /// No description provided for @home.
  ///
  /// In en, this message translates to:
  /// **'Home'**
  String get home;

  /// No description provided for @friends.
  ///
  /// In en, this message translates to:
  /// **'Friends'**
  String get friends;

  /// No description provided for @next.
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get next;

  /// No description provided for @skip.
  ///
  /// In en, this message translates to:
  /// **'Skip'**
  String get skip;

  /// No description provided for @notNow.
  ///
  /// In en, this message translates to:
  /// **'Not now'**
  String get notNow;

  /// No description provided for @start.
  ///
  /// In en, this message translates to:
  /// **'Start'**
  String get start;

  /// No description provided for @nameTitle.
  ///
  /// In en, this message translates to:
  /// **'What’s your name?'**
  String get nameTitle;

  /// No description provided for @nameBody.
  ///
  /// In en, this message translates to:
  /// **'Your friends will see this'**
  String get nameBody;

  /// No description provided for @nameHint.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get nameHint;

  /// No description provided for @faceTitle.
  ///
  /// In en, this message translates to:
  /// **'Add your face?'**
  String get faceTitle;

  /// No description provided for @faceBody.
  ///
  /// In en, this message translates to:
  /// **'You can do this later'**
  String get faceBody;

  /// No description provided for @otherPhoto.
  ///
  /// In en, this message translates to:
  /// **'Choose another photo'**
  String get otherPhoto;

  /// No description provided for @startSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t get started. Check your storage and try again.'**
  String get startSaveFailed;

  /// No description provided for @pasteLink.
  ///
  /// In en, this message translates to:
  /// **'Paste an invite link'**
  String get pasteLink;

  /// No description provided for @linkKept.
  ///
  /// In en, this message translates to:
  /// **'Link added. Pick a name to continue.'**
  String get linkKept;

  /// No description provided for @linkUnknown.
  ///
  /// In en, this message translates to:
  /// **'This isn’t a MEMORY link.'**
  String get linkUnknown;

  /// No description provided for @friendsEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No friends yet'**
  String get friendsEmptyTitle;

  /// No description provided for @friendsEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'Show your QR or send a link\nto become friends.'**
  String get friendsEmptyBody;

  /// No description provided for @neverSent.
  ///
  /// In en, this message translates to:
  /// **'No photos shared yet'**
  String get neverSent;

  /// No description provided for @invite.
  ///
  /// In en, this message translates to:
  /// **'Invite'**
  String get invite;

  /// No description provided for @inviteTitle.
  ///
  /// In en, this message translates to:
  /// **'Invite a friend'**
  String get inviteTitle;

  /// No description provided for @inviteBody.
  ///
  /// In en, this message translates to:
  /// **'Have your friend scan this QR'**
  String get inviteBody;

  /// No description provided for @inviteLimit.
  ///
  /// In en, this message translates to:
  /// **'Works for one person, for 7 days'**
  String get inviteLimit;

  /// No description provided for @inviteAgain.
  ///
  /// In en, this message translates to:
  /// **'The link you sent is for one person. This QR is a new invite.'**
  String get inviteAgain;

  /// No description provided for @qrLabel.
  ///
  /// In en, this message translates to:
  /// **'My invite QR'**
  String get qrLabel;

  /// No description provided for @sendLink.
  ///
  /// In en, this message translates to:
  /// **'Send link'**
  String get sendLink;

  /// No description provided for @scanQr.
  ///
  /// In en, this message translates to:
  /// **'Scan a friend’s QR'**
  String get scanQr;

  /// No description provided for @scanBody.
  ///
  /// In en, this message translates to:
  /// **'Point at your friend’s QR'**
  String get scanBody;

  /// No description provided for @rename.
  ///
  /// In en, this message translates to:
  /// **'Change nickname'**
  String get rename;

  /// No description provided for @renameBody.
  ///
  /// In en, this message translates to:
  /// **'Only you can see this.'**
  String get renameBody;

  /// No description provided for @unfriend.
  ///
  /// In en, this message translates to:
  /// **'Remove friend'**
  String get unfriend;

  /// No description provided for @block.
  ///
  /// In en, this message translates to:
  /// **'Block'**
  String get block;

  /// No description provided for @unblock.
  ///
  /// In en, this message translates to:
  /// **'Unblock'**
  String get unblock;

  /// No description provided for @accept.
  ///
  /// In en, this message translates to:
  /// **'Become friends'**
  String get accept;

  /// No description provided for @offline.
  ///
  /// In en, this message translates to:
  /// **'No connection. Check your internet and try again.'**
  String get offline;

  /// No description provided for @acceptLater.
  ///
  /// In en, this message translates to:
  /// **'No connection right now.\nYou’ll become friends once you’re online.'**
  String get acceptLater;

  /// No description provided for @tryLater.
  ///
  /// In en, this message translates to:
  /// **'Try again in a moment.'**
  String get tryLater;

  /// No description provided for @inviteEnded.
  ///
  /// In en, this message translates to:
  /// **'This invite has ended'**
  String get inviteEnded;

  /// No description provided for @inviteEndedBody.
  ///
  /// In en, this message translates to:
  /// **'It was already used or is over 7 days old.\nAsk your friend for a new one.'**
  String get inviteEndedBody;

  /// No description provided for @inviteOwn.
  ///
  /// In en, this message translates to:
  /// **'This is your own invite'**
  String get inviteOwn;

  /// No description provided for @inviteOwnBody.
  ///
  /// In en, this message translates to:
  /// **'A friend can open it to become friends.'**
  String get inviteOwnBody;

  /// No description provided for @inviteFriends.
  ///
  /// In en, this message translates to:
  /// **'You’re already friends'**
  String get inviteFriends;

  /// No description provided for @inviteBlocked.
  ///
  /// In en, this message translates to:
  /// **'This is from someone you blocked'**
  String get inviteBlocked;

  /// No description provided for @inviteBlockedBody.
  ///
  /// In en, this message translates to:
  /// **'Unblock them to be friends again.'**
  String get inviteBlockedBody;

  /// No description provided for @inviteBroken.
  ///
  /// In en, this message translates to:
  /// **'This invite won’t open'**
  String get inviteBroken;

  /// No description provided for @inviteBrokenBody.
  ///
  /// In en, this message translates to:
  /// **'The link may be cut off.\nAsk your friend to send it again.'**
  String get inviteBrokenBody;

  /// No description provided for @offlineTitle.
  ///
  /// In en, this message translates to:
  /// **'No connection'**
  String get offlineTitle;

  /// No description provided for @offlineBody.
  ///
  /// In en, this message translates to:
  /// **'Check your internet and try again.'**
  String get offlineBody;

  /// No description provided for @movedBody.
  ///
  /// In en, this message translates to:
  /// **'Another phone is using this name tag.'**
  String get movedBody;

  /// No description provided for @tooManyPeople.
  ///
  /// In en, this message translates to:
  /// **'You can have up to 1,000 friends.'**
  String get tooManyPeople;

  /// No description provided for @keyLostTitle.
  ///
  /// In en, this message translates to:
  /// **'Reconnect with friends'**
  String get keyLostTitle;

  /// No description provided for @keyLostBody.
  ///
  /// In en, this message translates to:
  /// **'Your photos are still here.\nThis is a new phone, so you’ll need to add friends again.'**
  String get keyLostBody;

  /// No description provided for @keyLostStart.
  ///
  /// In en, this message translates to:
  /// **'Start fresh'**
  String get keyLostStart;

  /// No description provided for @unfriendAskBody.
  ///
  /// In en, this message translates to:
  /// **'You can’t send each other photos. Photos you already have stay.'**
  String get unfriendAskBody;

  /// No description provided for @blockAskBody.
  ///
  /// In en, this message translates to:
  /// **'You won’t get their photos or invites. They won’t be told.'**
  String get blockAskBody;

  /// No description provided for @friendAsk.
  ///
  /// In en, this message translates to:
  /// **'Become friends\nwith {name}?'**
  String friendAsk(String name);

  /// No description provided for @friendNow.
  ///
  /// In en, this message translates to:
  /// **'You and {name} are friends now'**
  String friendNow(String name);

  /// No description provided for @unfriendAsk.
  ///
  /// In en, this message translates to:
  /// **'Remove {name}?'**
  String unfriendAsk(String name);

  /// No description provided for @blockAsk.
  ///
  /// In en, this message translates to:
  /// **'Block {name}?'**
  String blockAsk(String name);

  /// No description provided for @shareText.
  ///
  /// In en, this message translates to:
  /// **'Be my friend on MEMORY\n{link}'**
  String shareText(String link);

  /// No description provided for @received.
  ///
  /// In en, this message translates to:
  /// **'Received'**
  String get received;

  /// No description provided for @mine.
  ///
  /// In en, this message translates to:
  /// **'Mine'**
  String get mine;

  /// No description provided for @receivedEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No photos from friends yet'**
  String get receivedEmptyTitle;

  /// No description provided for @receivedEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'Photos your friends send show up here.'**
  String get receivedEmptyBody;

  /// No description provided for @receiveFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t save the photo. Free up some space and try again.'**
  String get receiveFailed;

  /// No description provided for @newPhoto.
  ///
  /// In en, this message translates to:
  /// **'New photo'**
  String get newPhoto;

  /// No description provided for @justNow.
  ///
  /// In en, this message translates to:
  /// **'Just now'**
  String get justNow;

  /// No description provided for @someone.
  ///
  /// In en, this message translates to:
  /// **'A friend'**
  String get someone;

  /// No description provided for @sending.
  ///
  /// In en, this message translates to:
  /// **'Sending'**
  String get sending;

  /// No description provided for @sendWhenOnline.
  ///
  /// In en, this message translates to:
  /// **'Sends when online'**
  String get sendWhenOnline;

  /// No description provided for @notDelivered.
  ///
  /// In en, this message translates to:
  /// **'Not sent'**
  String get notDelivered;

  /// No description provided for @send.
  ///
  /// In en, this message translates to:
  /// **'Send'**
  String get send;

  /// No description provided for @sendAgain.
  ///
  /// In en, this message translates to:
  /// **'Send again'**
  String get sendAgain;

  /// No description provided for @sendLater.
  ///
  /// In en, this message translates to:
  /// **'Send later'**
  String get sendLater;

  /// No description provided for @sendTo.
  ///
  /// In en, this message translates to:
  /// **'Who’s it for?'**
  String get sendTo;

  /// No description provided for @sendHint.
  ///
  /// In en, this message translates to:
  /// **'Slide the photo up to send'**
  String get sendHint;

  /// No description provided for @sendChoose.
  ///
  /// In en, this message translates to:
  /// **'Choose who gets it'**
  String get sendChoose;

  /// No description provided for @sendNobodyBody.
  ///
  /// In en, this message translates to:
  /// **'Invite a friend to send this photo.\nIt’s saved in Mine.'**
  String get sendNobodyBody;

  /// No description provided for @sentToAll.
  ///
  /// In en, this message translates to:
  /// **'Everyone already has this photo'**
  String get sentToAll;

  /// No description provided for @photoSent.
  ///
  /// In en, this message translates to:
  /// **'Photo sent'**
  String get photoSent;

  /// No description provided for @sentDone.
  ///
  /// In en, this message translates to:
  /// **'Sent'**
  String get sentDone;

  /// No description provided for @notifyTitle.
  ///
  /// In en, this message translates to:
  /// **'Want to know when a photo arrives?'**
  String get notifyTitle;

  /// No description provided for @notifyBody.
  ///
  /// In en, this message translates to:
  /// **'We’ll tell you when a friend sends a photo\nor accepts your invite.\nYou can turn this off anytime in Settings.'**
  String get notifyBody;

  /// No description provided for @notifySample.
  ///
  /// In en, this message translates to:
  /// **'A friend threw you a photo'**
  String get notifySample;

  /// No description provided for @notifyOn.
  ///
  /// In en, this message translates to:
  /// **'Turn on notifications'**
  String get notifyOn;

  /// No description provided for @willSend.
  ///
  /// In en, this message translates to:
  /// **'It’ll send when you’re online'**
  String get willSend;

  /// No description provided for @sendWhenRoom.
  ///
  /// In en, this message translates to:
  /// **'Sends when there’s room'**
  String get sendWhenRoom;

  /// No description provided for @willSendRoom.
  ///
  /// In en, this message translates to:
  /// **'It’ll send when there’s room'**
  String get willSendRoom;

  /// No description provided for @storageFull.
  ///
  /// In en, this message translates to:
  /// **'Too many photos are waiting to be opened. We’ll send this once your friends get theirs.'**
  String get storageFull;

  /// No description provided for @serverFull.
  ///
  /// In en, this message translates to:
  /// **'The server is full right now. We’ll continue when there’s room.'**
  String get serverFull;

  /// No description provided for @tooLate.
  ///
  /// In en, this message translates to:
  /// **'Already sent, so it can’t be undone'**
  String get tooLate;

  /// No description provided for @tooBig.
  ///
  /// In en, this message translates to:
  /// **'There’s too much on this photo to send. Remove a little and try again.'**
  String get tooBig;

  /// No description provided for @openPhoto.
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get openPhoto;

  /// No description provided for @toOne.
  ///
  /// In en, this message translates to:
  /// **'To {name}'**
  String toOne(String name);

  /// No description provided for @toMany.
  ///
  /// In en, this message translates to:
  /// **'To {name} +{count}'**
  String toMany(String name, int count);

  /// No description provided for @sendPeople.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{{names}} other{{names} · {count} people}}'**
  String sendPeople(String names, int count);

  /// No description provided for @sendingTo.
  ///
  /// In en, this message translates to:
  /// **'Sending to {names}'**
  String sendingTo(String names);

  /// No description provided for @notDeliveredTo.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t send to {names}'**
  String notDeliveredTo(String names);

  /// No description provided for @tooManyChosen.
  ///
  /// In en, this message translates to:
  /// **'You can send to up to {count} people at once'**
  String tooManyChosen(int count);

  /// No description provided for @arrivedFrom.
  ///
  /// In en, this message translates to:
  /// **'From {names}'**
  String arrivedFrom(String names);

  /// No description provided for @arrived.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{A photo for you} other{{count} photos for you}}'**
  String arrived(int count);

  /// No description provided for @react.
  ///
  /// In en, this message translates to:
  /// **'React'**
  String get react;

  /// No description provided for @reactTo.
  ///
  /// In en, this message translates to:
  /// **'React to {name}'**
  String reactTo(String name);

  /// No description provided for @reactionSent.
  ///
  /// In en, this message translates to:
  /// **'Reaction sent'**
  String get reactionSent;

  /// No description provided for @reactionOf.
  ///
  /// In en, this message translates to:
  /// **'{name}’s reaction'**
  String reactionOf(String name);

  /// No description provided for @reactionTo.
  ///
  /// In en, this message translates to:
  /// **'Your reaction to {name}'**
  String reactionTo(String name);

  /// No description provided for @reactionNumber.
  ///
  /// In en, this message translates to:
  /// **'Reaction {number} of {count}'**
  String reactionNumber(int count, int number);

  /// No description provided for @reactionNone.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 reaction} other{{count} reactions}}. Tap to see them in turn'**
  String reactionNone(int count);

  /// No description provided for @reactionFull.
  ///
  /// In en, this message translates to:
  /// **'A photo can have up to {count} reactions'**
  String reactionFull(int count);

  /// No description provided for @newReaction.
  ///
  /// In en, this message translates to:
  /// **'New reaction'**
  String get newReaction;

  /// No description provided for @arrivedReaction.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{A reaction arrived} other{{count} reactions arrived}}'**
  String arrivedReaction(int count);

  /// No description provided for @otherApp.
  ///
  /// In en, this message translates to:
  /// **'Other app'**
  String get otherApp;

  /// No description provided for @toOtherApp.
  ///
  /// In en, this message translates to:
  /// **'Send with another app'**
  String get toOtherApp;

  /// No description provided for @linkShare.
  ///
  /// In en, this message translates to:
  /// **'Open it in MEMORY to flip the photo and watch it being drawn\n{link}'**
  String linkShare(String link);

  /// No description provided for @linkMade.
  ///
  /// In en, this message translates to:
  /// **'The link works for 7 days. You can end it from the photo.'**
  String get linkMade;

  /// No description provided for @linkUntil.
  ///
  /// In en, this message translates to:
  /// **'The link works until {date}'**
  String linkUntil(String date);

  /// No description provided for @endLink.
  ///
  /// In en, this message translates to:
  /// **'End link'**
  String get endLink;

  /// No description provided for @endLinkAsk.
  ///
  /// In en, this message translates to:
  /// **'End the link?'**
  String get endLinkAsk;

  /// No description provided for @endLinkBody.
  ///
  /// In en, this message translates to:
  /// **'No one can open the photo with this link anymore. Pictures and photos already received stay.'**
  String get endLinkBody;

  /// No description provided for @linkEndedDone.
  ///
  /// In en, this message translates to:
  /// **'Link ended'**
  String get linkEndedDone;

  /// No description provided for @linkFrom.
  ///
  /// In en, this message translates to:
  /// **'A photo from {name}'**
  String linkFrom(String name);

  /// No description provided for @linkGone.
  ///
  /// In en, this message translates to:
  /// **'This link has ended'**
  String get linkGone;

  /// No description provided for @linkGoneBody.
  ///
  /// In en, this message translates to:
  /// **'It is over 7 days old, was opened many times,\nor the sender ended it.'**
  String get linkGoneBody;

  /// No description provided for @linkBroken.
  ///
  /// In en, this message translates to:
  /// **'This link can’t be opened'**
  String get linkBroken;

  /// No description provided for @linkBrokenBody.
  ///
  /// In en, this message translates to:
  /// **'It may have been cut off.\nAsk the sender to send it again.'**
  String get linkBrokenBody;

  /// No description provided for @linkNewer.
  ///
  /// In en, this message translates to:
  /// **'Please update the app'**
  String get linkNewer;

  /// No description provided for @linkNewerBody.
  ///
  /// In en, this message translates to:
  /// **'This photo was made with a newer MEMORY.\nUpdate to see it.'**
  String get linkNewerBody;

  /// No description provided for @linkBlocked.
  ///
  /// In en, this message translates to:
  /// **'This photo is from someone you blocked'**
  String get linkBlocked;

  /// No description provided for @settings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settings;

  /// No description provided for @changeMe.
  ///
  /// In en, this message translates to:
  /// **'Change name and photo'**
  String get changeMe;

  /// No description provided for @notifications.
  ///
  /// In en, this message translates to:
  /// **'Notifications'**
  String get notifications;

  /// No description provided for @on.
  ///
  /// In en, this message translates to:
  /// **'On'**
  String get on;

  /// No description provided for @off.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get off;

  /// No description provided for @tellSeen.
  ///
  /// In en, this message translates to:
  /// **'Let friends know I opened'**
  String get tellSeen;

  /// No description provided for @tellSeenBody.
  ///
  /// In en, this message translates to:
  /// **'When this is on, the friend who sent a photo is told the first time you open it. You see when friends open yours only if they turn this on.'**
  String get tellSeenBody;

  /// No description provided for @blockedPeople.
  ///
  /// In en, this message translates to:
  /// **'Blocked people'**
  String get blockedPeople;

  /// No description provided for @peopleCount.
  ///
  /// In en, this message translates to:
  /// **'{n}'**
  String peopleCount(int n);

  /// No description provided for @cutouts.
  ///
  /// In en, this message translates to:
  /// **'Saved cutouts'**
  String get cutouts;

  /// No description provided for @photoCount.
  ///
  /// In en, this message translates to:
  /// **'{n}'**
  String photoCount(int n);

  /// No description provided for @makeBackup.
  ///
  /// In en, this message translates to:
  /// **'Make a backup'**
  String get makeBackup;

  /// No description provided for @contact.
  ///
  /// In en, this message translates to:
  /// **'Contact us'**
  String get contact;

  /// No description provided for @privacy.
  ///
  /// In en, this message translates to:
  /// **'Privacy policy'**
  String get privacy;

  /// No description provided for @terms.
  ///
  /// In en, this message translates to:
  /// **'Terms of use'**
  String get terms;

  /// No description provided for @openSource.
  ///
  /// In en, this message translates to:
  /// **'Open source'**
  String get openSource;

  /// No description provided for @version.
  ///
  /// In en, this message translates to:
  /// **'Version'**
  String get version;

  /// No description provided for @eraseAll.
  ///
  /// In en, this message translates to:
  /// **'Erase everything'**
  String get eraseAll;

  /// No description provided for @eraseAsk.
  ///
  /// In en, this message translates to:
  /// **'Erase everything?'**
  String get eraseAsk;

  /// No description provided for @eraseAskBody.
  ///
  /// In en, this message translates to:
  /// **'Your photos, friends and name tag will be erased from this phone and our server. This can’t be undone.\nPhotos friends already received stay on their phones.'**
  String get eraseAskBody;

  /// No description provided for @eraseAskMoved.
  ///
  /// In en, this message translates to:
  /// **'All photos on this phone will be erased. This can’t be undone.\nEverything on your new phone stays.'**
  String get eraseAskMoved;

  /// No description provided for @erasing.
  ///
  /// In en, this message translates to:
  /// **'Erasing'**
  String get erasing;

  /// No description provided for @eraseFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t erase. Please try again.'**
  String get eraseFailed;

  /// No description provided for @changePhoto.
  ///
  /// In en, this message translates to:
  /// **'Change photo'**
  String get changePhoto;

  /// No description provided for @removePhoto.
  ///
  /// In en, this message translates to:
  /// **'Remove photo'**
  String get removePhoto;

  /// No description provided for @changeMeBody.
  ///
  /// In en, this message translates to:
  /// **'Your friends will see the new name and photo.'**
  String get changeMeBody;

  /// No description provided for @badName.
  ///
  /// In en, this message translates to:
  /// **'You can’t use this name'**
  String get badName;

  /// No description provided for @blockedBody.
  ///
  /// In en, this message translates to:
  /// **'Blocked people can’t send you photos, reactions or invites. They aren’t told.'**
  String get blockedBody;

  /// No description provided for @blockedEmpty.
  ///
  /// In en, this message translates to:
  /// **'You haven’t blocked anyone'**
  String get blockedEmpty;

  /// No description provided for @unblocked.
  ///
  /// In en, this message translates to:
  /// **'Unblocked {name}'**
  String unblocked(String name);

  /// No description provided for @cutoutsBody.
  ///
  /// In en, this message translates to:
  /// **'Tap to delete. Photos that already use one keep it.'**
  String get cutoutsBody;

  /// No description provided for @cutoutsEmpty.
  ///
  /// In en, this message translates to:
  /// **'No saved cutouts'**
  String get cutoutsEmpty;

  /// No description provided for @cutout.
  ///
  /// In en, this message translates to:
  /// **'Cutout {n}'**
  String cutout(int n);

  /// No description provided for @cutoutAsk.
  ///
  /// In en, this message translates to:
  /// **'Delete this cutout?'**
  String get cutoutAsk;

  /// No description provided for @backupTitle.
  ///
  /// In en, this message translates to:
  /// **'For moving to a new phone'**
  String get backupTitle;

  /// No description provided for @backupBody.
  ///
  /// In en, this message translates to:
  /// **'Your photos, friends and name tag go into one file, locked with a password. If you forget it, no one can open the file.'**
  String get backupBody;

  /// No description provided for @newPassword.
  ///
  /// In en, this message translates to:
  /// **'Password (8 or more)'**
  String get newPassword;

  /// No description provided for @passwordAgain.
  ///
  /// In en, this message translates to:
  /// **'Once more'**
  String get passwordAgain;

  /// No description provided for @passwordDiffers.
  ///
  /// In en, this message translates to:
  /// **'The passwords don’t match'**
  String get passwordDiffers;

  /// No description provided for @makeBackupFile.
  ///
  /// In en, this message translates to:
  /// **'Make backup file'**
  String get makeBackupFile;

  /// No description provided for @backupMaking.
  ///
  /// In en, this message translates to:
  /// **'Packing'**
  String get backupMaking;

  /// No description provided for @backupDone.
  ///
  /// In en, this message translates to:
  /// **'Backup file made. Please remember the password.'**
  String get backupDone;

  /// No description provided for @backupFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t make the backup file. Check that your phone has space.'**
  String get backupFailed;

  /// No description provided for @restore.
  ///
  /// In en, this message translates to:
  /// **'Restore from a backup'**
  String get restore;

  /// No description provided for @restoreTitle.
  ///
  /// In en, this message translates to:
  /// **'Enter the password you chose for the backup'**
  String get restoreTitle;

  /// No description provided for @restoreBody.
  ///
  /// In en, this message translates to:
  /// **'Your old phone will no longer send or receive.'**
  String get restoreBody;

  /// No description provided for @password.
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get password;

  /// No description provided for @restoreGo.
  ///
  /// In en, this message translates to:
  /// **'Restore'**
  String get restoreGo;

  /// No description provided for @restoring.
  ///
  /// In en, this message translates to:
  /// **'Restoring'**
  String get restoring;

  /// No description provided for @restorePassword.
  ///
  /// In en, this message translates to:
  /// **'Wrong password'**
  String get restorePassword;

  /// No description provided for @restoreDamaged.
  ///
  /// In en, this message translates to:
  /// **'The file is damaged and can’t be restored'**
  String get restoreDamaged;

  /// No description provided for @restoreNotBackup.
  ///
  /// In en, this message translates to:
  /// **'This isn’t a MEMORY backup file'**
  String get restoreNotBackup;

  /// No description provided for @restoreNewer.
  ///
  /// In en, this message translates to:
  /// **'This backup is from a newer MEMORY. Please update the app.'**
  String get restoreNewer;

  /// No description provided for @restoreFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t restore. Check that your phone has space.'**
  String get restoreFailed;

  /// No description provided for @movedTitle.
  ///
  /// In en, this message translates to:
  /// **'You moved to another phone'**
  String get movedTitle;

  /// No description provided for @movedPageBody.
  ///
  /// In en, this message translates to:
  /// **'You now send and receive on the new phone.\nYou can still look at the photos here.'**
  String get movedPageBody;

  /// No description provided for @seePhotos.
  ///
  /// In en, this message translates to:
  /// **'See photos'**
  String get seePhotos;

  /// No description provided for @eraseHere.
  ///
  /// In en, this message translates to:
  /// **'Erase everything on this phone'**
  String get eraseHere;

  /// No description provided for @more.
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get more;

  /// No description provided for @report.
  ///
  /// In en, this message translates to:
  /// **'Report'**
  String get report;

  /// No description provided for @reportTitle.
  ///
  /// In en, this message translates to:
  /// **'What’s wrong?'**
  String get reportTitle;

  /// No description provided for @reportAbuse.
  ///
  /// In en, this message translates to:
  /// **'Bullying or threats'**
  String get reportAbuse;

  /// No description provided for @reportSexual.
  ///
  /// In en, this message translates to:
  /// **'Sexual content'**
  String get reportSexual;

  /// No description provided for @reportDanger.
  ///
  /// In en, this message translates to:
  /// **'Violent or dangerous'**
  String get reportDanger;

  /// No description provided for @reportSpam.
  ///
  /// In en, this message translates to:
  /// **'Ads or a scam'**
  String get reportSpam;

  /// No description provided for @reportOther.
  ///
  /// In en, this message translates to:
  /// **'Something else'**
  String get reportOther;

  /// No description provided for @reportBody.
  ///
  /// In en, this message translates to:
  /// **'The front and back of this photo and the sender’s name tag are sent, locked so only our team can open them. The sender isn’t told who reported.'**
  String get reportBody;

  /// No description provided for @reportAgree.
  ///
  /// In en, this message translates to:
  /// **'Send this photo to the team'**
  String get reportAgree;

  /// No description provided for @reporting.
  ///
  /// In en, this message translates to:
  /// **'Reporting'**
  String get reporting;

  /// No description provided for @reported.
  ///
  /// In en, this message translates to:
  /// **'Reported'**
  String get reported;

  /// No description provided for @reportedAsk.
  ///
  /// In en, this message translates to:
  /// **'The photo was deleted from this phone.\nBlock this person?'**
  String get reportedAsk;

  /// No description provided for @reportedBody.
  ///
  /// In en, this message translates to:
  /// **'The photo was deleted from this phone.'**
  String get reportedBody;

  /// No description provided for @reportedGuestBody.
  ///
  /// In en, this message translates to:
  /// **'The photo wasn’t saved.'**
  String get reportedGuestBody;

  /// No description provided for @noBlock.
  ///
  /// In en, this message translates to:
  /// **'Don’t block'**
  String get noBlock;

  /// No description provided for @noReports.
  ///
  /// In en, this message translates to:
  /// **'Reports can’t be sent right now'**
  String get noReports;

  /// No description provided for @tooManyReports.
  ///
  /// In en, this message translates to:
  /// **'You can’t report more today. Please try again tomorrow.'**
  String get tooManyReports;

  /// No description provided for @arrivedFirst.
  ///
  /// In en, this message translates to:
  /// **'Your first photo arrived'**
  String get arrivedFirst;

  /// No description provided for @firstTitle.
  ///
  /// In en, this message translates to:
  /// **'The first photo from {name}'**
  String firstTitle(String name);

  /// No description provided for @firstGuestTitle.
  ///
  /// In en, this message translates to:
  /// **'A photo from a link'**
  String get firstGuestTitle;

  /// No description provided for @firstBody.
  ///
  /// In en, this message translates to:
  /// **'Open it if you know who sent it.'**
  String get firstBody;

  /// No description provided for @sensitiveTitle.
  ///
  /// In en, this message translates to:
  /// **'This photo may be sensitive'**
  String get sensitiveTitle;

  /// No description provided for @sensitiveBody.
  ///
  /// In en, this message translates to:
  /// **'Your phone checked it.\nThe result never leaves your phone.'**
  String get sensitiveBody;

  /// No description provided for @openedBy.
  ///
  /// In en, this message translates to:
  /// **'Opened by {names}'**
  String openedBy(String names);

  /// No description provided for @badWords.
  ///
  /// In en, this message translates to:
  /// **'It has strong language, so it can’t be sent. Please change the text.'**
  String get badWords;

  /// No description provided for @reactionsHeavy.
  ///
  /// In en, this message translates to:
  /// **'This photo is full of reactions. Keep going with a new photo.'**
  String get reactionsHeavy;

  /// No description provided for @colorBlack.
  ///
  /// In en, this message translates to:
  /// **'Black'**
  String get colorBlack;

  /// No description provided for @colorWhite.
  ///
  /// In en, this message translates to:
  /// **'White'**
  String get colorWhite;

  /// No description provided for @colorGray.
  ///
  /// In en, this message translates to:
  /// **'Gray'**
  String get colorGray;

  /// No description provided for @colorRed.
  ///
  /// In en, this message translates to:
  /// **'Red'**
  String get colorRed;

  /// No description provided for @colorOrange.
  ///
  /// In en, this message translates to:
  /// **'Orange'**
  String get colorOrange;

  /// No description provided for @colorGreen.
  ///
  /// In en, this message translates to:
  /// **'Green'**
  String get colorGreen;

  /// No description provided for @colorBlue.
  ///
  /// In en, this message translates to:
  /// **'Blue'**
  String get colorBlue;

  /// No description provided for @colorPurple.
  ///
  /// In en, this message translates to:
  /// **'Purple'**
  String get colorPurple;

  /// No description provided for @colorCustom.
  ///
  /// In en, this message translates to:
  /// **'Custom color'**
  String get colorCustom;

  /// No description provided for @needsUpdate.
  ///
  /// In en, this message translates to:
  /// **'Something arrived that needs a newer version of the app'**
  String get needsUpdate;

  /// No description provided for @agreeByStarting.
  ///
  /// In en, this message translates to:
  /// **'By starting, you agree to these'**
  String get agreeByStarting;

  /// No description provided for @undoFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t undo. Free up some storage and try again.'**
  String get undoFailed;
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
