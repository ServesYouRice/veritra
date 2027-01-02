// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get commonCancel => 'Cancel';

  @override
  String get commonContinue => 'Continue';

  @override
  String get commonCreate => 'Create';

  @override
  String get commonRefresh => 'Refresh';

  @override
  String get commonRevoke => 'Revoke';

  @override
  String get commonUndo => 'Undo';

  @override
  String get listTimeYesterday => 'Yesterday';

  @override
  String get validationNameRequired => 'Enter a name.';

  @override
  String get validationNameTooLong => 'That name is too long.';

  @override
  String get validationNameInvalid =>
      'That name has characters that are not allowed.';

  @override
  String get validationTopicInvalid =>
      'That topic is too long or has characters that are not allowed.';

  @override
  String get validationGroupNameRequired => 'Enter a group name.';

  @override
  String get validationGroupNameTooLong => 'That group name is too long.';

  @override
  String get validationMessageTooLong =>
      'Too long to send. Shorten it or split it into several messages.';

  @override
  String get gatedAttachmentsUnavailable =>
      'Attachments need the reviewed encryption engine';

  @override
  String get confirmCancel => 'Cancel';

  @override
  String get appearanceSystem => 'System';

  @override
  String get appearanceLight => 'Light';

  @override
  String get appearanceDark => 'Dark';

  @override
  String aboutLegalese(String license, String url) {
    return 'Free software under the GNU Affero General Public License, version 3 or later ($license). Source code: $url';
  }

  @override
  String aboutTitle(String productName) {
    return 'About $productName';
  }

  @override
  String aboutVersion(String version, String license) {
    return 'Version $version · $license';
  }

  @override
  String get aboutLicenses => 'Open-source licenses';

  @override
  String get aboutLicensesDetail => 'Notices for Veritra and its components';

  @override
  String get settingsTitle => 'Settings';

  @override
  String get settingsSectionAccount => 'Account';

  @override
  String get settingsSectionDevices => 'Devices';

  @override
  String get settingsSectionSafety => 'Safety';

  @override
  String get settingsSectionYourData => 'Your data';

  @override
  String get settingsSectionNotifications => 'Notifications';

  @override
  String get settingsSectionSession => 'Session';

  @override
  String get settingsSectionRecovery => 'Recovery';

  @override
  String get settingsSectionComingSoon => 'Coming soon';

  @override
  String get settingsSectionAppearance => 'Appearance';

  @override
  String get settingsHideNotificationPreview => 'Hide message preview';

  @override
  String get settingsHideNotificationPreviewDetail =>
      'Notifications say \"New message\" and show no sender or text.';

  @override
  String get notificationNewMessage => 'New message';

  @override
  String get trayOpen => 'Open';

  @override
  String get trayQuit => 'Quit';

  @override
  String get settingsSectionPrivacy => 'Privacy';

  @override
  String get settingsSectionPrivacySafety => 'Privacy and safety';

  @override
  String get settingsReadReceiptsTitle => 'Read receipts';

  @override
  String get settingsReadReceiptsDetail =>
      'Applies to all your devices. When off, you send no read receipts and you do not see when others have read your messages. Sent and delivered ticks stay.';

  @override
  String get settingsReadReceiptsFailed =>
      'The setting could not be changed. Check your connection and try again.';

  @override
  String get settingsReadReceiptsNotSaved =>
      'This device could not save the setting. It applies for now but may reset when the app restarts.';

  @override
  String get settingsSectionAbout => 'About';

  @override
  String get settingsSectionDangerZone => 'Danger zone';

  @override
  String get settingsAccountId => 'Account ID';

  @override
  String get settingsAccountIdUnknown => 'Unknown';

  @override
  String get settingsCopyAccountId => 'Copy account ID';

  @override
  String settingsCopied(String label) {
    return '$label copied.';
  }

  @override
  String get settingsChangePassword => 'Change password';

  @override
  String get settingsChangePasswordDetail =>
      'Ends sessions on your other devices';

  @override
  String get settingsInvites => 'Invites';

  @override
  String get settingsInvitesDetail => 'Create codes so others can join';

  @override
  String get settingsLinkDevice => 'Link a new device';

  @override
  String get settingsLinkDeviceDetail =>
      'Generate a pairing code for another device';

  @override
  String get settingsDeviceListSetup => 'Approve your devices';

  @override
  String get settingsDeviceListSetupDetail =>
      'Your contacts can\'t add your devices to chats until you confirm which ones are yours.';

  @override
  String get settingsRecoveryRetype =>
      'Type your recovery key again to finish recovery';

  @override
  String get settingsRecoveryRetypeDetail =>
      'Your contacts can\'t add this device to chats until you do.';

  @override
  String get settingsRecoveryConfirm =>
      'Confirm your recovery key to keep recovery working';

  @override
  String get settingsRecoveryConfirmDetail =>
      'Your recovery key was set before approved-device lists. Type it once, or recovering your account with it will be refused.';

  @override
  String get deviceListReviewTitle => 'Which devices are yours?';

  @override
  String get deviceListReviewBody =>
      'Untick any device you don\'t recognise. The ticked ones become your approved devices; the others are signed out.';

  @override
  String get deviceListReviewConfirm => 'Approve';

  @override
  String get settingsLoadingDevices => 'Loading devices…';

  @override
  String get settingsBlockedAccounts => 'Blocked accounts';

  @override
  String get settingsBlockedNone => 'No one is blocked';

  @override
  String settingsBlockedCount(int count) {
    return '$count blocked';
  }

  @override
  String get settingsBlockedReview => 'Review and undo blocks';

  @override
  String get settingsExport => 'Export account data';

  @override
  String get settingsExportDetail =>
      'Save encrypted messages and account metadata locally';

  @override
  String get settingsExportFailed => 'Account export failed.';

  @override
  String get settingsExportSaved => 'Account export saved locally.';

  @override
  String get settingsAllowNotifications => 'Allow notifications';

  @override
  String get settingsAllowNotificationsDetail =>
      'Notifications say only that a message arrived.';

  @override
  String get settingsTurnOn => 'Turn on';

  @override
  String get settingsPushProvider => 'Delivery service';

  @override
  String get settingsPushProviderDetail =>
      'Choose an Android UnifiedPush delivery service';

  @override
  String get settingsTestPush => 'Send a test notification';

  @override
  String get settingsTestPushUnavailable =>
      'Available once this device is registered';

  @override
  String settingsTestPushRegistered(String provider) {
    return 'Registered with $provider';
  }

  @override
  String get settingsSignOut => 'Sign out';

  @override
  String get settingsSignOutThisDevice =>
      'Only this device. Your other devices stay signed in.';

  @override
  String get settingsSignOutOthers => 'Sign out other devices';

  @override
  String get settingsSignOutOthersDetail =>
      'Ends every session except this one';

  @override
  String get settingsBackup => 'Encrypted backup';

  @override
  String get settingsBackupDetail => 'Backup & recovery code';

  @override
  String get settingsRecoveryComingSoon => 'Recovery';

  @override
  String get settingsRecoveryComingSoonDetail =>
      'Encrypted backup & recovery key';

  @override
  String get settingsCallsComingSoon => 'Calls';

  @override
  String get settingsCallsComingSoonDetail => '1:1 audio/video';

  @override
  String get settingsDirectCallsTitle => 'Direct calls';

  @override
  String get settingsDirectCallsNote =>
      'Faster; the other person sees your IP.';

  @override
  String get settingsDeleteAccount => 'Delete account';

  @override
  String get settingsDeleteAccountDetail =>
      'Permanently deletes your account, its devices and its keys on the server. Messages you already sent stay in other people\'s chats, encrypted.';

  @override
  String get settingsSignedIn => 'Signed in';

  @override
  String get settingsRevokeDeviceTitle => 'Sign out device?';

  @override
  String settingsRevokeDeviceMessage(String deviceName) {
    return '\"$deviceName\" will lose access immediately.';
  }

  @override
  String settingsSignOutDeviceTitle(String deviceName) {
    return 'Sign out \"$deviceName\"?';
  }

  @override
  String get settingsSignOutDeviceButton => 'Sign out';

  @override
  String get settingsSignOutTitle => 'Sign out?';

  @override
  String get settingsSignOutMessage =>
      'This device stops receiving messages until you sign in again with your password.';

  @override
  String get settingsSignOutOthersTitle => 'Sign out other devices?';

  @override
  String get settingsSignOutOthersMessage =>
      'Every session except this one will be ended.';

  @override
  String get settingsSignOutOthersConfirm => 'Sign out others';

  @override
  String get settingsDeleteAccountTitle => 'Delete account?';

  @override
  String get settingsDeleteAccountMessage =>
      'This permanently deletes your account. You lose:\n• your sign-in, passkeys, username and profile\n• every device signed in to it\n• your memberships, uploaded files, backups and recovery key on the server\n\nMessages you already sent stay in other people\'s chats, encrypted, and some encrypted records may stay under the server\'s retention rules. This cannot be undone.';

  @override
  String get settingsDeleteAccountConfirm => 'Delete account';

  @override
  String get settingsReauthTitle => 'Confirm your password';

  @override
  String get settingsReauthField => 'Current password';

  @override
  String get settingsNewPassword => 'New password';

  @override
  String get settingsNewPasswordHelper => 'At least 12 characters.';

  @override
  String get settingsConfirmNewPassword => 'Confirm new password';

  @override
  String get settingsPasswordsMismatch => 'Passwords do not match.';

  @override
  String get settingsChangePasswordConfirm => 'Change';

  @override
  String get settingsPasswordChanged =>
      'Password changed. Your other devices were signed out.';

  @override
  String get settingsPasswordRequired => 'Enter a new password.';

  @override
  String get settingsPasswordTooShort => 'Use at least 12 characters.';

  @override
  String get settingsPasswordTooLong =>
      'That password is too long. Use a shorter one.';

  @override
  String get settingsPushDesktopTitle =>
      'Desktop notifications are not available yet';

  @override
  String get settingsPushDesktopDetail =>
      'Messages arrive while the app is running, even in the background.';

  @override
  String get settingsPushServerDisabledTitle =>
      'This server has no notification delivery service';

  @override
  String get settingsPushServerDisabledDetail =>
      'The operator has not configured push. Messages arrive while the app is open.';

  @override
  String get settingsPushRegisteringTitle => 'Setting up push';

  @override
  String get settingsPushRegisteringDetail =>
      'Waiting for this device to register.';

  @override
  String get settingsPushNoDistributorTitle => 'No push distributor registered';

  @override
  String get settingsPushNoDistributorDetail =>
      'Install a UnifiedPush distributor and pick it below, or messages will only arrive while the app is open.';

  @override
  String get settingsPushFailedTitle => 'Push registration failed';

  @override
  String get settingsPushFailedDetail =>
      'This device could not register for push. It tries again the next time the app starts.';

  @override
  String get settingsPushDeniedTitle => 'Notifications are turned off';

  @override
  String get settingsPushDeniedDetail =>
      'The app still syncs when woken, but shows nothing. Allow notifications for Veritra in the system settings.';

  @override
  String get settingsPushNotAllowedTitle => 'Notifications are not allowed yet';

  @override
  String get settingsPushNotAllowedDetail =>
      'Allow notifications below to be alerted. Until then the app syncs when woken but shows nothing.';

  @override
  String get settingsPushUnconfirmedTitle =>
      'Notifications cannot be confirmed';

  @override
  String get settingsPushUnconfirmedDetail =>
      'This device did not confirm that notifications are allowed, so none may be shown. Check the system settings for Veritra.';

  @override
  String get settingsPushActiveTitle => 'Push notifications are active';

  @override
  String get settingsPushActiveDetail =>
      'Notifications never contain message text or sender names.';

  @override
  String settingsDeviceLastSeen(String time) {
    return 'Last seen $time';
  }

  @override
  String settingsDeviceAdded(String date) {
    return 'Added $date';
  }

  @override
  String get settingsDeviceRevoked => 'Signed out';

  @override
  String get settingsDeviceCurrent => 'This device';

  @override
  String get backupReplaceTitle => 'Replace your backup?';

  @override
  String get backupReplaceMessage =>
      'The previous backup and its recovery code will stop working. Keep the new code somewhere safe.';

  @override
  String get backupReplaceConfirm => 'Replace backup';

  @override
  String get inviteRevokeTitle => 'Turn off this invite?';

  @override
  String get inviteRevokeMessage =>
      'It stops working immediately. People who already joined with it keep their accounts.';

  @override
  String get inviteTurnOff => 'Turn off';

  @override
  String get inviteCannotReshare => 'Can\'t be shared again';

  @override
  String get connectFreshInstanceTitle => 'This server is new';

  @override
  String get connectFreshInstanceMessage =>
      'No owner account exists yet — create it below.';

  @override
  String get connectFreshInstanceAction => 'Set up this server';

  @override
  String get connectRecoveryOffMessage =>
      'Account recovery is off on this server, so an account cannot be recovered after losing every device, and history backups are off. To turn them on, set PRIVATE_MESSENGER_PUBLIC_ORIGIN on the server.';

  @override
  String get connectInstanceUrl => 'Server address';

  @override
  String get connectCheckApproval => 'Check now';

  @override
  String get connectLinkInstead => 'Link this device instead';

  @override
  String get connectOtherWays => 'Other ways to connect';

  @override
  String get connectRestoreBackup => 'Restore from a backup';

  @override
  String get connectLinkCode => 'Link code';

  @override
  String get connectLinkCodeRequired =>
      'Enter the link code from your existing device.';

  @override
  String get connectLinkCodeHint => 'From Settings → Link device';

  @override
  String get connectScanQr => 'Scan QR code';

  @override
  String get connectVerificationTitle => 'Type this code on your other device';

  @override
  String get connectVerificationMessage =>
      'On the device you already use, type this code. Never send it to anyone or read it out to them.';

  @override
  String get connectInviteCode => 'Invite code';

  @override
  String get connectInviteCodeRequired => 'Enter the invite code you received.';

  @override
  String get connectInviteCodeHint => 'From an admin of this server';

  @override
  String get connectInviteLink => 'Invite link';

  @override
  String get connectInviteLinkHint => 'Paste the link you were sent';

  @override
  String get connectInviteLinkRequired => 'Paste the invite link you received.';

  @override
  String get connectInviteLinkInvalid =>
      'This is not a Veritra invite link. Check that you copied all of it.';

  @override
  String get connectInviteLinkForGroup =>
      'This link is for a group or a community. Sign in to your account first, then choose “Join with a link”.';

  @override
  String get connectInviteTypeInstead =>
      'Type the server address and code instead';

  @override
  String get connectInviteLinkInstead => 'Paste an invite link instead';

  @override
  String get connectJoinLinkDetail =>
      'Paste the invite link you were sent, or scan its QR code.';

  @override
  String get connectJoinAccountTitle => 'Choose a username and password';

  @override
  String connectJoiningServer(String server) {
    return 'Joining $server';
  }

  @override
  String get connectJoinChangeServer => 'Change';

  @override
  String get connectScanInviteTitle => 'Scan invite QR';

  @override
  String get connectUsername => 'Username';

  @override
  String get connectUsernameRequired => 'Enter a username.';

  @override
  String get connectUsernameHint => 'Your name on this server';

  @override
  String get connectUsernameInvalid => 'Use 3 to 32 letters, digits, _ or -.';

  @override
  String get connectPassword => 'Password';

  @override
  String get connectPasswordHint => 'At least 12 characters';

  @override
  String get connectHidePassword => 'Hide password';

  @override
  String get connectShowPassword => 'Show password';

  @override
  String get connectConfirmPassword => 'Confirm password';

  @override
  String get connectConfirmPasswordHint => 'Repeat your password';

  @override
  String get connectSetupToken => 'Setup code';

  @override
  String get connectSetupTokenHint => 'Required unless connecting on loopback';

  @override
  String get connectUrlRequired => 'Enter the server address.';

  @override
  String get connectUrlInvalid =>
      'Enter a full URL, e.g. https://chat.example.org';

  @override
  String get connectUrlOriginOnly =>
      'Enter only the server address, with no path, e.g. https://chat.example.org';

  @override
  String get connectUrlHttpsRequired =>
      'Veritra requires HTTPS. Use an https:// server address.';

  @override
  String get connectUrlLoopbackOnly =>
      'Use https://, or http:// only for this computer (localhost or 127.0.0.1).';

  @override
  String get connectPasswordRequired => 'Enter your password.';

  @override
  String get connectModeOwnerTitle => 'Create the owner account';

  @override
  String get connectModeSignInTitle => 'Sign in';

  @override
  String get connectModeJoinTitle => 'Join with an invite';

  @override
  String get connectModeLinkTitle => 'Link this device';

  @override
  String get connectModeOwnerDetail =>
      'First run only: create the owner account on a new self-hosted server.';

  @override
  String get connectModeSignInDetail =>
      'Sign in with your password on a device that has already been linked to your account.';

  @override
  String get connectModeJoinDetail =>
      'Registration is invite-only. Enter the invite code you received from an admin.';

  @override
  String get connectModeLinkDetail =>
      'Enter the link code generated on your existing device (Settings → Link device).';

  @override
  String get connectNotDeviceLinkQr => 'That is not a Veritra device-link QR.';

  @override
  String get connectOriginFilled =>
      'Server address filled. Check it before continuing.';

  @override
  String get connectConfirmServerTitle => 'Confirm server';

  @override
  String connectConfirmServerMessage(String origin) {
    return 'This QR code suggests $origin. The app will still check the server before using it. Continue with this HTTPS address?';
  }

  @override
  String get connectUseOrigin => 'Connect';

  @override
  String get connectSubmitOwner => 'Create owner';

  @override
  String get connectSubmitSignIn => 'Sign in';

  @override
  String get connectSubmitJoin => 'Join with invite';

  @override
  String get connectSubmitLink => 'Add this phone';

  @override
  String get connectTagline => 'Self-hosted, end-to-end encrypted messaging';

  @override
  String get connectStepBack => 'Back';

  @override
  String get welcomeHaveInvite => 'I have an invite';

  @override
  String get welcomeHaveAccount => 'I already have an account';

  @override
  String get welcomeSetUpServer => 'Create the first owner account';

  @override
  String get welcomeSetUpServerDetail =>
      'Your Veritra server must already be running.';

  @override
  String get welcomeAccountTitle => 'How do you want to sign in?';

  @override
  String get welcomeNewDeviceTitle => 'This is a new device';

  @override
  String get welcomeNewDeviceDetail => 'Add it using a device you already use.';

  @override
  String get welcomeSignedInBeforeTitle => 'I\'ve signed in here before';

  @override
  String get welcomeSignedInBeforeDetail =>
      'Sign in with your username and password.';

  @override
  String get welcomeLostDevicesTitle => 'I lost all my devices';

  @override
  String get welcomeLostDevicesDetail =>
      'Get back in with your password and recovery key.';

  @override
  String get qrScanLinkTitle => 'Scan link QR';

  @override
  String get qrToggleTorch => 'Toggle torch';

  @override
  String get qrSwitchCamera => 'Switch camera';

  @override
  String get qrPointCamera =>
      'Point the camera at the QR code on your existing device (Settings → Link a new device).';

  @override
  String get qrPointCameraInvite => 'Point the camera at the invite QR code.';

  @override
  String get qrPermissionDenied =>
      'Veritra needs the camera to scan. Allow it in Settings, or type the code instead.';

  @override
  String get qrUnsupported =>
      'This device can’t scan QR codes. Type the link code manually.';

  @override
  String get qrCameraFailed =>
      'The camera could not be started. Type the link code manually.';

  @override
  String get qrEnterManually => 'Enter code manually';

  @override
  String get qrOpenSettings => 'Open settings';

  @override
  String get qrOpenSettingsFailed =>
      'Settings could not be opened. Allow the camera for Veritra in your device\'s settings.';

  @override
  String get newConversationTitle => 'New conversation';

  @override
  String get newConversationDirect => 'Direct message';

  @override
  String get newConversationGroup => 'Group';

  @override
  String get newConversationGroupName => 'Group name';

  @override
  String get newConversationWho => 'Who do you want to message?';

  @override
  String get newConversationAddMembers => 'Add members';

  @override
  String get newConversationStartDm => 'Message';

  @override
  String get newConversationCreateGroup => 'Create group';

  @override
  String get newConversationPickPerson => 'Pick the person to message first.';

  @override
  String get newConversationAddOneMember => 'Add at least one other member.';

  @override
  String get blockedEmptyTitle => 'No blocked accounts';

  @override
  String get blockedEmptyMessage =>
      'Block someone from a direct message to stop the server delivering their messages to you.';

  @override
  String get blockedLabel => 'Blocked';

  @override
  String blockedOn(String date) {
    return 'Blocked $date';
  }

  @override
  String get blockedUnblock => 'Unblock';

  @override
  String blockedUnblocked(String label) {
    return '$label unblocked.';
  }

  @override
  String blockedUnblockFailed(String label) {
    return 'Could not unblock $label.';
  }

  @override
  String get blockedLoadFailed => 'Couldn’t load blocked accounts';

  @override
  String get commonRetry => 'Retry';

  @override
  String get accountPickerHelper =>
      'Exact username, or paste an account ID (acct_…).';

  @override
  String get accountPickerKnown => 'People you know';

  @override
  String get accountPickerNoMatch =>
      'No account found with that exact username.';

  @override
  String get searchHint => 'Search communities, channels or @username…';

  @override
  String get searchClear => 'Clear search';

  @override
  String get searchLookUpAccount => 'Look up an @username';

  @override
  String get searchIntroTitle => 'Search people and communities';

  @override
  String get searchIntroMessage =>
      'Communities and channels are found on this device as you type. To find a person, type @ and their exact username, then press Enter: only that is sent to the server. Message contents are end-to-end encrypted and never searchable on the server.';

  @override
  String get searchNoResultsTitle => 'No results';

  @override
  String get searchNoResultsMessage =>
      'Nothing matched. To find a person, type @ and their exact username. Only communities and channels whose names this device holds can be found.';

  @override
  String get searchNoOpenChannel => 'No channel you can open yet';

  @override
  String get searchTypeConversation => 'Conversation';

  @override
  String get searchTypeCommunity => 'Community';

  @override
  String get searchTypeChannel => 'Channel';

  @override
  String get searchTypeAccount => 'Account';

  @override
  String get searchHeadingCommunities => 'Communities';

  @override
  String get searchHeadingChannels => 'Channels';

  @override
  String get searchHeadingConversations => 'Conversations';

  @override
  String searchUnblockAccount(String label) {
    return 'Unblock $label';
  }

  @override
  String searchBlockAccount(String label) {
    return 'Block $label';
  }

  @override
  String searchBlocked(String label) {
    return '$label blocked.';
  }

  @override
  String get searchBlockConfirm => 'Block';

  @override
  String get searchBlockFailed => 'Could not update the block.';

  @override
  String get inviteCreateSection => 'Create an invite';

  @override
  String get inviteMaxUses => 'Max uses';

  @override
  String inviteMaxUsesOption(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '$countString';
  }

  @override
  String get inviteExpires => 'Expires';

  @override
  String durationDays(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString days',
      one: '1 day',
    );
    return '$_temp0';
  }

  @override
  String get inviteCreate => 'Create invite';

  @override
  String get inviteEmptyTitle => 'No invites yet';

  @override
  String get inviteEmptyMessage =>
      'Invite codes you create appear here. Share them over a secure channel.';

  @override
  String get inviteLoadFailed =>
      'Your invites could not be loaded. Check the connection and try again.';

  @override
  String get inviteYourInvites => 'Your invites';

  @override
  String inviteUsesPill(int uses, int maxUses) {
    final intl.NumberFormat usesNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String usesString = usesNumberFormat.format(uses);
    final intl.NumberFormat maxUsesNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String maxUsesString = maxUsesNumberFormat.format(maxUses);

    return '$usesString/$maxUsesString';
  }

  @override
  String inviteUsesSemantics(int uses, int maxUses) {
    final intl.NumberFormat usesNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String usesString = usesNumberFormat.format(uses);
    final intl.NumberFormat maxUsesNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String maxUsesString = maxUsesNumberFormat.format(maxUses);

    return '$usesString of $maxUsesString uses';
  }

  @override
  String inviteUsedOf(int uses, int maxUses) {
    final intl.NumberFormat usesNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String usesString = usesNumberFormat.format(uses);
    final intl.NumberFormat maxUsesNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String maxUsesString = maxUsesNumberFormat.format(maxUses);

    return '$usesString of $maxUsesString used';
  }

  @override
  String inviteUsedUnlimited(int uses) {
    final intl.NumberFormat usesNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String usesString = usesNumberFormat.format(uses);

    return '$usesString used';
  }

  @override
  String get inviteNeverExpires => 'Never expires';

  @override
  String inviteExpiresAt(String time) {
    return 'Expires $time';
  }

  @override
  String inviteExpiresIn(String time) {
    return 'Expires in $time';
  }

  @override
  String get inviteExpired => 'Expired';

  @override
  String get inviteActions => 'Invite actions';

  @override
  String get inviteCodeCopied => 'Invite code copied.';

  @override
  String get inviteCopyCode => 'Copy code';

  @override
  String get inviteCopyLink => 'Copy link';

  @override
  String get inviteLinkCopied => 'Invite link copied.';

  @override
  String get inviteShowQr => 'Show QR code';

  @override
  String get inviteQrTitle => 'Invite QR code';

  @override
  String get inviteQrHint =>
      'On the new phone, open Veritra, tap “I have an invite” and scan this code.';

  @override
  String get profileThisInstance => 'this server';

  @override
  String get profileTitle => 'Profile';

  @override
  String get profileYourAccount => 'Your account';

  @override
  String get profileDisplaySection => 'Display name and photo';

  @override
  String get profileDisplayNameLabel => 'Display name';

  @override
  String get profileDisplayNameHint => 'How people you chat with see you';

  @override
  String get profileDisplayHelp =>
      'Only people you share a chat with can see your name and photo. The server can\'t read them.';

  @override
  String get profileEditTile => 'Name and photo';

  @override
  String get profileEditTitle => 'Name and photo';

  @override
  String get profilePhotoChoose => 'Choose photo';

  @override
  String get profilePhotoRemove => 'Remove photo';

  @override
  String get profilePhotoUnusable =>
      'That picture can\'t be used. Try another one.';

  @override
  String get profileSave => 'Save';

  @override
  String get profileSaved => 'Saved';

  @override
  String get profileSaveConflict =>
      'This profile was changed on another device. Try again in a moment.';

  @override
  String get profileSaveInvalid => 'That name or photo can\'t be used.';

  @override
  String profileNameTooLong(int max) {
    return 'At most $max characters.';
  }

  @override
  String get profileNameInvalid =>
      'Use letters and numbers; no control or direction characters.';

  @override
  String get groupProfileTitle => 'Group name and photo';

  @override
  String get groupProfileNameLabel => 'Group name';

  @override
  String get groupProfileHelp =>
      'Members of this group can see its name and photo. The server can\'t read them.';

  @override
  String get profileBlockNote =>
      'In groups you share, they may still see your profile.';

  @override
  String get profileSectionIdentity => 'Identity';

  @override
  String get profileSectionAdvanced => 'Advanced';

  @override
  String get profileNotAvailable => 'Not available';

  @override
  String get profileCurrentDevice => 'Current device';

  @override
  String get profileInstanceRole => 'Server role';

  @override
  String get profileSectionEncryption => 'Encryption';

  @override
  String get profileEncryptionPending => 'Encryption identity pending';

  @override
  String get profileEncryptionPendingDetail =>
      'Safety-number verification and profile editing remain unavailable until the reviewed encryption engine ships.';

  @override
  String profileCopyLabel(String label) {
    return 'Copy $label';
  }

  @override
  String get navChats => 'Chats';

  @override
  String get navCommunities => 'Communities';

  @override
  String get shellNoConversationTitle => 'No conversation selected';

  @override
  String get shellNoConversationMessage =>
      'Pick a conversation from the list to read it here.';

  @override
  String get shellRestoring => 'Restoring this device…';

  @override
  String get shellResetTitle => 'Reset this device?';

  @override
  String get shellResetMessage =>
      'This device starts empty and must be linked again. Its current messages stay unreadable here; they are moved aside, not deleted, in case the key comes back.';

  @override
  String get shellResetConfirm => 'Reset';

  @override
  String get shellRecoveryTitle => 'Device recovery needed';

  @override
  String get shellRecoveryFallback =>
      'This device needs attention before it can be used.';

  @override
  String get shellRetryRestore => 'Retry restore';

  @override
  String get shellContinueToSignIn => 'Continue to sign in';

  @override
  String get shellResetDevice => 'Reset this device';

  @override
  String get communityNew => 'New community';

  @override
  String get communityJoinAction => 'Join';

  @override
  String get communityNewAction => 'New';

  @override
  String get communityEmptyTitle => 'No communities yet';

  @override
  String get communityEmptyMessage =>
      'Create a community to organize people around shared channels — private by default, encrypted everywhere.';

  @override
  String get communityOtherChannels => 'Other channels you are in';

  @override
  String get communityChannelSubtitle => 'Community channel';

  @override
  String get communityName => 'Community name';

  @override
  String communityNewChannelIn(String community) {
    return 'New channel in $community';
  }

  @override
  String get communityChannelName => 'Channel name';

  @override
  String get communityNoChannels => 'No channels yet';

  @override
  String communityChannelCount(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString channels',
      one: '1 channel',
    );
    return '$_temp0';
  }

  @override
  String get communityNewChannel => 'New channel';

  @override
  String communityActionsTooltip(String community) {
    return 'Actions for $community';
  }

  @override
  String get communityNoChannelsHint => 'Use + to create the first one.';

  @override
  String get communityPlaceholderName => 'Community';

  @override
  String get channelPlaceholderName => 'Channel';

  @override
  String get channelPrivatePlaceholderName => 'Private channel';

  @override
  String get communityInfoEditFailed => 'Could not save the info. Try again.';

  @override
  String get communityEditInfo => 'Edit community';

  @override
  String get channelEditInfo => 'Edit channel';

  @override
  String get channelTopic => 'Topic';

  @override
  String get channelEditFailed => 'Couldn\'t save the channel. Try again.';

  @override
  String get channelSave => 'Save';

  @override
  String get channelEditNotAllowed =>
      'You cannot save changes here any more, because your role or account has changed.';

  @override
  String get communityNotMember => 'You are not a member yet';

  @override
  String get backupIntro =>
      'A backup holds this device\'s keys and message history, encrypted on this device. The server stores it but cannot read it. Restoring it on a new device needs the recovery code shown when you make it.';

  @override
  String get backupSectionStatus => 'Status';

  @override
  String get backupNone => 'No backup from this device yet';

  @override
  String backupLast(String time) {
    return 'Last backup $time';
  }

  @override
  String get backupReplacesPrevious =>
      'A new backup replaces the previous one and its code.';

  @override
  String get backupMake => 'Make a backup';

  @override
  String get backupMakeNew => 'Make a new backup';

  @override
  String get backupSaveCodeTitle => 'Save your recovery code';

  @override
  String get backupSaveCodeMessage =>
      'Anyone with this code can restore your messages. Keep it somewhere safe and offline. It is shown only now, and it stops working after it is used or when you make a new backup.';

  @override
  String get commonCopy => 'Copy';

  @override
  String get backupSavedIt => 'I saved it';

  @override
  String get backupRestoreMessage =>
      'Your messages and settings come back on this device. The backup holds no sign-in, so this device then joins your account as a new device.';

  @override
  String get backupRecoveryCode => 'Recovery code';

  @override
  String get backupRestore => 'Restore';

  @override
  String get deviceLinkTitle => 'Link a device';

  @override
  String get deviceLinkIntro =>
      'Add a new phone or computer to your account in three steps. On the new device, open Veritra and choose Link this device.';

  @override
  String get deviceLinkCreate => 'Create link';

  @override
  String get deviceLinkCreateNew => 'Create new link';

  @override
  String get deviceLinkQrSemantics =>
      'QR code containing the device link. Scan it with the new device.';

  @override
  String get deviceLinkQrHint =>
      'Scan it with the Veritra app on the new device, or type the link code below.';

  @override
  String get deviceLinkStatusLabel => 'STATUS';

  @override
  String deviceLinkState(String state) {
    String _temp0 = intl.Intl.selectLogic(
      state,
      {
        'pending': 'pending',
        'claimed': 'claimed',
        'approved': 'approved',
        'expired': 'expired',
        'other': '$state',
      },
    );
    return '$_temp0';
  }

  @override
  String get deviceLinkClaimedBy => 'Claimed by';

  @override
  String get deviceLinkRefreshStatus => 'Refresh status';

  @override
  String get deviceLinkApproveDevice => 'Approve device';

  @override
  String get deviceLinkApprove => 'Approve';

  @override
  String get deviceLinkApproveHint =>
      'The new device now shows an 8-digit code. Type it here.';

  @override
  String get deviceLinkApproveWarning =>
      'Never use a code someone sent you or read out to you. Type only the code you see yourself on the new device\'s screen.';

  @override
  String get deviceLinkCodeField => 'Code from the new device';

  @override
  String get deviceLinkCompareTitle => 'Type the code from the new device';

  @override
  String get deviceLinkStepScan => 'Scan';

  @override
  String get deviceLinkStepCompare => 'Compare';

  @override
  String get deviceLinkStepDone => 'Done';

  @override
  String deviceLinkStepOf(int step, String name) {
    return 'Step $step of 3: $name';
  }

  @override
  String get deviceLinkScanTitle => 'Scan this code with the new device';

  @override
  String deviceLinkExpiresAt(String time) {
    return 'This code works until $time.';
  }

  @override
  String get deviceLinkWaitingClaim =>
      'Waiting for the new device. This screen updates by itself.';

  @override
  String get deviceLinkCannotScan => 'Cannot scan?';

  @override
  String get deviceLinkTypeCodeHint =>
      'On the new device, choose to type the link code, then enter this one:';

  @override
  String deviceLinkNewDevice(String name) {
    return 'New device: $name';
  }

  @override
  String get deviceLinkChecking =>
      'Checking the new device. If this does not change, try again.';

  @override
  String get deviceLinkDoneTitle => 'Your new device is linked';

  @override
  String get deviceLinkDoneDetail =>
      'Your chat history is copied to it, encrypted. Keep both devices online until it finishes.';

  @override
  String get deviceLinkEndedHere =>
      'This link has ended. Create a new one to link a device.';

  @override
  String get deviceLinkUnavailableHere =>
      'Linking devices is not available in this build.';

  @override
  String get deviceLinkAlreadyPending =>
      'A device link is already waiting on this device. Check it or cancel it first.';

  @override
  String get deviceLinkRecoveryInProgress =>
      'An account recovery is waiting on this device, so a device cannot be linked here until it is finished or cancelled.';

  @override
  String get deviceLinkEnded =>
      'This link was cancelled or has expired. Ask your other device for a new one.';

  @override
  String get deviceLinkApprovalInvalid =>
      'That approval could not be verified, so this device was not linked. Create a new link on your other device and try again.';

  @override
  String get deviceLinkCodeMismatch =>
      'That code does not match the one on the new device. Check it and try again.';

  @override
  String get deviceLinkRefreshFirst =>
      'Refresh the status first, then approve the device.';

  @override
  String get deviceLinkCancelWaiting => 'Cancel this link';

  @override
  String get deviceLinkWaitingApproval =>
      'Waiting for your other device to approve. This screen updates by itself.';

  @override
  String get deviceLinkWaitingCode =>
      'Waiting for your other device. The code to confirm appears here in a moment.';

  @override
  String get deviceLinkCommitmentMismatch =>
      'Your other device\'s link check did not match, so this device was not linked. Create a new link on your other device and try again.';

  @override
  String get historyCopySendWorking =>
      'Sending your history to the new device…';

  @override
  String get historyCopySendWaiting =>
      'Your history is ready. Waiting for the new device to receive it.';

  @override
  String get historyCopyReceiveWorking =>
      'Receiving your history from your other device…';

  @override
  String get historyCopyReceiveWaiting =>
      'Waiting for your other device to send your history. Keep it online.';

  @override
  String get historyCopyFailed =>
      'Copying your history did not finish. It will be tried again.';

  @override
  String get historyCopyEnded =>
      'Copying your history stopped. Link the device again to copy it.';

  @override
  String get bannerQueued => 'Messages you send stay queued on this device.';

  @override
  String get bannerReconnecting => 'Reconnecting to the server…';

  @override
  String bannerLastSynced(String time) {
    return 'Last synced $time.';
  }

  @override
  String bannerOfflineSemantics(String detail) {
    return 'Offline. $detail';
  }

  @override
  String bannerConnectingSemantics(String detail) {
    return 'Connecting to the server. $detail';
  }

  @override
  String get bannerOffline => 'Offline';

  @override
  String get bannerConnecting => 'Connecting…';

  @override
  String get bannerPaused => 'Messages paused';

  @override
  String noticesMore(int count) {
    return '$count more';
  }

  @override
  String get noticesShowFewer => 'Show fewer';

  @override
  String get bannerTryAgain => 'Try again';

  @override
  String get bannerRelink => 'Link this device again';

  @override
  String get bannerRestoreBackup => 'Restore from backup';

  @override
  String get bannerRelinkTitle => 'Link this device again?';

  @override
  String get bannerRelinkMessage =>
      'This signs this device out and deletes its messages and encryption keys. Link it again from another device afterwards. Messages that are only on this device cannot be recovered.';

  @override
  String get bannerRelinkConfirm => 'Delete and sign out';

  @override
  String get attachmentPickUnavailable =>
      'Files cannot be picked on this device.';

  @override
  String get attachmentSendTitle => 'Send this file?';

  @override
  String attachmentSendMessage(String name, String size) {
    return '$name ($size) is encrypted on this device before it is uploaded. Everyone in this conversation can open it.';
  }

  @override
  String get attachmentSend => 'Send';

  @override
  String get attachmentSendFailed => 'The file could not be sent.';

  @override
  String get attachmentDemoImagesOnly =>
      'In the demo, only images can be opened on this device.';

  @override
  String attachmentSaved(String fileName) {
    return 'Saved $fileName.';
  }

  @override
  String get attachmentDownloadFailed =>
      'The file could not be downloaded or decrypted.';

  @override
  String attachmentImageSemantics(String fileName, String size) {
    return 'Image $fileName, $size';
  }

  @override
  String attachmentFileSemantics(String fileName, String size) {
    return 'File $fileName, $size';
  }

  @override
  String get attachmentSave => 'Save';

  @override
  String get attachmentImageFailed =>
      'The image could not be downloaded or decrypted.';

  @override
  String get attachmentImageUnshowable => 'This image cannot be shown.';

  @override
  String fileSizeBytes(int size) {
    final intl.NumberFormat sizeNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String sizeString = sizeNumberFormat.format(size);

    return '$sizeString B';
  }

  @override
  String fileSizeKilobytes(int size) {
    final intl.NumberFormat sizeNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String sizeString = sizeNumberFormat.format(size);

    return '$sizeString KB';
  }

  @override
  String fileSizeMegabytes(double size) {
    final intl.NumberFormat sizeNumberFormat =
        intl.NumberFormat.decimalPatternDigits(
            locale: localeName, decimalDigits: 1);
    final String sizeString = sizeNumberFormat.format(size);

    return '$sizeString MB';
  }

  @override
  String get chatListSearch => 'Search';

  @override
  String get chatListNewChat => 'New chat';

  @override
  String get chatListEmptyTitle => 'No conversations yet';

  @override
  String get chatListEmptyMessage =>
      'Start a direct message or create a group. Everything is end-to-end encrypted.';

  @override
  String get chatListStartChat => 'Start a chat';

  @override
  String get chatListInviteSomeone => 'Invite someone';

  @override
  String get chatListArchivedEmptyTitle => 'No archived chats';

  @override
  String get chatListArchivedEmptyMessage =>
      'Chats you archive are kept here, out of your main list.';

  @override
  String get chatListUnmute => 'Unmute notifications';

  @override
  String get chatListMute => 'Mute notifications';

  @override
  String get chatListDetails => 'Conversation details';

  @override
  String get chatListMuted => 'Muted';

  @override
  String chatPreviewYou(String text) {
    return 'You: $text';
  }

  @override
  String chatPreviewFrom(String name, String text) {
    return '$name: $text';
  }

  @override
  String get chatPreviewPhoto => 'Photo';

  @override
  String get chatPreviewVoiceNote => 'Voice note';

  @override
  String get chatPreviewPoll => 'Poll';

  @override
  String chatListDisappearingAfter(String duration) {
    return 'Disappearing after $duration';
  }

  @override
  String chatListUnreadSpoken(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString unread messages',
      one: '1 unread message',
    );
    return '$_temp0';
  }

  @override
  String get navUnreadMessages => 'Unread messages';

  @override
  String chatListUnreadCount(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '$countString';
  }

  @override
  String get chatListUnreadOverflow => '99+';

  @override
  String get conversationGroupChat => 'Group chat';

  @override
  String get conversationPrivateGroup => 'Private group';

  @override
  String get conversationEncrypted => 'Encrypted';

  @override
  String conversationDisappearing(String duration) {
    return 'Disappearing ($duration)';
  }

  @override
  String durationHours(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString hours',
      one: '1 hour',
    );
    return '$_temp0';
  }

  @override
  String durationMinutes(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString minutes',
      one: '1 minute',
    );
    return '$_temp0';
  }

  @override
  String durationSeconds(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString seconds',
      one: '1 second',
    );
    return '$_temp0';
  }

  @override
  String durationChipDays(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '${countString}d';
  }

  @override
  String durationChipHours(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '${countString}h';
  }

  @override
  String durationChipMinutes(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '${countString}m';
  }

  @override
  String get safetyMarkTitle => 'Mark as verified?';

  @override
  String get safetyMarkMessage =>
      'Only do this after comparing the number with the other person in person or over a call you trust. Both of you must see exactly the same sixty digits.';

  @override
  String get safetyTheyMatch => 'They match';

  @override
  String get safetySaveFailed =>
      'The verification could not be saved. Try again.';

  @override
  String get safetyScanTitle => 'Scan safety code';

  @override
  String get safetyReadFailed =>
      'The safety number could not be read. Try again.';

  @override
  String get safetyMismatchTitle => 'Codes do not match';

  @override
  String get safetyMismatchMessage =>
      'This is not the same safety code. Make sure you scanned the code for this conversation and that both devices have received the latest messages, then try again. If it still does not match, do not treat this conversation as verified.';

  @override
  String get commonOk => 'OK';

  @override
  String get safetyCodesMatch => 'The codes match.';

  @override
  String get safetyCodesMatchVerified => 'The codes match. Marked as verified.';

  @override
  String get safetyTitle => 'Safety number';

  @override
  String get safetyGroupIntro =>
      'Compare this number with the other members to be sure nobody else can read this chat.';

  @override
  String safetyPeerIntro(String peer) {
    return 'Compare this number with $peer to be sure nobody else can read your chat.';
  }

  @override
  String get safetyUnavailable => 'Safety number unavailable';

  @override
  String get safetyUnavailableDetail =>
      'This device has not joined the encrypted group yet, or its group state could not be read.';

  @override
  String safetyDigitsSemantics(String groups) {
    return 'Safety number, twelve groups of five: $groups';
  }

  @override
  String get safetyQrSemantics =>
      'QR code of this safety number. The other person can scan it to compare.';

  @override
  String get safetyVerifiedDetail => 'You verified this number.';

  @override
  String get safetyChangedDetail =>
      'A device in this conversation was added, removed or replaced since you verified. Compare the new number again.';

  @override
  String get safetyChangedWhileComparing =>
      'The safety number changed while you were comparing it, so nothing was saved. Compare the new number again.';

  @override
  String get safetyUnverifiedDetail => 'Not verified yet.';

  @override
  String get safetyVerified => 'Verified';

  @override
  String get safetyChanged => 'Changed';

  @override
  String get safetyUnverified => 'Not verified';

  @override
  String get safetyScanTheirCode => 'Scan their code';

  @override
  String get safetyMarkVerified => 'Mark as verified';

  @override
  String get safetyHowTitle => 'How are you comparing?';

  @override
  String get safetyTogether => 'We are together';

  @override
  String get safetyTogetherDetail => 'Scan each other\'s code.';

  @override
  String get safetyOnCall => 'We are on a call';

  @override
  String get safetyOnCallDetail => 'Read the number aloud to each other.';

  @override
  String get safetyTogetherSteps =>
      'Let them scan this code with their phone, then scan theirs.';

  @override
  String get safetyTogetherNoCamera =>
      'Let them scan this code with their phone, or compare the numbers below.';

  @override
  String get safetyCompareByEye =>
      'Or compare the numbers group by group. Every group must be the same:';

  @override
  String get safetyCallSteps =>
      'Take turns reading the groups aloud, row by row. Every group must be the same. Only then mark the number as verified.';

  @override
  String get safetyOtherWay => 'Compare another way';

  @override
  String get detailsNotFound => 'Conversation not found.';

  @override
  String get detailsConversationIdLabel => 'CONVERSATION ID';

  @override
  String get detailsCopyId => 'Copy ID';

  @override
  String get detailsConversationId => 'Conversation ID';

  @override
  String get detailsCreatedLabel => 'CREATED';

  @override
  String get detailsMuteDetail =>
      'Stops push for this conversation. Messages still arrive and still count as unread.';

  @override
  String get detailsActionMute => 'Mute';

  @override
  String get detailsActionUnmute => 'Unmute';

  @override
  String get detailsActionCall => 'Call';

  @override
  String get detailsSectionMembers => 'Members';

  @override
  String get communityTabInvites => 'Invites';

  @override
  String get communityTabRequests => 'Requests';

  @override
  String get detailsSectionAdvanced => 'Advanced';

  @override
  String get detailsLoadingMembers => 'Loading members…';

  @override
  String get detailsMembersUnavailable => 'Member list unavailable';

  @override
  String get detailsMembersUnavailableDetail =>
      'The server did not return the roster for this conversation.';

  @override
  String get detailsAddMember => 'Add member';

  @override
  String get detailsAddMemberDetail => 'Look up an account by username';

  @override
  String get detailsAddMemberNoPermission => 'Moderator permission required';

  @override
  String get detailsMembershipNote =>
      'This is the server\'s membership record. Encrypted delivery follows a separate group update, so a change here is not by itself proof of who can decrypt new messages.';

  @override
  String get detailsSafetyDetail =>
      'Compare it with the other members to check that no one is intercepting this conversation.';

  @override
  String get detailsLeaveDm => 'Leave this conversation';

  @override
  String get detailsLeave => 'Leave conversation';

  @override
  String get detailsLeaveDetail =>
      'You stop receiving new messages. Messages already on other members\' devices are not deleted.';

  @override
  String get detailsSectionDisappearing => 'Disappearing messages';

  @override
  String get detailsDisappearingNote =>
      'When set, messages sent from then on are deleted from the server after this time window. Existing messages keep the timer they were sent with.';

  @override
  String get detailsRetentionLocked =>
      'Only an owner, admin or moderator of this chat can change this.';

  @override
  String get detailsRetentionLockedDm =>
      'Only the person who started this chat can change this.';

  @override
  String get detailsRetentionOff => 'Off';

  @override
  String detailsRemoveTitle(String label) {
    return 'Remove $label?';
  }

  @override
  String get detailsRemoveMessage =>
      'They stop receiving new messages in this conversation. Messages they already received stay on their device, and encrypted delivery only changes once the group update is committed.';

  @override
  String get detailsRemoveConfirm => 'Remove';

  @override
  String detailsRemoved(String label) {
    return '$label removed from the conversation.';
  }

  @override
  String detailsRemoveFailed(String label) {
    return 'Could not remove $label.';
  }

  @override
  String get detailsLeaveTitle => 'Leave conversation?';

  @override
  String get detailsLeaveMessage =>
      'You stop receiving new messages and the conversation is removed from this device. Messages other members already received are not deleted.';

  @override
  String get detailsLeaveConfirm => 'Leave';

  @override
  String get detailsRetentionOffMessage =>
      'New messages will no longer disappear. Messages that already have a timer keep it.';

  @override
  String detailsRetentionOnMessage(String duration) {
    return 'Messages sent from now on will be deleted from the server $duration after they are sent. Existing messages are not affected.';
  }

  @override
  String get detailsRetentionOffTitle => 'Turn off disappearing messages?';

  @override
  String detailsRetentionOnTitle(String duration) {
    return 'Disappear after $duration?';
  }

  @override
  String get detailsApply => 'Apply';

  @override
  String get detailsAdd => 'Add';

  @override
  String detailsMemberAdded(String label) {
    return 'Added $label to the conversation. Encrypted delivery starts once the group update is committed.';
  }

  @override
  String get roleOwner => 'Owner';

  @override
  String get roleAdmin => 'Admin';

  @override
  String get roleModerator => 'Moderator';

  @override
  String get roleMember => 'Member';

  @override
  String get memberServiceLabel => 'Service';

  @override
  String senderServiceLabel(String name) {
    return '$name (service)';
  }

  @override
  String get detailsYou => 'You';

  @override
  String detailsJoined(String date) {
    return 'Joined $date';
  }

  @override
  String detailsRemoveMember(String label) {
    return 'Remove $label';
  }

  @override
  String get detailsBlockedDetail =>
      'Their messages are hidden from this account until you unblock them.';

  @override
  String get detailsBlockDetail =>
      'The server stops delivering their messages to your account. They are not told, and messages already on your devices stay.';

  @override
  String get chatStatusMuted => 'Muted';

  @override
  String get chatNoConversationMessage =>
      'Pick a conversation from the chat list.';

  @override
  String get chatEmptyTitle => 'No messages yet';

  @override
  String get chatEmptyMessageDm => 'Only you two can read this.';

  @override
  String get chatEmptyMessageGroup => 'Only the members can read this.';

  @override
  String get chatNoticeEncryptedDm =>
      'Messages here are end-to-end encrypted. Only you two can read them.';

  @override
  String get chatNoticeEncryptedGroup =>
      'Messages here are end-to-end encrypted. Only the members can read them.';

  @override
  String get chatJumpToLatest => 'Jump to latest';

  @override
  String chatReact(String reaction) {
    return 'React $reaction';
  }

  @override
  String get chatReply => 'Reply';

  @override
  String get chatCopyText => 'Copy text';

  @override
  String get chatSelectText => 'Select text';

  @override
  String get chatEdit => 'Edit';

  @override
  String get chatDeleteForEveryone => 'Delete for everyone';

  @override
  String get chatDeleteTitle => 'Delete for everyone?';

  @override
  String get chatDeleteMessage =>
      'Members\' devices remove the text. The server never had it.';

  @override
  String get chatDelete => 'Delete';

  @override
  String get chatEditEmpty =>
      'Enter the new text, or delete the message instead.';

  @override
  String get chatEditTitle => 'Edit message';

  @override
  String get chatLoadFailed => 'Couldn’t load messages';

  @override
  String get chatReplyEarlier => 'Reply to an earlier message';

  @override
  String get chatReplyDeleted => 'Reply to a deleted message';

  @override
  String get chatLoadOlder => 'Load older messages';

  @override
  String get chatPendingSendingSemantics => 'Encrypted message sending';

  @override
  String get chatPendingTerminalSemantics =>
      'Encrypted message failed permanently. Copy or discard available.';

  @override
  String get chatPendingFailedSemantics =>
      'Encrypted message failed to send. Retry available.';

  @override
  String get chatPendingSending => 'Sending encrypted message';

  @override
  String get chatPendingTerminal => 'Message needs attention';

  @override
  String get chatPendingNotSentRetry => 'Not sent · Retry';

  @override
  String get chatDiscard => 'Discard';

  @override
  String get chatSenderYou => 'you';

  @override
  String get chatAttachmentUnopenable => 'This attachment cannot be opened.';

  @override
  String get chatMessageActions => 'Message actions';

  @override
  String chatDeletedSemantics(String sender) {
    return 'Deleted message from $sender';
  }

  @override
  String chatUnverifiedSemantics(String time) {
    return 'Message with an unverified sender, $time';
  }

  @override
  String chatMessageSemantics(String sender, String time, String text) {
    return 'Message from $sender, $time: $text';
  }

  @override
  String chatAttachmentSemantics(String sender, String time) {
    return 'Attachment from $sender, $time';
  }

  @override
  String chatEncryptedSemantics(String sender, String time) {
    return 'Encrypted message from $sender, $time';
  }

  @override
  String get chatMessageDeleted => 'Message deleted';

  @override
  String get chatSenderUnverified =>
      'Sender could not be verified. Message hidden.';

  @override
  String get chatMessageUnsupported =>
      'This message needs a newer version of Veritra';

  @override
  String get chatMessageInvalid => 'A message could not be read';

  @override
  String get chatMessageUndecryptable => 'Couldn\'t unlock this message';

  @override
  String get chatMessageUnapprovedDevice =>
      'A message from a device that isn\'t approved was hidden.';

  @override
  String get chatHiddenWhatHappened => 'What happened?';

  @override
  String get chatHiddenWhatHappenedDetail =>
      'We couldn\'t confirm that this message came from one of the sender\'s approved devices, so it stays hidden and can\'t be shown. Compare safety numbers with them to check their devices.';

  @override
  String get chatKeyRenewalNoAdmin =>
      'No admin or moderator in this channel can renew its key; ask one to join.';

  @override
  String chatSentFromRemovedDevice(String name) {
    return 'Sent from a device $name removed';
  }

  @override
  String get chatSentFromOwnRemovedDevice => 'Sent from a device you removed';

  @override
  String chatReactionFromRemovedDevice(String reaction) {
    return '$reaction sent from a removed device';
  }

  @override
  String chatReactionFromFormerMember(String reaction) {
    return '$reaction from a former member';
  }

  @override
  String chatDevicesNotJoined(String name) {
    return 'Some of $name\'s devices haven\'t joined yet.';
  }

  @override
  String get chatHoldNotSetUp =>
      'This chat isn\'t ready on this device yet, so nothing can be sent.';

  @override
  String get chatHoldFinishSetUp => 'Finish setting up';

  @override
  String get chatHoldElsewhere =>
      'This chat was set up on another device and isn\'t ready here yet. Until it is, nothing can be sent from this device.';

  @override
  String chatHoldChecking(String name) {
    return 'Checking $name\'s devices. Sending in this chat is paused until they\'re checked.';
  }

  @override
  String chatHoldWaiting(String name) {
    return 'Waiting for $name to open the app and approve their devices. Sending in this chat is paused.';
  }

  @override
  String chatHoldJoining(String name) {
    return '$name\'s devices haven\'t joined this chat yet. Sending in this chat is paused until one does.';
  }

  @override
  String chatHoldBehind(String name) {
    return 'The server has an older list of $name\'s devices than this app has seen, usually after a server restore. Sending in this chat is paused until the list catches up.';
  }

  @override
  String chatHoldRemoved(String name) {
    return 'A device $name removed is still in this chat. Sending is paused until it leaves.';
  }

  @override
  String get chatHoldOwnRemoved =>
      'A device you removed is still in this chat. Sending is paused until it leaves.';

  @override
  String chatHoldUnapproved(String name) {
    return 'A device that isn\'t on $name\'s approved list is in this chat. Sending is paused until it\'s approved or leaves.';
  }

  @override
  String get chatHoldOwnUnapproved =>
      'A device you didn\'t approve was added to this chat. Sending is paused. Check your devices in Settings.';

  @override
  String chatHoldConflict(String name) {
    return '$name\'s device list changed in a way that can\'t be verified. Sending in this chat is paused.';
  }

  @override
  String get chatHoldOwnConflict =>
      'Your device list changed in a way that can\'t be verified. Sending in this chat is paused.';

  @override
  String chatHoldOutsider(String name) {
    return '$name is also in this chat, which should only have you and one other person. Sending stays paused while they are in it.';
  }

  @override
  String get chatHoldCheckAgain => 'Check again';

  @override
  String get chatHoldCompare => 'Compare safety numbers';

  @override
  String get chatHoldTrust => 'Trust current list';

  @override
  String chatHoldTrustTitle(String name) {
    return 'Trust $name\'s current device list?';
  }

  @override
  String chatHoldTrustBody(String name) {
    return 'One of $name\'s devices, or their recovery key, signed two different versions of their device list. Ask $name to check their devices and remove any they don\'t recognise. Matching safety numbers show that you both see the same devices in this chat, but not which version is real. Trust the list only after $name confirms the devices in this chat are theirs.';
  }

  @override
  String chatHoldTrustBodyAbsent(String name) {
    return 'One of $name\'s devices, or their recovery key, signed two different versions of their device list, and the app can\'t tell which one is real. Ask $name to check their devices and remove any they don\'t recognise. Trust the list only after $name confirms the devices on it are theirs.';
  }

  @override
  String chatHoldTrustNewDevices(String name, int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return 'Devices that weren\'t on $name\'s list before it changed: $countString. Trusting the list approves them, and they can be added to your chats.';
  }

  @override
  String chatHoldTrustRecoveryKey(String name) {
    return 'This version also changes $name\'s recovery key. Whoever holds that key can replace all of $name\'s devices.';
  }

  @override
  String get chatHoldTrustConfirm => 'Trust list';

  @override
  String get chatHoldTrustRefused =>
      'The list the server shows now isn\'t one of the two signed versions, so nothing changed. Try again later.';

  @override
  String chatHoldTrusted(String name) {
    return '$name\'s current device list is trusted now.';
  }

  @override
  String get chatMessageWelcomeUnavailable =>
      'Couldn\'t join this chat. Ask a member to add you again.';

  @override
  String chatReactionCount(String reaction, int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '$reaction $countString';
  }

  @override
  String get chatEdited => 'edited';

  @override
  String get chatTickSent => 'Sent';

  @override
  String get chatTickDelivered => 'Delivered';

  @override
  String get chatTickRead => 'Read';

  @override
  String chatTypingOne(String name) {
    return '$name is typing…';
  }

  @override
  String chatTypingTwo(String first, String second) {
    return '$first and $second are typing…';
  }

  @override
  String get chatTypingMany => 'Several people are typing…';

  @override
  String chatReplyingTo(String preview) {
    return 'Replying to: $preview';
  }

  @override
  String get chatCancelReply => 'Cancel reply';

  @override
  String get chatChannelChanged =>
      'This channel changed. Check it and send again.';

  @override
  String chatPostingIn(String channel, String community) {
    return 'Posting in #$channel · $community';
  }

  @override
  String chatUnsentDraft(String preview) {
    return 'Unsent text from before: $preview';
  }

  @override
  String get chatUnsentDraftUse => 'Use here';

  @override
  String get chatSendingFile => 'Sending file';

  @override
  String get chatAttachFile => 'Attach a file';

  @override
  String get chatAddTooltip => 'Add a file or poll';

  @override
  String get chatComposerHint => 'Message';

  @override
  String get chatPostingRestricted => 'Only admins can post';

  @override
  String chatComposerCounter(int length, int max) {
    final intl.NumberFormat lengthNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String lengthString = lengthNumberFormat.format(length);
    final intl.NumberFormat maxNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String maxString = maxNumberFormat.format(max);

    return '$lengthString / $maxString';
  }

  @override
  String get chatPausedNotice =>
      'Sending is paused here: an encryption update for this conversation could not be sent. Try it again, or discard it. Other conversations still work.';

  @override
  String get chatPausedDiscard => 'Discard update';

  @override
  String get chatPausedNoticeRetryOnly =>
      'Sending is paused here: an encryption update for this conversation could not be sent. Try it again. Other conversations still work.';

  @override
  String get chatPausedDiscardRefused =>
      'This encryption update cannot be discarded. Try it again, or leave the conversation.';

  @override
  String get chatPausedRoleChangeNotMade =>
      'The update was discarded, so the role change was not made. Make it again if you still want it.';

  @override
  String get chatSyncPausedNotice =>
      'Messages in this conversation are paused: an encryption update could not be applied. Nothing was skipped, and other conversations keep working.';

  @override
  String get chatSyncHeldNotice =>
      'Messages in this conversation are waiting: a membership or role change needs a confirmation this device does not have yet. It is checked again automatically. Nothing was skipped, and other conversations keep working.';

  @override
  String get chatRemovalHoldNotice =>
      'Your message waits until the removed member\'s encryption update finishes, then sends.';

  @override
  String get chatNoPeerReadOnly =>
      'No one else in this conversation can add this device back, so its history is read-only here. Start a new conversation to send messages.';

  @override
  String get chatWaitingForReadd =>
      'You were added to this conversation again, but this device is not in its encryption group yet. It cannot read or send new messages here until another member\'s app adds it. That happens by itself once one of them is online.';

  @override
  String get chatWaitingForReaddHeld =>
      'Your message waits until then and is sent after that, as long as the app keeps running; otherwise it stays in the text field. It goes to everyone who is in the chat at that time, and members may have changed by then.';

  @override
  String get chatNoPeerCheckFailed =>
      'Can\'t check this conversation\'s members right now. Try again in a moment.';

  @override
  String get chatAttachment => 'Attachment';

  @override
  String chatAttachmentOne(String name) {
    return 'Attachment: $name';
  }

  @override
  String chatAttachmentMany(String name, int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return 'Attachments: $name and $countString more';
  }

  @override
  String get demoBannerLabel => 'Demo build · unreviewed encryption';

  @override
  String demoBannerNotice(String label) {
    return '$label. Not for real conversations.';
  }

  @override
  String dateTimeJoined(String date, String time) {
    return '$date · $time';
  }

  @override
  String get backupErrorNetwork =>
      'The server could not be reached. Try again; the restore continues where it stopped.';

  @override
  String get backupErrorNotFound =>
      'This recovery code is unknown, expired or already used.';

  @override
  String get backupErrorBusy =>
      'This backup is being downloaded elsewhere. Try again in a few minutes.';

  @override
  String get backupErrorWrongKey =>
      'This recovery code does not open the backup.';

  @override
  String get backupErrorCorrupt =>
      'The backup is damaged and cannot be restored.';

  @override
  String get backupErrorDeviceNotEmpty =>
      'This device already has an account. Sign out and reset it before restoring a backup.';

  @override
  String get backupErrorTooLarge =>
      'The backup is larger than this app supports.';

  @override
  String get backupErrorStorage => 'This device could not store the backup.';

  @override
  String get backupRestoredLinkToFinish =>
      'Your messages and settings are restored on this device. To finish, link this device from another device that is signed in to your account. If you lost every device, use “Lost all your devices?” with your password and recovery key.';

  @override
  String get syncErrorCursorExpired =>
      'This device was away longer than the server keeps updates. Restore a backup or link this device again.';

  @override
  String get syncErrorControlMissing =>
      'An encryption update for a conversation is missing or damaged. Messages are paused so none are skipped.';

  @override
  String get syncErrorMlsState =>
      'This device could not update its encryption state. Messages are paused so none are skipped.';

  @override
  String get syncErrorUndecryptable =>
      'A message could not be read on this device. Messages are paused so none are skipped.';

  @override
  String get syncErrorUnsupportedEvent =>
      'The server sent an update this app version does not know. Update the app, then try again.';

  @override
  String get syncErrorCryptoUnavailable =>
      'Encryption is unavailable in this build, so encrypted updates cannot be applied.';

  @override
  String get syncErrorStopped => 'Sync stopped. Try again.';

  @override
  String get syncErrorLocalStorage =>
      'This device could not read or write its local storage. Messages are paused so none are skipped. Free up space or restart the app, then try again.';

  @override
  String get syncErrorRecordLimit =>
      'A conversation has grown too large for this device to store its encryption data. Messages are paused so none are skipped. Leave that conversation to continue.';

  @override
  String get syncErrorRecordLimitDevice =>
      'This device\'s encryption data has grown too large to store. Messages are paused so none are skipped. Link this device again to continue.';

  @override
  String syncErrorRecordLimitNamed(String title) {
    return '\"$title\" has grown too large for this device to store its encryption data. Messages are paused so none are skipped. Leave that conversation to continue.';
  }

  @override
  String bannerLeaveNamed(String title) {
    return 'Leave \"$title\"';
  }

  @override
  String bannerLeaveNamedTitle(String title) {
    return 'Leave \"$title\"?';
  }

  @override
  String get syncErrorStorageBusy =>
      'This device\'s storage is busy or full. Sync will try again shortly.';

  @override
  String get apiErrorSessionInvalid =>
      'Your session is no longer valid. Sign in again.';

  @override
  String get apiErrorInvalidCredentials =>
      'Sign-in failed. Check your username and password.';

  @override
  String get apiErrorRecentAuth =>
      'Confirm your password before this sensitive action.';

  @override
  String get apiErrorDeviceNotLinked =>
      'This device must be linked before password sign-in.';

  @override
  String get apiErrorForbidden => 'You do not have permission to do that.';

  @override
  String get apiErrorNotFound =>
      'That item was not found. It may have been removed.';

  @override
  String get apiErrorAlreadySetup =>
      'This server already has an owner. Sign in or join with an invite instead.';

  @override
  String get apiErrorLastOwner =>
      'Transfer ownership before disabling the last owner account.';

  @override
  String get apiErrorWeakPassword => 'Password must be 12–72 characters.';

  @override
  String get apiErrorInvalidInvite =>
      'That invite code is not valid, has expired, or has already been used up.';

  @override
  String get apiErrorInvalidDeviceLink =>
      'That link code is not valid or has expired. Generate a new one on your linked device.';

  @override
  String get apiErrorTranscriptMismatch =>
      'The locally verified device credentials changed. Generate a new link and compare both devices again.';

  @override
  String get apiErrorInvalidDeviceName => 'That device name is not valid.';

  @override
  String get apiErrorInvalidName => 'That name is not valid.';

  @override
  String get apiErrorInvalidMaxUses => 'The invite use limit is not valid.';

  @override
  String get apiErrorInvalidExpiry => 'That expiry time is not valid.';

  @override
  String get apiErrorInvalidConversationKind =>
      'The server rejected this conversation type.';

  @override
  String get apiErrorInvalidRetention =>
      'That disappearing-message duration is not supported.';

  @override
  String get apiErrorInvalidRole => 'That member role is not valid.';

  @override
  String get apiErrorAccountRequired => 'Choose an account to add.';

  @override
  String get apiErrorUploadTooLarge => 'That file is too large to upload.';

  @override
  String get apiErrorKeyPackageRefused =>
      'The server refused this build’s encryption keys. A client with production encryption support is required.';

  @override
  String get apiErrorStorage =>
      'The server had a storage problem. Try again shortly.';

  @override
  String get apiErrorStorageFull =>
      'The server is out of storage for this account. Delete older attachments or ask the administrator for more space.';

  @override
  String get apiErrorBlobIntegrity =>
      'The encrypted attachment could not be verified. Discard it and try again.';

  @override
  String get apiErrorSetupToken =>
      'The setup code is missing or wrong. Use the one the server printed when it started (the demo keeps it in data/demo/setup-token).';

  @override
  String get apiErrorDraining => 'The server is restarting. Try again shortly.';

  @override
  String get apiErrorIdempotencyConflict =>
      'This message was already submitted with different data. Discard it and compose a new message.';

  @override
  String get apiErrorMessageExpired => 'That message has expired.';

  @override
  String get apiErrorRecoveryInProgress =>
      'Another restore is already downloading this backup. Try again shortly.';

  @override
  String get apiErrorWriteRateLimited =>
      'You are sending a lot right now. Wait a minute and try again.';

  @override
  String get apiErrorServerStorageLow =>
      'The server is almost out of space, so new messages and uploads are paused. Ask the administrator to free some up.';

  @override
  String get apiErrorDeviceLimit =>
      'This account already has the most devices allowed. Remove one in Settings first.';

  @override
  String get apiErrorDeviceLinkLimit =>
      'Too many device links are waiting. Finish or cancel one first.';

  @override
  String get apiErrorConversationLimit =>
      'You have reached the most conversations allowed on this server. Leave or delete one first.';

  @override
  String get apiErrorConversationMemberLimit => 'This conversation is full.';

  @override
  String get apiErrorChannelLimit =>
      'This community already has the most channels it can hold (128).';

  @override
  String get apiErrorConflict =>
      'This changed on the server in the meantime. Refresh and try again.';

  @override
  String get apiErrorRateLimited =>
      'Too many attempts. Wait a moment and try again.';

  @override
  String get apiErrorEncryption =>
      'The server rejected the encrypted data from this build.';

  @override
  String get apiErrorServer => 'The server had a problem. Try again shortly.';

  @override
  String get apiErrorInvalidRequest =>
      'The server rejected the request. Check your input and try again.';

  @override
  String get errorUnexpectedResponse =>
      'The server returned an unexpected response.';

  @override
  String get errorConversationPaused =>
      'Sending is paused in this conversation.';

  @override
  String get errorConversationApprovalHeld =>
      'Sending in this chat is paused because of someone\'s devices. The notice in the chat says whose and why.';

  @override
  String get errorDirectChatPerson =>
      'This app couldn\'t confirm that this chat is with the person it was shown with, so nothing was sent. Go back to your chats, check the name and open it again.';

  @override
  String get errorDirectChatNotKnown =>
      'This device can\'t tell yet who this chat is with, so nothing was sent. Try again later.';

  @override
  String errorDirectChatSomeoneElse(String name) {
    return 'The server answered with a chat that isn\'t with $name, so it wasn\'t opened. Nothing was changed or sent.';
  }

  @override
  String errorDirectChatUnsure(String name) {
    return 'This device can\'t tell yet whether that chat is with $name, so it wasn\'t opened. Try again later.';
  }

  @override
  String get errorDeviceListNotApproved =>
      'That device isn\'t on its owner\'s approved list yet. It will be added once it is.';

  @override
  String errorDeviceListsUnchecked(String name) {
    return 'Couldn\'t check $name\'s devices. Check your connection and try again.';
  }

  @override
  String errorDeviceListBehind(String name) {
    return 'Can\'t add $name yet. The server has an older list of their devices than this app has seen, usually after a server restore. Try again later.';
  }

  @override
  String get errorOwnDeviceListBehind =>
      'Your devices can\'t be changed right now. This server has an older list of them, usually after a server restore. Check your connection and try again later. If a device is lost, change your password and remove the passkeys it could use. That signs out your other devices, and the lost one can\'t sign in again.';

  @override
  String get errorOwnDeviceListUnsettled =>
      'Your list of devices was just being checked. Try again.';

  @override
  String get errorDeviceListConflict =>
      'Your account\'s approved-device list changed in a way that can\'t be verified. Compare safety numbers with a contact before changing devices.';

  @override
  String get errorOutboxFull =>
      'Your encrypted message queue is full. Send or discard a pending message before composing another.';

  @override
  String get errorCryptoStateFormatUnsupported =>
      'This device\'s encrypted data was saved in a format this version of the app cannot read. Link this device again to keep messaging.';

  @override
  String get errorConversationTooLarge =>
      'This conversation has grown too large for this device to store its encryption data. Nothing was changed. You can leave the conversation to keep the others working.';

  @override
  String get errorCryptoRecordLimit =>
      'This device\'s encryption data has grown too large to store. Nothing was changed. Link this device again to keep messaging.';

  @override
  String get errorConversationPausedDetail =>
      'Sending is paused in this conversation because the server rejected an encryption update. Other conversations still work.';

  @override
  String get errorEncryptionUnavailable =>
      'This build does not include the production encryption engine yet, so this action is unavailable.';

  @override
  String get errorActionUnavailable =>
      'This action is unavailable in this build.';

  @override
  String get errorGeneric => 'Something went wrong. Please try again.';

  @override
  String get errorTimeout => 'The server took too long to respond. Try again.';

  @override
  String get errorUnreachable =>
      'Could not reach the server. Check the server address and your connection.';

  @override
  String get probeChecking => 'Checking the server…';

  @override
  String get probeReached => 'Veritra server reached.';

  @override
  String probeConnectedTo(String name) {
    return 'Connected to $name.';
  }

  @override
  String get probeInvalidOrigin =>
      'Enter an HTTPS server address, for example https://chat.example.org.';

  @override
  String get probeInsecure =>
      'Veritra requires HTTPS. Put a self-hosted server behind TLS with a trusted certificate or Caddy.';

  @override
  String get probeDnsFailure =>
      'That address could not be found. Check the hostname and try again.';

  @override
  String get probeTlsFailure =>
      'The server certificate was not accepted. Use a trusted certificate or configure Caddy TLS.';

  @override
  String get probeTimedOut =>
      'The server took too long to respond. Check the address and connection.';

  @override
  String get probeNotVeritra =>
      'That address does not look like a Veritra server.';

  @override
  String get probeUnavailable =>
      'Could not reach the server. Check the address and your connection.';

  @override
  String get outboxSendFailed =>
      'This encrypted message could not be sent. Copy it or discard it.';

  @override
  String get outboxSealedRefused =>
      'Couldn’t send hidden: the server would not take this message without your name. Send it normally, and the server will see it is from you, or discard it.';

  @override
  String get chatSendNormally => 'Send normally';

  @override
  String get outboxSealedResendHeld =>
      'This chat is updating its encryption. Try again in a moment.';

  @override
  String get outboxSealedResendUnavailable =>
      'This message can no longer be sent normally. Copy it or discard it.';

  @override
  String get recoveryRestoreFailed =>
      'This device could not restore its encrypted session. Retry or continue to sign in without clearing local data.';

  @override
  String get recoveryProfileLocked =>
      'This profile is already open in another Veritra window. Close that window, then retry.';

  @override
  String get recoveryKeyUnavailable =>
      'This device could not read its secure storage. Unlock the device and retry. Your messages are kept.';

  @override
  String get recoveryKeyMissing =>
      'The key that protects this device\'s messages is missing or does not match. Nothing has been deleted. You can retry, or reset this device and link it again.';

  @override
  String get recoveryResetFailed =>
      'The reset did not finish. Nothing was deleted. Retry.';

  @override
  String get recoveryUpgradeFailed =>
      'This device could not update its message storage for this version of Veritra, for example because the device is full. Nothing has been changed or deleted. Free up some space, then retry.';

  @override
  String get recoveryUpgradeStillFull =>
      'This device still could not update its message storage. Nothing has been changed or deleted. Free up more space and retry, or reset this device and link it again.';

  @override
  String get recoveryUpgradeError =>
      'This device could not update its message storage for this version of Veritra. Nothing has been changed or deleted. Retry. If it keeps failing, you can reset this device and link it again.';

  @override
  String get recoveryStorageDamaged =>
      'This device\'s message storage is damaged and cannot be read, so sync has stopped. Nothing has been deleted. Retry, or reset this device and link it again.';

  @override
  String get recoverySqliteFeatureMissing =>
      'This build of Veritra cannot open its message storage: the database engine lacks encryption or search support. Your data has not been changed or deleted. Install a Veritra build that supports them.';

  @override
  String get errorPasswordLoginNeedsLink =>
      'New phone? Add it using a device you already use.';

  @override
  String get attachmentSendFailedState => 'The attachment could not be sent.';

  @override
  String get errorRelinkRequired => 'This device must be linked again.';

  @override
  String get recoveryKeyStepMovedBack =>
      'You went back to the restore step, so this recovery key was not saved. Finish or skip the restore, then set a key.';

  @override
  String get pushTestSent =>
      'Test sent. A notification should arrive within a minute.';

  @override
  String get pushTestGone =>
      'The delivery service no longer accepts this device. Registering again.';

  @override
  String get pushTestRejected =>
      'The delivery service did not accept the test. Try again later.';

  @override
  String get pushTestRateLimited =>
      'Wait a minute before sending another test.';

  @override
  String get pushTestNotRegistered =>
      'This device is not registered for push yet.';

  @override
  String get pushTestFailed => 'The test could not be sent.';

  @override
  String errorServerNotAllowed(String url) {
    return 'This build does not allow the server address $url. Use an https:// server address.';
  }

  @override
  String get muteEightHours => 'For 8 hours';

  @override
  String get muteOneWeek => 'For 1 week';

  @override
  String get muteAlways => 'Until I turn it back on';

  @override
  String get muteStatusAlways => 'Muted until you turn it back on.';

  @override
  String muteStatusUntil(String time) {
    return 'Muted until $time.';
  }

  @override
  String get chatMoreReactions => 'More reactions';

  @override
  String get emojiSearchHint => 'Search by name, or type or paste an emoji';

  @override
  String emojiUseTyped(String emoji) {
    return 'Use $emoji';
  }

  @override
  String get emojiNoResults =>
      'No emoji with that name. Type or paste one instead.';

  @override
  String get emojiGroupSmileys => 'Smileys';

  @override
  String get emojiGroupPeople => 'People';

  @override
  String get emojiGroupAnimals => 'Animals and nature';

  @override
  String get emojiGroupFood => 'Food and drink';

  @override
  String get emojiGroupTravel => 'Travel and places';

  @override
  String get emojiGroupActivities => 'Activities';

  @override
  String get emojiGroupObjects => 'Objects';

  @override
  String get emojiGroupSymbols => 'Symbols';

  @override
  String get emojiGroupFlags => 'Flags';

  @override
  String get searchModeMessages => 'Messages';

  @override
  String get searchModePeople => 'People';

  @override
  String get searchMessagesHint => 'Search messages on this device…';

  @override
  String get searchMessagesIntroTitle => 'Search this device';

  @override
  String get searchMessagesIntroMessage =>
      'Finds text in the messages this device holds. The search happens here and is never sent to the server.';

  @override
  String get searchMessagesNoResultsTitle => 'No messages found';

  @override
  String get searchMessagesNoResultsMessage =>
      'Nothing on this device matches. Messages that expired or were deleted are gone from search too.';

  @override
  String get searchMessagesFailed =>
      'The search could not read the local database.';

  @override
  String attachmentTooLarge(String fileName, String limit) {
    return '$fileName is larger than this server allows ($limit).';
  }

  @override
  String attachmentEmptyFile(String fileName) {
    return '$fileName is empty and cannot be sent.';
  }

  @override
  String attachmentTooMany(int count) {
    return 'At most $count files can wait to be sent together.';
  }

  @override
  String attachmentRemove(String fileName) {
    return 'Remove $fileName';
  }

  @override
  String get attachmentOpenFailed =>
      'The file could not be opened. This device may have no app for it.';

  @override
  String get attachmentDropHint => 'Drop files to attach them';

  @override
  String attachmentSentCount(int done, int total) {
    return 'Sending file $done of $total';
  }

  @override
  String get settingsAdmin => 'Administration';

  @override
  String get settingsAdminDetail => 'Accounts and audit log';

  @override
  String get settingsBots => 'Bots';

  @override
  String get botsIntro =>
      'A bot posts automatic messages, such as server alerts, in the groups it is added to.';

  @override
  String get botsOwnerKeyFirst =>
      'First make the bot\'s owner key (veritra-notify owner-key). Revoke only stops the bot on this server; retiring it for good takes that key.';

  @override
  String get botsNew => 'New bot';

  @override
  String get botsName => 'Bot name';

  @override
  String get botsCreate => 'Create bot';

  @override
  String get botsNameTaken =>
      'This name is taken, or an unused setup code is holding it. Choose another name, or cancel the code below.';

  @override
  String botsCodeTitle(String name) {
    return 'Setup code for @$name';
  }

  @override
  String get botsCodeMessage =>
      'Give this code to the bot\'s program. It is shown only once, now. The bot appears in the list after its program has used the code.';

  @override
  String botsCodeExpires(String time) {
    return 'Works once, until $time';
  }

  @override
  String botsCreateUnsure(String name) {
    return 'No usable answer came from the server. If a setup code was made, it is lost, and it is listed below: cancel it there. It is safe to try the name @$name again.';
  }

  @override
  String get botsCodeKeepOpen =>
      'After copying, keep this app open so it can clear the code from the clipboard.';

  @override
  String get botsCodeCopiedShort => 'Copied';

  @override
  String get botsCodeCopied => 'Setup code copied.';

  @override
  String get botsCodeDone => 'I saved the code';

  @override
  String get botsList => 'Bots on this server';

  @override
  String get botsEmptyTitle => 'No bots yet';

  @override
  String get botsEmptyMessage =>
      'A bot appears here after its program has used the setup code.';

  @override
  String get botsAddedByYou => 'Added by you';

  @override
  String get botsAddedByOther => 'Added by someone else';

  @override
  String get botsRevoke => 'Revoke';

  @override
  String botsRevokeNamed(String name) {
    return 'Revoke @$name';
  }

  @override
  String get botsRevokeTitle => 'Revoke this bot?';

  @override
  String botsRevokeMessage(String name) {
    return '@$name will stop at once and can no longer send or receive messages. This cannot be undone. To replace it, create a new bot with another name.';
  }

  @override
  String get botsRevokedPill => 'Revoked';

  @override
  String get botsStoppedPill => 'Suspended';

  @override
  String get botsOwnerStoppedPill => 'Owner suspended';

  @override
  String get botsOpenCodes => 'Unused setup codes';

  @override
  String get botsCancelCode => 'Cancel code';

  @override
  String get botsKeepCode => 'Keep code';

  @override
  String botsCancelCodeNamed(String name) {
    return 'Cancel the setup code for @$name';
  }

  @override
  String get botsCancelCodeTitle => 'Cancel this setup code?';

  @override
  String botsCancelCodeMessage(String name) {
    return 'The code for @$name will stop working at once, also for a program that is using it right now. The name is then free again.';
  }

  @override
  String get botsCodeGone =>
      'This code was already used, cancelled or expired. If it was used, its bot is in the list: revoke it if you do not know it.';

  @override
  String get botsListCut =>
      'There are more bots or codes on this server than this list shows. Bots that can still sign in come first.';

  @override
  String get adminAccountsTab => 'Accounts';

  @override
  String get adminAuditTab => 'Audit log';

  @override
  String get adminSuspend => 'Suspend';

  @override
  String get adminUnsuspend => 'Reactivate';

  @override
  String get adminSuspendTitle => 'Suspend this account?';

  @override
  String adminSuspendMessage(String username) {
    return '@$username will be signed out everywhere and cannot sign in until you reactivate the account.';
  }

  @override
  String get adminUnsuspendTitle => 'Reactivate this account?';

  @override
  String adminUnsuspendMessage(String username) {
    return '@$username will be able to sign in again.';
  }

  @override
  String get adminSuspendedPill => 'Suspended';

  @override
  String adminAccountSummary(String role, int devices, String storage) {
    String _temp0 = intl.Intl.pluralLogic(
      devices,
      locale: localeName,
      other: '$devices devices',
      one: '1 device',
    );
    return '$role · $_temp0 · $storage';
  }

  @override
  String adminEventBy(String actor) {
    return 'By $actor';
  }

  @override
  String get adminActorUnknown => 'Someone';

  @override
  String adminEventSuspended(String actor, String target) {
    return '$actor suspended $target';
  }

  @override
  String adminEventReactivated(String actor, String target) {
    return '$actor reactivated $target';
  }

  @override
  String adminEventRegistered(String actor) {
    return '$actor joined the server';
  }

  @override
  String adminEventOwnerCreated(String actor) {
    return '$actor created the owner account';
  }

  @override
  String adminEventSignedIn(String actor) {
    return '$actor signed in';
  }

  @override
  String adminEventSignedOut(String actor) {
    return '$actor signed out';
  }

  @override
  String adminEventSignedOutOthers(String actor) {
    return '$actor signed out their other devices';
  }

  @override
  String adminEventPasswordChanged(String actor) {
    return '$actor changed their password';
  }

  @override
  String adminEventDeviceSignedOut(String actor) {
    return '$actor signed out a device';
  }

  @override
  String adminEventInviteCreated(String actor) {
    return '$actor made an invite';
  }

  @override
  String adminEventInviteRevoked(String actor) {
    return '$actor turned off an invite';
  }

  @override
  String adminEventOther(String actor, String event) {
    return '$actor: $event';
  }

  @override
  String get adminLoadMore => 'Load more';

  @override
  String get adminNoAccounts => 'No accounts';

  @override
  String get adminNoEvents => 'No audit events yet';

  @override
  String requestsSection(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return 'Requests ($countString)';
  }

  @override
  String get requestsTitle => 'Message request';

  @override
  String requestFrom(String name) {
    return '$name wants to message you';
  }

  @override
  String get requestUnknownSender => 'Someone you do not know';

  @override
  String get requestExplanation =>
      'Nothing from this person is shown or downloaded, and they cannot see that you read anything, until you accept.';

  @override
  String get requestSharedTitle => 'What they can see';

  @override
  String get requestSharedNow =>
      'Now: they are not told you opened this, and no read receipt is sent.';

  @override
  String get requestSharedAccept =>
      'If you accept: they can see when you are typing and, if read receipts are on in Settings, when you read their messages.';

  @override
  String get requestSharedDelete => 'If you delete: they are not told.';

  @override
  String get requestAccept => 'Accept';

  @override
  String get requestBlock => 'Block';

  @override
  String get requestDelete => 'Delete';

  @override
  String get requestBlockTitle => 'Block this person?';

  @override
  String requestBlockMessage(String name) {
    return '$name will no longer be able to message you, and this conversation will be removed.';
  }

  @override
  String get requestDeleteTitle => 'Delete this request?';

  @override
  String get requestDeleteMessage =>
      'The conversation is removed from this device. The sender is not told.';

  @override
  String get w8PinnedMessage => 'Pinned message';

  @override
  String get w8Pin => 'Pin message';

  @override
  String get w8Unpin => 'Unpin message';

  @override
  String w8PinDays(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'Pin for $days days',
      one: 'Pin for 1 day',
    );
    return '$_temp0';
  }

  @override
  String get w8Forward => 'Forward';

  @override
  String get w8Forwarded => 'Forwarded';

  @override
  String get w8ForwardedMany => 'Forwarded many times';

  @override
  String get w8Star => 'Star';

  @override
  String get w8Unstar => 'Remove star';

  @override
  String get w8DeleteForMe => 'Delete for me';

  @override
  String get w8DeletedForMe => 'Deleted on this device';

  @override
  String get w8DeleteForMeUndoFailed =>
      'This message could not be brought back.';

  @override
  String get w8Archive => 'Archive';

  @override
  String get w8Unarchive => 'Unarchive';

  @override
  String get w8PinChat => 'Pin chat';

  @override
  String get w8UnpinChat => 'Unpin chat';

  @override
  String get w8ArchivedChats => 'Archived chats';

  @override
  String get w8Chats => 'Chats';

  @override
  String get w8MentionsMuted => 'Mentions in muted chats';

  @override
  String get w8MentionsMutedDetail =>
      'Notify when a member mentions you, even in a muted chat.';

  @override
  String get chatPreviewsSetting => 'Show last message';

  @override
  String get chatPreviewsSettingDetail => 'Read from this device only.';

  @override
  String get b2LinkPreviews => 'Link previews';

  @override
  String get b2LinkPreviewsDetail =>
      'When you send a link, this device can fetch the page and put a preview in the encrypted message. The site sees this device\'s address. The server and the people you write to never fetch it.';

  @override
  String get b2LinkPreviewsOff => 'Off';

  @override
  String get b2LinkPreviewsKnown => 'Known sites';

  @override
  String get b2LinkPreviewsAll => 'All sites';

  @override
  String get w8HiddenSpoiler => 'Message containing a hidden spoiler';

  @override
  String get w8StarredMessages => 'Starred messages';

  @override
  String get w8MessageActionsLocalNote =>
      'Star and Delete for me apply to this device only.';

  @override
  String get w8ChatActionsLocalNote =>
      'Archive and Pin chat apply to this device only.';

  @override
  String get k2CopiedHistory => 'Copied history · device snapshot';

  @override
  String get k2HistoryOnlyTitle => 'Copied history';

  @override
  String get k2HistoryOnlyNotice =>
      'Copied from your other device. Read-only: this device is not a member of this conversation, so nothing can be sent here.';

  @override
  String get k2HistoryUntitled => 'Earlier conversation';

  @override
  String get k2HistoryOtherMember => 'Another member';

  @override
  String get k2HistoryAttachment => 'Attachment, not downloaded on this device';

  @override
  String get k2HistoryEmpty =>
      'No copied messages are left in this conversation.';

  @override
  String get settingsRecoveryKey => 'Recovery key';

  @override
  String get recoveryUnavailableHere =>
      'Account recovery is not available in this build.';

  @override
  String get recoveryKeyTitle => 'Recovery key';

  @override
  String get recoveryKeyIntro =>
      'If you lose every device, your password and this recovery key get your account back on a new device. Keep the key on paper, somewhere safe. It does not bring back your message history.';

  @override
  String recoveryKeyStatusSet(String date) {
    return 'Set on $date';
  }

  @override
  String get recoveryKeyStatusNotSet => 'Not set';

  @override
  String get recoveryKeyStatusUnknown => 'Status unavailable right now';

  @override
  String get recoveryKeyStatusOff =>
      'This server has account recovery turned off';

  @override
  String get recoveryKeyCreate => 'Create a recovery key';

  @override
  String get recoveryKeyReplace => 'Replace the recovery key';

  @override
  String get recoveryKeyReplaceNote =>
      'A new key replaces the old one at once and cancels any recovery that is waiting.';

  @override
  String get recoveryKeyShowTitle => 'Write down your recovery key';

  @override
  String get recoveryKeyShowDetail =>
      'Write these 52 characters on paper, or save them in your password manager. Anyone with this key and your password can take over your account. Do not take a screenshot or keep it in a chat.';

  @override
  String get recoveryKeyWritten => 'I have saved it';

  @override
  String get recoveryKeyCopy => 'Copy for a password manager';

  @override
  String get recoveryKeyCopied =>
      'Copied. Paste it into your password manager now. The app clears it from the clipboard when you continue, or after about a minute and a half.';

  @override
  String get recoveryKeyConfirmTitle => 'Type your recovery key';

  @override
  String get recoveryKeyConfirmDetail =>
      'Type the whole key from your paper or password manager to check it. Dashes and spaces do not matter.';

  @override
  String get recoveryKeyField => 'Recovery key';

  @override
  String get recoveryKeyRequired => 'Enter the recovery key.';

  @override
  String get recoveryKeyMismatch =>
      'That is not the key shown. Check your paper and try again.';

  @override
  String recoveryKeyGroupWrong(int group) {
    return 'Group $group does not match. Check it on your copy.';
  }

  @override
  String recoveryKeyGroupsMatched(int count) {
    return '$count of 13 groups match.';
  }

  @override
  String get recoveryKeyCheck => 'Check my key';

  @override
  String get recoveryKeyCheckOk => 'This is your key. Nothing was saved yet.';

  @override
  String get recoveryKeyCheckSavedTitle => 'Check a saved key';

  @override
  String get recoveryKeyCheckSavedDetail =>
      'Type the recovery key you saved, from your paper or password manager. It is checked on this device and is never sent. Dashes and spaces do not matter.';

  @override
  String get recoveryKeyCheckSavedCurrent =>
      'This is your account\'s current recovery key. Keep it safe, with your server address.';

  @override
  String get recoveryKeyCheckSavedNotCurrent =>
      'This is a recovery key, but not this account\'s current one. It may be an older key that was replaced, or the key of another account. If you cannot find the current one, create a new key.';

  @override
  String get recoveryKeyCheckSavedUnknown =>
      'The key could not be checked right now. Try again later.';

  @override
  String get recoveryKeyTooLong =>
      'This is longer than the key. Check for extra characters.';

  @override
  String get recoveryKeyShowAgain => 'Show the key again';

  @override
  String get recoveryKeySave => 'Save recovery key';

  @override
  String get recoveryKeySaved => 'Recovery key saved.';

  @override
  String get recoveryFollowUpTitle => 'Finish recovering your account';

  @override
  String recoveryFollowUpStepOf(int step, int total) {
    return 'Step $step of $total';
  }

  @override
  String get recoveryFollowUpKeyDetail =>
      'Your account is back on this device, and your other devices were signed out. Before your chats open, replace your recovery key and then your password: someone else may know them.';

  @override
  String get recoveryFollowUpPasswordDetail =>
      'Last step: choose a new password.';

  @override
  String get connectLostAllDevices => 'Lost all your devices?';

  @override
  String get recoveryStartTitle => 'Recover your account';

  @override
  String get recoveryStartDetail =>
      'Use this only if you lost every device signed in to your account. You need your password and your recovery key. If any of your devices was used in the last 7 days, this device joins only after 7 days, and those devices can cancel it. Your message history comes back only from a backup restored on this device.';

  @override
  String get recoveryStartPointLost =>
      'Use this only if you lost every device signed in to your account.';

  @override
  String get recoveryStartPointNeed =>
      'You need your password and your recovery key.';

  @override
  String get recoveryStartPointWait =>
      'If one of your devices was used in the last 7 days, you wait 7 days, and your devices can cancel the recovery.';

  @override
  String get recoveryStartHowItWorks => 'How recovery works';

  @override
  String get recoveryStartSubmit => 'Start recovery';

  @override
  String get recoveryKeyUnreadable =>
      'That recovery key is not valid. Check it for a typo.';

  @override
  String get recoveryKeyNotThisAccount =>
      'That isn\'t this account\'s recovery key. Check your paper and try again.';

  @override
  String get recoveryKeyConfirmedForList => 'Recovery key confirmed.';

  @override
  String get recoveryRetypeDone => 'Recovery finished on this device.';

  @override
  String get recoveryClaimRefused =>
      'The password or recovery key is wrong, the server address differs from the one you wrote down, or this account cannot be recovered.';

  @override
  String get recoveryBackupOtherAccount =>
      'The backup restored on this device belongs to another account or server. Recover that account here, or reset this device first.';

  @override
  String get recoverySignedInAlready => 'This device is already signed in.';

  @override
  String get recoveryAlreadyPending =>
      'A recovery is already waiting on this device.';

  @override
  String get recoveryDeviceLinkInProgress =>
      'A device link is in progress on this device, so an account recovery cannot start here.';

  @override
  String get recoveryWaitingTitle => 'Recovery is waiting';

  @override
  String recoveryWaitingDetail(String date) {
    return 'This device joins your account after $date. The app checks by itself while it is open. Your other devices can cancel this recovery.';
  }

  @override
  String recoveryTimeLeft(String time) {
    return '$time left';
  }

  @override
  String get recoveryReadyDetail => 'The wait is over. Check now to finish.';

  @override
  String get recoveryCheckNow => 'Check now';

  @override
  String get recoveryAbandon => 'Stop recovery';

  @override
  String get recoveryAbandonTitle => 'Stop recovery on this device?';

  @override
  String get recoveryAbandonMessage =>
      'This device forgets the request. To try again you need your password and recovery key again.';

  @override
  String get recoveryRequestEnded =>
      'This recovery was cancelled or has expired. A password or recovery key change, or one of your devices, cancels it. You can start again.';

  @override
  String get recoveryLoginTitle => 'Sign in to finish';

  @override
  String get recoveryLoginDetail =>
      'Your account was recovered on this device, but the answer did not arrive. Enter your password to finish.';

  @override
  String get recoveryLoginSubmit => 'Sign in';

  @override
  String recoveryAccountLabel(String username) {
    return 'Account: $username';
  }

  @override
  String recoveryPendingNotice(String device, String date) {
    return 'Someone is recovering your account on “$device”, finishing $date. Not you? Cancel, or change your password or recovery key.';
  }

  @override
  String get recoveryPendingTitle => 'Account recovery attempt';

  @override
  String get recoveryPendingNotMe => 'This is not me';

  @override
  String get recoveryPendingCancel => 'Cancel recovery';

  @override
  String get recoveryCancelTitle => 'Cancel this recovery?';

  @override
  String get recoveryCancelMessage =>
      'The new device will not join your account. If it was not you, change your password too.';

  @override
  String get recoveryCancelled => 'Recovery cancelled.';

  @override
  String get passwordLeakNotice =>
      'Your password was used with a wrong recovery key many times. Change your password.';

  @override
  String get passwordLeakDismiss => 'Dismiss';

  @override
  String get apiErrorRecoveryNotConfigured =>
      'This server has not turned on account recovery.';

  @override
  String get apiErrorRecoveryBackoff =>
      'Too many attempts. Wait a while, then try again.';

  @override
  String get apiErrorInvalidRecoveryKey =>
      'The server refused this recovery key. Create a new one.';

  @override
  String get recoveryAlreadyEnded =>
      'This recovery had already ended or was replaced by a newer one.';

  @override
  String get apiErrorPasswordUnchanged =>
      'Choose a password different from your current one.';

  @override
  String get recoveryKeyServerAddress =>
      'Write down the server address with it:';

  @override
  String recoveryKeyOriginMismatch(String current, String origin) {
    return 'This device uses $current, but the server\'s recovery address is $origin. Recovery works only from $origin.';
  }

  @override
  String get joinTitle => 'Join with a link';

  @override
  String get joinLinkLabel => 'Invitation link';

  @override
  String get joinLinkHint => 'Paste the link you were sent';

  @override
  String get joinCheck => 'Check link';

  @override
  String get joinLinkInvalid =>
      'This is not an invitation link for this server.';

  @override
  String get joinLinkUnusable =>
      'This link no longer works. Ask for a new one.';

  @override
  String get joinKindGroup => 'Group';

  @override
  String get joinKindCommunity => 'Community';

  @override
  String joinInvitedBy(String username) {
    return 'Invited by $username';
  }

  @override
  String get joinRequestButton => 'Ask to join';

  @override
  String get joinRequestNote =>
      'An owner or admin has to approve your request. You get no access until then.';

  @override
  String get joinAlreadyMember => 'You are already a member.';

  @override
  String get joinRequestSent =>
      'Request sent. It stays under Your requests until someone decides.';

  @override
  String get joinYourRequests => 'Your requests';

  @override
  String get joinNoRequests => 'No requests yet.';

  @override
  String get joinStatusPending => 'Waiting for approval';

  @override
  String get joinStatusApproved =>
      'Approved. Encrypted access follows once a member\'s device updates the group.';

  @override
  String get joinStatusRejected => 'Declined';

  @override
  String get joinStatusCancelled => 'Cancelled';

  @override
  String get joinCancelRequest => 'Cancel request';

  @override
  String get membInviteSection => 'Invitation links';

  @override
  String get membInviteManage => 'Invitations and join requests';

  @override
  String get membInviteCreate => 'Create invitation link';

  @override
  String get membInviteCreateDetail =>
      'Works for 7 days and for up to 10 people, and each one still needs your approval.';

  @override
  String get membInviteCreatedNote =>
      'Copy this link now. It is not stored on the server and cannot be shown again.';

  @override
  String get membInviteCopy => 'Copy link';

  @override
  String get membInviteCopied => 'Link copied.';

  @override
  String get membInviteNone => 'No active links.';

  @override
  String membInviteUses(int used, int max, String date) {
    return '$used of $max used · expires $date';
  }

  @override
  String get membInviteRevoke => 'Revoke link';

  @override
  String get membInviteTurnOff => 'Turn off';

  @override
  String get membInviteTurnOffTitle => 'Turn off this link?';

  @override
  String get membInviteTurnOffMessage =>
      'No one can join with it any more. People who already asked keep their requests.';

  @override
  String get joinReqSection => 'Join requests';

  @override
  String get joinReqNone => 'No one is waiting.';

  @override
  String get settingsInvitesSection => 'Community invitations';

  @override
  String get settingsInvitesSharedOnlyTitle =>
      'Only accept community invites from people I share a group with';

  @override
  String get settingsInvitesSharedOnlyNote =>
      'Invites from anyone else are refused.';

  @override
  String get joinInviteFromStranger =>
      'You only accept community invites from people you share a group with. To join, turn this off in Settings › Privacy and safety › Blocked accounts.';

  @override
  String get joinRequestNoticeText => 'New join request';

  @override
  String get joinRequestNoticeDismiss => 'Dismiss';

  @override
  String get joinReqPausedNote =>
      'Invitations are paused. You can decline requests now and approve them once the pause ends.';

  @override
  String get moderationSectionDepartedTimeouts => 'Timed out after leaving';

  @override
  String get moderationDepartedTimeoutsNote =>
      'These timeouts come back if the person rejoins.';

  @override
  String get moderationNoDepartedTimeouts => 'No one who left is timed out.';

  @override
  String moderationDepartedTimeoutUntil(String time) {
    return 'Until $time';
  }

  @override
  String moderationLiftTimeout(String username) {
    return 'Lift timeout for $username';
  }

  @override
  String joinReqAskedAt(String date) {
    return 'Asked $date';
  }

  @override
  String joinReqApprove(String username) {
    return 'Approve $username';
  }

  @override
  String joinReqReject(String username) {
    return 'Decline $username';
  }

  @override
  String get joinReqDeclineButton => 'Decline';

  @override
  String get joinReqApproveButton => 'Approve';

  @override
  String get joinReqRejectedSnack => 'Request declined.';

  @override
  String communityRemoveTitle(String username) {
    return 'Remove $username from the community?';
  }

  @override
  String get communityRemoveMessage =>
      'They lose access to every channel at once. Messages already on their devices are not deleted.';

  @override
  String get communityRemoveConfirm => 'Remove';

  @override
  String get communityLeaveTitle => 'Leave this community?';

  @override
  String get communityLeave => 'Leave community';

  @override
  String get communityLeaveDetail =>
      'You leave every channel at once. You can join again with a new link.';

  @override
  String get communityLeaveConfirm => 'Leave';

  @override
  String get pollComposerTitle => 'New poll';

  @override
  String get pollQuestionLabel => 'Question';

  @override
  String pollOptionLabel(String number) {
    return 'Option $number';
  }

  @override
  String get pollAddOption => 'Add option';

  @override
  String get pollRemoveOption => 'Remove option';

  @override
  String get pollMultipleChoice => 'Allow several answers';

  @override
  String get pollSend => 'Send poll';

  @override
  String get pollInvalidHint =>
      'Add a question and at least two different options.';

  @override
  String get pollVisibleNotice =>
      'Everyone in this chat can see who voted for what.';

  @override
  String pollVoteTotal(String count) {
    return 'Votes: $count';
  }

  @override
  String get pollChooseOne => 'Choose one';

  @override
  String get pollChooseSeveral => 'Choose one or more';

  @override
  String get pollClose => 'Close poll';

  @override
  String get pollClosedNotice => 'This poll is closed.';

  @override
  String get voiceNoteRecord => 'Record a voice note';

  @override
  String get voiceNoteStop => 'Stop and attach';

  @override
  String get voiceNoteDiscard => 'Discard recording';

  @override
  String voiceNoteRecording(String time) {
    return 'Recording $time';
  }

  @override
  String get voiceNotePermissionDenied =>
      'Microphone access is off. Allow it in the system settings to record.';

  @override
  String get voiceNoteRecordFailed => 'The recording could not be started.';

  @override
  String get voiceNotePlay => 'Play';

  @override
  String get voiceNotePause => 'Pause';

  @override
  String voiceNoteSemantics(String size) {
    return 'Voice note, $size';
  }

  @override
  String get voiceNotePlayFailed => 'The voice note could not be played.';

  @override
  String get callStartVoice => 'Voice call';

  @override
  String get callStartVideo => 'Video call';

  @override
  String get callUnknownContact => 'Unknown contact';

  @override
  String get callIncoming => 'Incoming call';

  @override
  String get callIncomingVideo => 'Incoming video call';

  @override
  String get callRinging => 'Calling…';

  @override
  String get callConnecting => 'Connecting…';

  @override
  String get callInProgress => 'Call in progress';

  @override
  String get callAccept => 'Accept';

  @override
  String get callDecline => 'Decline';

  @override
  String get callHangUp => 'Hang up';

  @override
  String get callMute => 'Mute';

  @override
  String get callUnmute => 'Unmute';

  @override
  String get callSpeaker => 'Speaker';

  @override
  String get callCameraOff => 'Camera off';

  @override
  String get callCameraOn => 'Camera on';

  @override
  String get callDismiss => 'Dismiss';

  @override
  String get callBack => 'Call back';

  @override
  String callNoticeMissed(String name) {
    return 'Missed call from $name';
  }

  @override
  String callNoticeDeclined(String name) {
    return '$name declined the call';
  }

  @override
  String callNoticeNoAnswer(String name) {
    return '$name didn\'t answer';
  }

  @override
  String callNoticeBusy(String name) {
    return '$name called while you were on another call';
  }

  @override
  String get callNoticeFailed =>
      'The call could not connect. Calls need the server\'s relay (TURN) service to be set up.';

  @override
  String get roomStart => 'Group call';

  @override
  String get roomTitle => 'Group call';

  @override
  String get roomJoining => 'Joining…';

  @override
  String get roomConnected => 'In the call';

  @override
  String get roomEncryptedNote =>
      'Voice and video are end-to-end encrypted. The server passes them on but cannot listen.';

  @override
  String get roomLeave => 'Leave';

  @override
  String get roomYou => 'You';

  @override
  String get roomMute => 'Mute';

  @override
  String get roomUnmute => 'Unmute';

  @override
  String get roomShareScreen => 'Share screen';

  @override
  String get roomStopSharing => 'Stop sharing';

  @override
  String get roomFailedFull => 'This call is full.';

  @override
  String get roomFailedUnavailable =>
      'Group calls are not set up on this server.';

  @override
  String get roomFailedWelcome => 'Joining safely was not possible. Try again.';

  @override
  String get roomFailedOther => 'The call could not continue.';

  @override
  String get roomFailedCryptor =>
      'This device cannot protect call media, so it did not join.';

  @override
  String roomPeople(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count people',
      one: '1 person',
    );
    return '$_temp0';
  }

  @override
  String get roomCameraOn => 'Turn on camera';

  @override
  String get roomCameraOff => 'Turn off camera';

  @override
  String get roomPickSourceTitle => 'Choose what to share';

  @override
  String get roomSourceScreen => 'Screen';

  @override
  String get roomSourceWindow => 'Window';

  @override
  String get roomSharingYou => 'You are sharing your screen';

  @override
  String get roomNoticeCamera => 'The camera could not be started.';

  @override
  String get roomNoticeScreen => 'The screen could not be shared.';

  @override
  String get roomNoticeNoSource => 'There is no screen or window to share.';

  @override
  String get roomNoticeVideoFull =>
      'This call has too many people for video. Voice only.';

  @override
  String roomTileScreen(String name) {
    return '$name\'s screen';
  }

  @override
  String get moderationTitle => 'Moderation';

  @override
  String get moderationDetail =>
      'Bans, timeouts, slow mode, paused invitations and the activity log';

  @override
  String get moderationLoadFailed => 'Could not load';

  @override
  String memberModerateTooltip(String username) {
    return 'Moderate $username';
  }

  @override
  String get memberBanAction => 'Ban…';

  @override
  String get memberTimeoutAction => 'Time out…';

  @override
  String get memberTimeoutLift => 'Lift timeout';

  @override
  String memberTimedOutUntil(String time) {
    return 'Timed out until $time';
  }

  @override
  String memberServerTimeoutUntil(String time) {
    return 'Timed out until $time (server only)';
  }

  @override
  String get memberTimeoutApplyToRecord => 'Apply to the record';

  @override
  String get memberTimeoutAppliedToRecord => 'Timeout added to the record.';

  @override
  String banTitle(String username) {
    return 'Ban $username?';
  }

  @override
  String get banMessage =>
      'They are removed from the community and cannot return until the ban is lifted.';

  @override
  String get banConfirm => 'Ban';

  @override
  String timeoutTitle(String username) {
    return 'Time out $username for how long?';
  }

  @override
  String get timeoutDone => 'Timeout set.';

  @override
  String get moderationSectionInvites => 'Invitations';

  @override
  String get moderationInvitesOpen => 'Invitation links work normally.';

  @override
  String moderationInvitesPaused(String time) {
    return 'Paused until $time.';
  }

  @override
  String get moderationPauseInvites => 'Pause invitations';

  @override
  String get moderationResumeInvites => 'Resume invitations';

  @override
  String get moderationSectionSlow => 'Slow mode';

  @override
  String get moderationSlowOff => 'Off';

  @override
  String moderationSlowEvery(String interval) {
    return 'One message every $interval';
  }

  @override
  String moderationSlowTitle(String channel) {
    return 'Slow mode in $channel';
  }

  @override
  String get moderationSectionBans => 'Banned accounts';

  @override
  String get moderationNoBans => 'Nobody is banned.';

  @override
  String moderationUnban(String username) {
    return 'Lift ban for $username';
  }

  @override
  String get moderationBanEnforced =>
      'Members\' apps also refuse to add this account back.';

  @override
  String get moderationBanNotInRecord =>
      'Only the server enforces this ban. Members\' apps do not check it yet.';

  @override
  String get moderationBanRecordOnly =>
      'Members\' apps refuse to add this account back. The server no longer bans it.';

  @override
  String moderationBanApply(String username) {
    return 'Make members\' apps enforce the ban on $username';
  }

  @override
  String get moderationSectionLog => 'Activity log';

  @override
  String get moderationNoEvents => 'Nothing yet.';

  @override
  String moderationLogKick(String actor, String target) {
    return '$actor removed $target';
  }

  @override
  String moderationLogBan(String actor, String target) {
    return '$actor banned $target';
  }

  @override
  String moderationLogUnban(String actor, String target) {
    return '$actor lifted the ban on $target';
  }

  @override
  String moderationLogTimeout(String actor, String target) {
    return '$actor timed out $target';
  }

  @override
  String moderationLogTimeoutCleared(String actor, String target) {
    return '$actor lifted the timeout of $target';
  }

  @override
  String moderationLogSlowMode(String actor) {
    return '$actor changed slow mode';
  }

  @override
  String moderationLogInvitesPaused(String actor) {
    return '$actor paused invitations';
  }

  @override
  String moderationLogInvitesResumed(String actor) {
    return '$actor resumed invitations';
  }

  @override
  String get c6ReportMessage => 'Report message';

  @override
  String get c6ReportTitle => 'Report this message';

  @override
  String get c6ReportIntro =>
      'This sends this one message and the reason you pick, with what is needed to check it, to the people who handle reports here. It is sealed, so the server itself cannot read it. Nothing else from the chat is sent.';

  @override
  String get c6ReportPreviewLabel => 'This message will be sent';

  @override
  String get c6ReportPreviewNoText =>
      'A message without text, such as an attachment. Its details are sent, including the key that opens the file, not the file itself.';

  @override
  String get c6ReportReasonLabel => 'Why are you reporting it?';

  @override
  String get c6ReportReasonNote =>
      'Only the people who get the report see the reason. It is sealed with the message.';

  @override
  String get c6ReportReasonSpam => 'Spam or scam';

  @override
  String get c6ReportReasonHarassment => 'Harassment or bullying';

  @override
  String get c6ReportReasonHate => 'Hate speech';

  @override
  String get c6ReportReasonViolence => 'Threats or violence';

  @override
  String get c6ReportReasonSexual => 'Sexual content';

  @override
  String get c6ReportReasonChildSafety => 'Puts a child at risk';

  @override
  String get c6ReportReasonSelfHarm => 'Self-harm or suicide';

  @override
  String get c6ReportReasonPrivateInfo =>
      'Shares someone\'s private information';

  @override
  String get c6ReportReasonOther => 'Something else';

  @override
  String get c6ReportSend => 'Send report';

  @override
  String get c6ReportSent => 'Report sent.';

  @override
  String c6ReportRecipientCount(int count) {
    return 'Server owners who get a copy: $count';
  }

  @override
  String get c6ReportPinTitle => 'Check the owner keys';

  @override
  String get c6ReportPinBody =>
      'Ask each owner to read you the code from Settings, Reports, on their device. If it matches, trust it. If it does not, do not send the report.';

  @override
  String c6ReportOwnerKey(String owner, String fingerprint) {
    return 'Owner $owner: $fingerprint';
  }

  @override
  String get c6ReportKeyChanged =>
      'This owner\'s key changed since you last trusted it. Ask them whether they changed it.';

  @override
  String get c6ReportKeyMissing =>
      'An owner you trusted before gets no copy now. The server may be holding it back.';

  @override
  String get c6ReportTrust => 'Trust and continue';

  @override
  String get c6ReportCommunityUnavailable =>
      'This community has no verified roles, so the app can\'t tell who its moderators are.';

  @override
  String get c6ReportModeratorKeysPending =>
      'No moderator\'s key has reached this device yet. Keys arrive through the community. Try again later.';

  @override
  String c6ReportModeratorCount(int count) {
    return 'Moderators who get a copy: $count';
  }

  @override
  String c6ReportModeratorsUnconfirmed(int count) {
    return 'Moderators whose key has not reached this device yet, and who get no copy: $count';
  }

  @override
  String get c6ReportNoOwnerKey =>
      'No server owner can receive reports yet. Ask them to set up a report key.';

  @override
  String get c6ReportNotReportable =>
      'This message cannot be reported. It was received before reporting existed, was sent without proof, or has been deleted.';

  @override
  String get c6ReportKeysNotPinned =>
      'An owner key is not trusted yet. Open the report again and check it.';

  @override
  String get c6ReportAlready => 'You already reported this message.';

  @override
  String get c6ReportUnavailable => 'Reporting is not available in this build.';

  @override
  String get c6ReportsTitle => 'Reports';

  @override
  String get c6ReportsSettingsDetail =>
      'Messages people reported to you as server owner';

  @override
  String get c6ReportsKeySection => 'Report key';

  @override
  String get c6ReportsKeyNone =>
      'This device has no report key. Without one, nobody can report to you.';

  @override
  String get c6ReportsKeyActive =>
      'This device holds your report key. Read its code to people who ask to check it.';

  @override
  String c6ReportsKeyCode(String fingerprint) {
    return 'Code: $fingerprint';
  }

  @override
  String get c6ReportsKeyCreate => 'Create report key';

  @override
  String get c6ReportsKeyCreateTitle => 'Create a new report key here?';

  @override
  String get c6ReportsKeyCreateBody =>
      'If you already have a report key on another device, this replaces it. Reports already sent to the old key open only on a device that still holds that key, and are lost on this one. People must trust your new key before they can report again.';

  @override
  String get c6ReportsKeyReplace => 'Replace key';

  @override
  String get c6ReportsKeyPublish => 'Publish key again';

  @override
  String get c6ReportsKeyReady => 'Report key published.';

  @override
  String get c6ReportsKeyChangedMeanwhile =>
      'Another device changed your report key while you were deciding. Nothing was changed here. Check the key below and choose again.';

  @override
  String get c6ReportsEmpty => 'No reports';

  @override
  String get c6ReportsEmptyDetail =>
      'Reports are kept until you dismiss them, or for 90 days.';

  @override
  String get c6ReportsCommunity => 'Community reports';

  @override
  String get c6ReportsCommunityUnavailable =>
      'Reports about a community go to its moderators. A moderator opens them from the community.';

  @override
  String c6ReportsFiled(String when) {
    return 'Reported $when';
  }

  @override
  String c6ReportsFiledBy(String reporter, String when) {
    return 'Reported by $reporter, $when';
  }

  @override
  String c6ReportsWhere(String place) {
    return 'In $place';
  }

  @override
  String get c6ReportsLocked => 'Cannot open';

  @override
  String get c6ReportsLockedNoSeed =>
      'This device has no report key, so it cannot open this report. Open it on the device that made your key.';

  @override
  String get c6ReportsLockedOtherKey =>
      'Sent to an older report key that this device does not hold.';

  @override
  String get c6ReportsLockedDamaged =>
      'This report is damaged or was not meant for you.';

  @override
  String get c6ReportsMessageLabel => 'Reported message';

  @override
  String get c6ReportsNoText =>
      'Not a text message. Its details, including the key that opens the file, are in the report, not the file itself.';

  @override
  String c6ReportsReporter(String account) {
    return 'Reported by $account';
  }

  @override
  String c6ReportsReason(String reason) {
    return 'Reason given by the reporter: $reason';
  }

  @override
  String c6ReportsRowReason(String reason) {
    return 'Reporter\'s reason: $reason';
  }

  @override
  String get c6ReportsReasonNone =>
      'No reason given. Reports from older app versions carry none.';

  @override
  String get c6ReportsReasonNotChecked =>
      'The check covers the message only, not the reason.';

  @override
  String c6ReportsSender(String account) {
    return 'Sent by $account';
  }

  @override
  String get c6ReportsCheck => 'Check against the server record';

  @override
  String get c6ReportsChecking => 'Checking…';

  @override
  String get c6ReportsCheckNote =>
      'Checking tells the server which message this report is about.';

  @override
  String get c6ReportsWhyNotCertain => 'Why not certain?';

  @override
  String get c6ReportsWhyNotCertainCommon =>
      'Even a match shows only that the server\'s record agrees this account sent this exact message in this conversation. It cannot show what came before or after it, or what was meant, and it is only as trustworthy as that record.';

  @override
  String get c6ReportsCopyText => 'Copy message text';

  @override
  String get c6ReportsCopied => 'Message text copied.';

  @override
  String get c6ReportsNothingBacksUp =>
      'Nothing here backs this report up. You can dismiss it.';

  @override
  String get c6VerdictVerified => 'Matches the server record';

  @override
  String get c6VerdictVerifiedDetail =>
      'The server recorded this exact message from this sender in this conversation. That is only as trustworthy as the server\'s own record.';

  @override
  String get c6VerdictMismatch => 'Does not match';

  @override
  String get c6VerdictMismatchDetail =>
      'The server\'s record disagrees with this report. Treat it as unproven or forged.';

  @override
  String get c6VerdictGone => 'Cannot be checked';

  @override
  String get c6VerdictGoneDetail =>
      'The server no longer has this message, so nothing can be compared.';

  @override
  String get c6VerdictUnfranked => 'Cannot be proven';

  @override
  String get c6VerdictUnfrankedDetail =>
      'This message was sent by an app that adds no proof.';

  @override
  String get c6ReportsDismiss => 'Dismiss report';

  @override
  String get c6ReportsDismissTitle => 'Dismiss this report?';

  @override
  String get c6ReportsDismissBody =>
      'This removes your copy for good. Other owners keep theirs.';

  @override
  String get c6ReportsDismissed => 'Report dismissed.';

  @override
  String get c6ReportsKeyElsewhere =>
      'Your report key is held on another device. Reports to it open there, not here.';

  @override
  String get c6ReportsKeyReplacedElsewhere =>
      'Another device replaced your report key. New reports go to the key below; this device only opens reports sent to its older key.';

  @override
  String get c6ReportsKeyUnpublished =>
      'This device holds a report key that is not published yet. Publish it so people can report to you.';

  @override
  String get c6SignOutSeedWarning =>
      'This device holds your report key. Signing out deletes it, and reports already sent to it can no longer be opened. Deal with your reports first.';

  @override
  String get autoBackupTitle => 'Automatic backups';

  @override
  String get autoBackupIntro =>
      'Every day this device backs up your chats, locked with your recovery key. Only that key opens them; the server cannot. The new backup replaces the old one. Disappearing messages are never backed up.';

  @override
  String get autoBackupIntroPhone =>
      'This phone backs up your chats when you open the app, at most once a day, locked with your recovery key. Only that key opens them; the server cannot. The new backup replaces the old one. Disappearing messages are never backed up.';

  @override
  String autoBackupLast(String date) {
    return 'Last backup $date';
  }

  @override
  String get autoBackupPending => 'First backup not made yet';

  @override
  String get autoBackupServerOff => 'This server has backups turned off';

  @override
  String get autoBackupNoKey => 'Save a recovery key to turn on backups';

  @override
  String get autoBackupNeedsKeyHere =>
      'Type your recovery key to turn on backups here';

  @override
  String get autoBackupKeyChanged =>
      'Your recovery key changed. Type the new key to go on backing up here.';

  @override
  String get autoBackupErrorNetwork =>
      'The last backup could not reach the server. It will try again.';

  @override
  String get autoBackupErrorSpace =>
      'Backup space is full. The last good backup is kept.';

  @override
  String get autoBackupErrorTooLarge =>
      'Your history is too large to back up. The last good backup is kept.';

  @override
  String get autoBackupErrorFailed =>
      'The last backup failed. It will try again.';

  @override
  String get autoBackupStale => 'No backup for over a week.';

  @override
  String get autoBackupPhoneNote =>
      'This phone backs up when you open the app.';

  @override
  String get autoBackupNow => 'Back up now';

  @override
  String get autoBackupRunning => 'Backing up…';

  @override
  String get autoBackupTypeKey => 'Type recovery key';

  @override
  String get autoBackupKeySubmit => 'Turn on backups';

  @override
  String get autoBackupKeyWrong => 'That is not this account\'s recovery key.';

  @override
  String get autoBackupKeyOn => 'Backups are on for this device.';

  @override
  String get autoBackupPromptMessage =>
      'Save a recovery key. It turns on automatic backups and gets your account back if you lose every device.';

  @override
  String get autoBackupPromptSave => 'Save key';

  @override
  String get autoBackupPromptLater => 'Not now';

  @override
  String get channelPrivate => 'Private channel';

  @override
  String get channelPrivateDisclosure =>
      'Only selected members can see this channel. The server can see who is in it.';

  @override
  String get channelOpenDisclosure =>
      'Every community member can see this channel.';

  @override
  String get channelCreateFailed => 'Could not create the channel. Try again.';

  @override
  String get channelMembersFailed =>
      'The channel was created. Some members could not be added. Retry to add only those members.';

  @override
  String channelMembersSkipped(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$countString members were not added: they are in too many chats. Add them later from the channel\'s members.',
      one:
          '1 member was not added: they are in too many chats. Add them later from the channel\'s members.',
    );
    return '$_temp0';
  }

  @override
  String get channelAdminOnly => 'Only owners and admins can create channels.';

  @override
  String get k1ConfirmTitle => 'Check your recovery key';

  @override
  String get k1ConfirmDetail =>
      'Type it once more to be sure you still have it. It never leaves this device.';

  @override
  String get k1ConfirmOk => 'That is your recovery key.';

  @override
  String get k1ConfirmMismatch =>
      'That does not match. If you lost your key, make a new one in Recovery key settings.';

  @override
  String get k1SecondCopyChoose => 'Keep a second copy in a folder';

  @override
  String k1SecondCopyFolder(String folder) {
    return 'Second copy: $folder';
  }

  @override
  String get k1SecondCopyDetail =>
      'The same locked backup, saved where you choose. Only your recovery key opens it.';

  @override
  String get k1SecondCopyFailed =>
      'The last copy to this folder failed. Check the folder.';

  @override
  String get k1SecondCopyOff => 'Stop the second copy';

  @override
  String get k1SecondCopyUnavailable =>
      'This device cannot keep a second copy. The backup stays on the server.';

  @override
  String get k1SecondCopyChosenFolder => 'Second copy: the folder you chose';

  @override
  String get k1SecondCopyPickFailed =>
      'That folder cannot be used. Pick another one.';

  @override
  String get k1SecondCopySave => 'Save a copy of the backup';

  @override
  String get k1SecondCopySaveDetail =>
      'Saves this phone\'s latest backup where you choose. Only your recovery key opens it. Save again now and then: this copy does not update itself.';

  @override
  String k1SecondCopySavedAt(String date) {
    return 'Copy saved $date';
  }

  @override
  String get k1SecondCopyNoneYet =>
      'There is no backup from this phone yet. Back up now, then save a copy.';

  @override
  String get k1SecondCopySaveFailed =>
      'The copy could not be saved. Try again.';

  @override
  String get recoveryFollowUpRestoreDetail =>
      'Before you replace your recovery key, you can bring your history back from the backups your lost devices made. They open with your old recovery key, which stops working for them once you replace it.';

  @override
  String get recoveryFollowUpRestoreSkip => 'Skip';

  @override
  String get recoveryFollowUpRestoreSkipWarning =>
      'If you skip, older backups become unusable after you replace your recovery key. Skip anyway?';

  @override
  String get k1RestoreOpen => 'Restore from a backup';

  @override
  String get k1RestoreTitle => 'Restore from a backup';

  @override
  String get k1RestoreIntro =>
      'Pick a backup made by one of your other devices and type your recovery key. Your history is merged in; messages already here stay.';

  @override
  String get k1RestoreLoading => 'Looking for backups…';

  @override
  String get k1RestoreEmpty => 'No backup from another device was found.';

  @override
  String get k1RestoreLegacyRefused =>
      'Backups in the old format (made before automatic backups) can no longer be restored. They were never changed, but the app will not open them.';

  @override
  String get k1RestoreLoadFailed => 'The list of backups could not be loaded.';

  @override
  String k1RestoreEntry(String device, String date) {
    return '$device · $date';
  }

  @override
  String k1RestoreEntryPrevious(String device, String date) {
    return '$device · $date (the copy before)';
  }

  @override
  String get k1RestoreOlderCopy => 'Older copy';

  @override
  String get k1RestoreDeviceUnnamed => 'A device';

  @override
  String get k1RestoreDeviceRevoked =>
      'This device was removed from your account.';

  @override
  String get k1RestoreDone => 'History restored.';

  @override
  String get k1RestoreWrongKey =>
      'That is not a valid recovery key for this account.';

  @override
  String get k1RestoreOtherKey =>
      'This backup was locked with a different recovery key.';

  @override
  String get k1RestoreCorrupt =>
      'This backup could not be opened. It may be damaged.';

  @override
  String get k1RestoreNetwork =>
      'The server could not be reached. Nothing changed.';

  @override
  String get k1RestoreUnavailable =>
      'This device cannot restore from a backup.';

  @override
  String get connectSignInPasskey => 'Sign in with a passkey';

  @override
  String get passkeySignInFailed =>
      'Passkey sign-in failed. Try again, or use your password.';

  @override
  String get passkeyUnavailable =>
      'Passkeys are not available on this device, or not set up for this server.';

  @override
  String get passkeyPinRefused =>
      'This server asked for a passkey for a different address, so the app refused.';

  @override
  String get apiErrorPasskeyLimit =>
      'You have reached the passkey limit. Remove one first.';

  @override
  String get apiErrorPasskeyExists => 'This passkey is already added.';

  @override
  String get apiErrorInvalidPasskey =>
      'The server could not verify that passkey.';

  @override
  String get apiErrorPasskeysOff => 'This server does not offer passkeys.';

  @override
  String get settingsPasskeys => 'Passkeys';

  @override
  String get settingsPasskeysDetail =>
      'Sign in with your phone\'s screen lock instead of the password';

  @override
  String get passkeysIntro =>
      'A passkey signs you in on this device instead of the password. Changing settings still asks for your password. The service that keeps your passkey, such as Google or Apple, learns this server\'s address.';

  @override
  String get passkeysNotOffered =>
      'Passkeys are not available for this server on this device.';

  @override
  String get passkeysEmpty => 'No passkeys yet.';

  @override
  String get passkeysAdd => 'Add a passkey';

  @override
  String get passkeysAdded => 'Passkey added.';

  @override
  String passkeyCreated(String date) {
    return 'Added $date';
  }

  @override
  String passkeyLastUsed(String date) {
    return 'Last used $date';
  }

  @override
  String get passkeyBackedUp => 'Backed up';

  @override
  String get passkeyRename => 'Rename';

  @override
  String get passkeyRemove => 'Remove';

  @override
  String get passkeyNameLabel => 'Name';

  @override
  String get passkeyRemoveTitle => 'Remove this passkey?';

  @override
  String passkeyRemoveBody(String name) {
    return '“$name” will no longer sign in to this account. You can add it again later.';
  }

  @override
  String get passkeyRemoved => 'Passkey removed.';

  @override
  String get passkeyNoticeAdded =>
      'A passkey was added to your account. Not you? Change your password.';

  @override
  String get passkeyNoticeRemoved => 'A passkey was removed from your account.';

  @override
  String get passkeyNoticeDismiss => 'Dismiss';

  @override
  String get passkeyNamePrefix => 'Passkey';

  @override
  String get settingsAccounts => 'Accounts';

  @override
  String get settingsAccountsDetail =>
      'Switch between the accounts on this device';

  @override
  String get accountsTitle => 'Accounts';

  @override
  String get accountsIntro =>
      'One account is open at a time. The others are paused: no messages or notifications arrive for them until you switch to them.';

  @override
  String get accountsOpenNow => 'Open now';

  @override
  String get accountsPending => 'Not signed in yet';

  @override
  String get accountsRemoving => 'Removing…';

  @override
  String get accountsNewAccount => 'New account';

  @override
  String get accountsAdd => 'Add an account';

  @override
  String accountsFull(String count) {
    return 'This device holds $count accounts, the most it can. Remove one to add another.';
  }

  @override
  String get accountsSameServer =>
      'This server can tell that these accounts are on the same device.';

  @override
  String get accountsSwitching => 'Switching…';

  @override
  String accountsSwitchTo(String name) {
    return 'Switch to $name';
  }

  @override
  String get accountsRemove => 'Remove from this device';

  @override
  String accountsRemoveTitle(String name) {
    return 'Remove $name from this device?';
  }

  @override
  String get accountsRemoveBody =>
      'This signs the account out and deletes its messages and keys from this device. The account stays on its server. If you will not use this device again, remove it from the account\'s device list on another device.';

  @override
  String get accountsPushFailTitle => 'Switch anyway?';

  @override
  String accountsPushFailBody(String name) {
    return 'Notifications for $name could not be turned off. You may get notifications for this account until you open it again.';
  }

  @override
  String get accountsSwitchAnyway => 'Switch anyway';

  @override
  String get accountsErrorOpen =>
      'That account could not be opened. The previous account is open again.';

  @override
  String get accountsErrorRegistry => 'The account list could not be saved.';

  @override
  String get accountsErrorRemove =>
      'The account could not be removed. Try again.';

  @override
  String get accountsDuplicate =>
      'This device already has that account, so the extra sign-in was removed. Remove this device\'s extra entry from the account\'s device list.';

  @override
  String get accountsBack => 'Back to my accounts';

  @override
  String get settingsSectionUpdates => 'Updates';

  @override
  String get settingsAutoUpdateCheck => 'Check for updates automatically';

  @override
  String get settingsAutoUpdateCheckDetail =>
      'Check for genuine new versions on launch';

  @override
  String get settingsCheckForUpdates => 'Check for updates';

  @override
  String get settingsCheckingForUpdates => 'Checking for updates…';

  @override
  String get settingsUpdateUpToDate => 'Veritra is up to date';

  @override
  String settingsUpdateAvailable(String version) {
    return 'Version $version is available';
  }

  @override
  String get settingsUpdateError => 'Could not check for updates';

  @override
  String get settingsUpdateDisabled => 'Automatic update checks are turned off';

  @override
  String get settingsUpdateUnavailable =>
      'Update checks are not available in this build';

  @override
  String get settingsUpdateDownload => 'Download update';

  @override
  String get settingsUpdateDownloading => 'Downloading the update…';

  @override
  String get settingsUpdateDownloadFailed =>
      'The update could not be downloaded or verified';

  @override
  String get settingsUpdateRestart => 'Restart to update';

  @override
  String settingsUpdateReady(String version) {
    return 'Version $version is ready';
  }

  @override
  String get settingsScreenGuard => 'Screen guard';

  @override
  String get settingsScreenGuardDetail =>
      'Block screenshots and AI-assistant screen reading in chats.';

  @override
  String get communityInfoTitle => 'Categories and icon';

  @override
  String get communityIconChoose => 'Choose an icon';

  @override
  String get communityIconRemove => 'Remove icon';

  @override
  String get communityCategories => 'Categories';

  @override
  String get communityCategoryNew => 'New category';

  @override
  String get communityCategoryName => 'Category name';

  @override
  String get communityCategoryRename => 'Rename category';

  @override
  String get communityCategoryDelete => 'Delete category';

  @override
  String get communityCategoryDeleteConfirm =>
      'Delete this category? Its channels stay and show without a category.';

  @override
  String get communityCategoryPlaceholder => 'Category';

  @override
  String get communityCategoryNone => 'No category';

  @override
  String get communityChannelPlaces => 'Where channels sit';

  @override
  String get communityInfoSaveFailed => 'Could not save. Try again.';

  @override
  String get communityInfoOpen => 'Categories and icon';

  @override
  String get rolesTitle => 'Roles';

  @override
  String get rolesDetail =>
      'Checked by every member\'s app, not by the server.';

  @override
  String get rolesNoRecord =>
      'This group was made before verified roles, so the roles shown are the server\'s.';

  @override
  String get rolesUnavailable =>
      'Roles can\'t be read on this device right now.';

  @override
  String rolesYou(String name) {
    return '$name (you)';
  }

  @override
  String get rolesElector => 'Votes for a new owner';

  @override
  String get rolesMakeAdmin => 'Make admin';

  @override
  String get rolesMakeModerator => 'Make moderator';

  @override
  String get rolesMakeMember => 'Make member';

  @override
  String get rolesStepDown => 'Step down';

  @override
  String rolesChangeTitle(String name) {
    return 'Change $name\'s role?';
  }

  @override
  String rolesChangeMessage(String name, String role) {
    return '$name becomes $role. Everyone in the group sees the change.';
  }

  @override
  String get rolesChangeConfirm => 'Change role';

  @override
  String get rolesStepDownTitle => 'Step down?';

  @override
  String get rolesStepDownMessage =>
      'You become a member. Only someone with a higher role can give your role back.';

  @override
  String get rolesElectorOn => 'Let them vote for a new owner';

  @override
  String get rolesElectorOff => 'Stop them voting for a new owner';

  @override
  String get rolesTransfer => 'Make owner';

  @override
  String rolesTransferConfirm(String name) {
    return 'Hand this group to $name? You become an admin.';
  }

  @override
  String get rolesOwnership => 'Ownership';

  @override
  String rolesElectionOpen(String votes, String total) {
    return 'An owner election is open. Votes: $votes of $total.';
  }

  @override
  String get rolesElectionNone =>
      'If the owner is away for more than 30 days, the admins can choose a new one.';

  @override
  String get rolesStartElection => 'Start an owner election';

  @override
  String rolesVoteFor(String name) {
    return 'Vote for $name';
  }

  @override
  String get rolesCloseElection => 'End the election';

  @override
  String get rolesOwnerCancelNote =>
      'You are the owner: your app ends this election by itself.';

  @override
  String get rolesEarlyWin =>
      'This handover came sooner than this device allows: 30 days without the owner and 7 days with the election open, both by its own clock. Ask the other members if it was expected.';

  @override
  String get rolesElectorHint =>
      'Admins without the vote mark cannot choose a new owner if you are away. Give it to the admins you trust.';

  @override
  String get rolesOnlyAdminsPost => 'Only admins post';

  @override
  String get rolesRulesSection => 'Group rules';

  @override
  String get rolesPinsAdminsOnly => 'Only admins can pin messages';

  @override
  String get rolesPinsAdminsOnlyDetail =>
      'When on, only the owner and admins can pin or unpin. Every member\'s app ignores pins from anyone else.';

  @override
  String get rolesChannelInfoRestricted =>
      'Only moderators and admins can edit channel names';

  @override
  String get rolesChannelInfoRestrictedDetail =>
      'When on, only the owner, admins and moderators can change channel names and topics. Every member\'s app ignores changes from anyone else.';

  @override
  String get rolesRulesAdminsOnly =>
      'Only the owner and admins can change these rules.';

  @override
  String get channelHistoryTitle => 'History for new members';

  @override
  String get channelHistoryFullLabel =>
      'People who join later can read earlier posts';

  @override
  String get channelHistoryOnConfirm =>
      'New posts can be read by people who join later.';

  @override
  String get channelHistoryOnEarlier =>
      'Posts made before you turn this on stay hidden from them.';

  @override
  String get channelHistoryOffConfirm =>
      'People who join later won\'t see earlier posts.';

  @override
  String get channelHistoryOffKept =>
      'Members who already have earlier posts keep them.';

  @override
  String get channelHistoryOffAgain =>
      'If you turn it back on later, new members will only see posts made after that.';

  @override
  String get channelHistoryProofConfirm =>
      'Posts are signed, so a post can be proven to be its author\'s. Anyone who gets this channel\'s history, for example the server\'s stored copy with a key from one member\'s device, can show who wrote each post. Authors cannot deny their posts.';

  @override
  String get channelHistoryProofLine =>
      'Posts can be proven to be their author\'s';

  @override
  String get channelHistoryProofAccept => 'Turn on';

  @override
  String get channelHistoryLineFull =>
      'New posts can be read by people who join later';

  @override
  String get channelHistoryLineFromJoin =>
      'New posts can be read only by people who are members when they are sent';

  @override
  String get channelHistoryPending => 'Waiting for the change to go through';

  @override
  String get channelHistoryTimeout =>
      'The change did not go through. Try again.';

  @override
  String get channelHistoryLost =>
      'Another admin changed this setting at the same time. Check it and try again.';

  @override
  String get channelHistoryPaused =>
      'History for new members is paused until the next membership change.';

  @override
  String get channelHistoryEarlier => 'Load earlier posts';

  @override
  String get channelHistoryAttachmentHidden =>
      'Attachment from before you joined';

  @override
  String get channelHistoryFormerMember => 'From a former member';

  @override
  String get channelHistoryFormerMemberUnnamed => 'Former member';

  @override
  String get channelConvertToPrivate => 'Make this channel private';

  @override
  String get channelConvertToOpen => 'Make this channel open';

  @override
  String get channelConvertOpenTitle => 'Make this channel open?';

  @override
  String get channelConvertOpenConfirm =>
      'Earlier posts in this channel will become visible to everyone who can read the open channel, including community members who were never in this private channel.';

  @override
  String get channelConvertOpenConfirmKept =>
      'Earlier posts in this channel stay with the people who already had them. Community members who were never in this private channel will see only posts made after it opens.';

  @override
  String get channelConvertOpenAccept => 'Make open';

  @override
  String get channelConvertPrivateTitle => 'Make this channel private?';

  @override
  String get channelConvertPrivatePick =>
      'Everyone ticked is added to the private channel and keeps its earlier posts. Anyone you untick loses access to the channel and its earlier posts.';

  @override
  String get channelConvertPrivateNoReaders =>
      'No one else reads this channel yet.';

  @override
  String get channelConvertReadersFailed =>
      'Could not load who reads this channel. Try again.';

  @override
  String get channelConvertPrivateAccept => 'Make private';

  @override
  String channelConvertNotAdded(String names) {
    return 'The channel is private now, but these ticked readers could not be added: $names. Add them from the channel\'s members.';
  }

  @override
  String get c6VerdictSenderUnverified => 'Sender not confirmed';

  @override
  String get c6VerdictSenderUnverifiedDetail =>
      'The message matches, but its sender\'s key could not be checked against their signed device list.';

  @override
  String get c6VerdictServerTrusted => 'Matches, if the server is honest';

  @override
  String get c6VerdictServerTrustedDetail =>
      'The proof checks, but this device first got the sender’s signed device list from the server only after this report arrived. A dishonest server could have made up that list and this proof. Treat the sender as unconfirmed unless you trust the server.';

  @override
  String get c6VerdictNotDesignated => 'Not provable to you';

  @override
  String get c6VerdictNotDesignatedDetail =>
      'The message matches, but it was sent without your name and was not made provable to your current report key. Its sender\'s app had not pinned your key, or you replaced the key since. It cannot be proven here.';

  @override
  String get c6VerdictProofFailed => 'Proof does not check';

  @override
  String get c6VerdictProofFailedDetail =>
      'The message matches, but its proof for you does not check out for the sender it names. Do not rely on who sent it.';

  @override
  String get l2SealedProvableNone =>
      'No owner\'s report key is pinned on this device yet. A message you send without your name can then be proven to no one if it is reported. The app pins the owners\' keys the first time the server lists them.';

  @override
  String l2SealedProvableOwners(int count) {
    return 'A message you send without your name can be proven, if reported, only to the owners whose report keys this app pinned: $count. Only they can check the proof; it convinces no one else.';
  }

  @override
  String get l2SealedKeyTitle => 'Send without your name';

  @override
  String get l2SealedKeyTile => 'Messages without your name';

  @override
  String get l2SealedOn => 'On';

  @override
  String get l2SealedOff => 'Off';

  @override
  String get l2SealedSummaryOn =>
      'The server delivers your messages without learning who sent them.';

  @override
  String get l2SealedSummaryChanged =>
      'Paused: the server\'s key changed. Your messages carry your name.';

  @override
  String get l2SealedSummaryNotOffered =>
      'This server does not offer it right now, so your messages carry your name.';

  @override
  String get l2SealedTechnicalDetails => 'Technical details';

  @override
  String get l2SealedKeyIntro =>
      'This server signs the tokens that let your messages reach it without naming you. The app pinned its key the first time it saw it.';

  @override
  String get l2SealedKeyOff =>
      'This server does not offer it, so your messages carry your name.';

  @override
  String get l2SealedKeyNone =>
      'It turns on after the next sync with this server.';

  @override
  String get l2SealedKeyPinned => 'Pinned key';

  @override
  String get l2SealedKeyChanged =>
      'Until you answer, your messages carry your name, as before. Say yes only if the server\'s operator told you: a key made just for you would let the server pick out your messages.';

  @override
  String get l2SealedKeyNew => 'New key';

  @override
  String get l2SealedKeyAccept => 'Accept new key';

  @override
  String get l2SealedKeyQuestion =>
      'Did the server\'s operator tell you its key changed?';

  @override
  String get l2SealedKeyKeep => 'No, or I am not sure';

  @override
  String get l2SealedKeyAcceptAnswer => 'Yes, use the new key';

  @override
  String get l2SealedKeyKept =>
      'Nothing changed. Your messages keep your name until you accept the new key.';

  @override
  String get l2SealedKeyChangeAnswer => 'Change my answer';

  @override
  String get l2SealedKeyAcceptWarning =>
      'Accept only if the server\'s operator told you the key changed. A key made only for you would let the server tell your messages apart from everyone else\'s.';

  @override
  String get l2OwnerKeysReviewTile =>
      'The owners\' report keys changed. Review them.';

  @override
  String get l2OwnerKeysReviewIntro =>
      'The server\'s list of the owners\' report keys differs from the keys this app pinned. Until you accept a change, a message you send without your name is provable only to the owners pinned before.';

  @override
  String l2OwnerKeyChanged(String account) {
    return 'Owner $account has a different report key.';
  }

  @override
  String l2OwnerKeyAdded(String account) {
    return 'Owner $account is new.';
  }

  @override
  String l2OwnerKeyMissing(String account) {
    return 'Owner $account is no longer listed.';
  }

  @override
  String get l2OwnerKeyAccept => 'Accept';

  @override
  String get l2OwnerKeyReject => 'No, keep it as it was';

  @override
  String get l2OwnerKeyQuestion => 'Did you expect this change?';

  @override
  String get l2OwnerKeyAcceptAnswer => 'Yes, accept it';

  @override
  String get l2OwnerKeyAcceptWarning =>
      'Accept only if you know the owners or their keys changed. Whoever holds this key can check who sent a message without your name if they are shown it. Reports never go to a key accepted here; reporting asks you to compare codes.';

  @override
  String get l2OwnerKeyStale => 'The list changed meanwhile. Look at it again.';

  @override
  String chatPinnedCount(int current, int total) {
    return '$current of $total';
  }

  @override
  String get chatPinnedMessagesTitle => 'Pinned messages';

  @override
  String get chatNewMessagesDivider => 'New messages';

  @override
  String chatListDraftPrefix(String text) {
    return 'Draft: $text';
  }

  @override
  String get chatListPinned => 'Pinned';

  @override
  String get chatInsertEmoji => 'Insert emoji';

  @override
  String get chatQuickReact => 'Quick reaction';

  @override
  String get chatMoreActions => 'More actions';

  @override
  String get chatSearchThisChat => 'This chat';

  @override
  String get chatSearchAllChats => 'All chats';

  @override
  String get quickSwitcherTitle => 'Jump to…';

  @override
  String get quickSwitcherHint => 'Jump to a chat or channel…';

  @override
  String get quickSwitcherEmpty => 'No matching chats or channels.';

  @override
  String get settingsLinkedDevices => 'Linked devices';

  @override
  String settingsLinkedDevicesCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count active devices',
      one: '1 active device',
      zero: 'No active devices',
    );
    return '$_temp0';
  }

  @override
  String get communitySelectPromptTitle => 'Select a channel';

  @override
  String get communitySelectPromptMessage =>
      'Pick a community and channel on the left to read and post.';

  @override
  String get communityToggleDetails => 'Community details';

  @override
  String get communityToggleCategory => 'Toggle category';
}
