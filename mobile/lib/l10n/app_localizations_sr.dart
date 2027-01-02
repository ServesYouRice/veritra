// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Serbian (`sr`).
class AppLocalizationsSr extends AppLocalizations {
  AppLocalizationsSr([String locale = 'sr']) : super(locale);

  @override
  String get commonCancel => 'Откажи';

  @override
  String get commonContinue => 'Настави';

  @override
  String get commonCreate => 'Направи';

  @override
  String get commonRefresh => 'Освежи';

  @override
  String get commonRevoke => 'Опозови';

  @override
  String get commonUndo => 'Поништи';

  @override
  String get listTimeYesterday => 'Јуче';

  @override
  String get validationNameRequired => 'Унесите назив.';

  @override
  String get validationNameTooLong => 'Тај назив је предугачак.';

  @override
  String get validationNameInvalid =>
      'Тај назив садржи знакове који нису дозвољени.';

  @override
  String get validationTopicInvalid =>
      'Та тема је предугачка или садржи знакове који нису дозвољени.';

  @override
  String get validationGroupNameRequired => 'Унесите назив групе.';

  @override
  String get validationGroupNameTooLong => 'Тај назив групе је предугачак.';

  @override
  String get validationMessageTooLong =>
      'Предугачко за слање. Скратите поруку или је поделите на више порука.';

  @override
  String get gatedAttachmentsUnavailable =>
      'Прилози захтевају механизам за шифровање који је прошао ревизију';

  @override
  String get confirmCancel => 'Откажи';

  @override
  String get appearanceSystem => 'Системски';

  @override
  String get appearanceLight => 'Светли';

  @override
  String get appearanceDark => 'Тамни';

  @override
  String aboutLegalese(String license, String url) {
    return 'Слободан софтвер под лиценцом GNU Affero General Public License, верзија 3 или новија ($license). Изворни код: $url';
  }

  @override
  String aboutTitle(String productName) {
    return 'О апликацији $productName';
  }

  @override
  String aboutVersion(String version, String license) {
    return 'Верзија $version · $license';
  }

  @override
  String get aboutLicenses => 'Лиценце отвореног кода';

  @override
  String get aboutLicensesDetail =>
      'Напомене о лиценцама за Veritra и њене компоненте';

  @override
  String get settingsTitle => 'Подешавања';

  @override
  String get settingsSectionAccount => 'Налог';

  @override
  String get settingsSectionDevices => 'Уређаји';

  @override
  String get settingsSectionSafety => 'Безбедност';

  @override
  String get settingsSectionYourData => 'Ваши подаци';

  @override
  String get settingsSectionNotifications => 'Обавештења';

  @override
  String get settingsSectionSession => 'Сесија';

  @override
  String get settingsSectionRecovery => 'Опоравак';

  @override
  String get settingsSectionComingSoon => 'Ускоро';

  @override
  String get settingsSectionAppearance => 'Изглед';

  @override
  String get settingsHideNotificationPreview => 'Сакриј преглед поруке';

  @override
  String get settingsHideNotificationPreviewDetail =>
      'Обавештења приказују „Нова порука“ без пошиљаоца и текста.';

  @override
  String get notificationNewMessage => 'Нова порука';

  @override
  String get trayOpen => 'Отвори';

  @override
  String get trayQuit => 'Затвори апликацију';

  @override
  String get settingsSectionPrivacy => 'Приватност';

  @override
  String get settingsSectionPrivacySafety => 'Приватност и безбедност';

  @override
  String get settingsReadReceiptsTitle => 'Потврде о читању';

  @override
  String get settingsReadReceiptsDetail =>
      'Важи за све ваше уређаје. Када је искључено, не шаљете потврде о читању и не видите када су други прочитали ваше поруке. Ознаке послато и достављено остају.';

  @override
  String get settingsReadReceiptsFailed =>
      'Подешавање није могло да се промени. Проверите везу и покушајте поново.';

  @override
  String get settingsReadReceiptsNotSaved =>
      'Овај уређај није могао да сачува подешавање. Важи за сада, али може да се врати када се апликација поново покрене.';

  @override
  String get settingsSectionAbout => 'О апликацији';

  @override
  String get settingsSectionDangerZone => 'Опасна зона';

  @override
  String get settingsAccountId => 'ИД налога';

  @override
  String get settingsAccountIdUnknown => 'Непознато';

  @override
  String get settingsCopyAccountId => 'Копирај ИД налога';

  @override
  String settingsCopied(String label) {
    return 'Копирано: $label.';
  }

  @override
  String get settingsChangePassword => 'Промени лозинку';

  @override
  String get settingsChangePasswordDetail =>
      'Завршава сесије на вашим другим уређајима';

  @override
  String get settingsInvites => 'Позивнице';

  @override
  String get settingsInvitesDetail =>
      'Направите кодове да би се други придружили';

  @override
  String get settingsLinkDevice => 'Повежи нови уређај';

  @override
  String get settingsLinkDeviceDetail =>
      'Генеришите код за упаривање за други уређај';

  @override
  String get settingsDeviceListSetup => 'Одобрите своје уређаје';

  @override
  String get settingsDeviceListSetupDetail =>
      'Ваши контакти не могу да додају ваше уређаје у ћаскања док не потврдите који су ваши.';

  @override
  String get settingsRecoveryRetype =>
      'Поново унесите кључ за опоравак да бисте довршили опоравак';

  @override
  String get settingsRecoveryRetypeDetail =>
      'Ваши контакти не могу да додају овај уређај у ћаскања док то не урадите.';

  @override
  String get settingsRecoveryConfirm =>
      'Потврдите кључ за опоравак да би опоравак и даље радио';

  @override
  String get settingsRecoveryConfirmDetail =>
      'Ваш кључ за опоравак је постављен пре листа одобрених уређаја. Унесите га једном, иначе ће опоравак налога њиме бити одбијен.';

  @override
  String get deviceListReviewTitle => 'Који уређаји су ваши?';

  @override
  String get deviceListReviewBody =>
      'Уклоните ознаку са сваког уређаја који не препознајете. Означени постају ваши одобрени уређаји, а остали се одјављују.';

  @override
  String get deviceListReviewConfirm => 'Одобри';

  @override
  String get settingsLoadingDevices => 'Учитавање уређаја…';

  @override
  String get settingsBlockedAccounts => 'Блокирани налози';

  @override
  String get settingsBlockedNone => 'Нико није блокиран';

  @override
  String settingsBlockedCount(int count) {
    return 'Блокирано: $count';
  }

  @override
  String get settingsBlockedReview => 'Прегледајте и поништите блокирања';

  @override
  String get settingsExport => 'Извези податке налога';

  @override
  String get settingsExportDetail =>
      'Сачувајте шифроване поруке и метаподатке налога локално';

  @override
  String get settingsExportFailed => 'Извоз налога није успео.';

  @override
  String get settingsExportSaved => 'Извоз налога је сачуван локално.';

  @override
  String get settingsAllowNotifications => 'Дозволи обавештења';

  @override
  String get settingsAllowNotificationsDetail =>
      'Обавештења кажу само да је стигла порука.';

  @override
  String get settingsTurnOn => 'Укључи';

  @override
  String get settingsPushProvider => 'Услуга доставе';

  @override
  String get settingsPushProviderDetail =>
      'Изаберите UnifiedPush услугу доставе за Android';

  @override
  String get settingsTestPush => 'Пошаљи пробно обавештење';

  @override
  String get settingsTestPushUnavailable =>
      'Доступно када се овај уређај региструје';

  @override
  String settingsTestPushRegistered(String provider) {
    return 'Регистровано: $provider';
  }

  @override
  String get settingsSignOut => 'Одјави се';

  @override
  String get settingsSignOutThisDevice =>
      'Само овај уређај. Остали уређаји остају пријављени.';

  @override
  String get settingsSignOutOthers => 'Одјави друге уређаје';

  @override
  String get settingsSignOutOthersDetail => 'Завршава све сесије осим ове';

  @override
  String get settingsBackup => 'Шифрована резервна копија';

  @override
  String get settingsBackupDetail => 'Резервна копија и код за опоравак';

  @override
  String get settingsRecoveryComingSoon => 'Опоравак';

  @override
  String get settingsRecoveryComingSoonDetail =>
      'Шифрована резервна копија и кључ за опоравак';

  @override
  String get settingsCallsComingSoon => 'Позиви';

  @override
  String get settingsCallsComingSoonDetail => 'Аудио и видео позиви 1:1';

  @override
  String get settingsDirectCallsTitle => 'Директни позиви';

  @override
  String get settingsDirectCallsNote => 'Брже; саговорник види вашу IP адресу.';

  @override
  String get settingsDeleteAccount => 'Избриши налог';

  @override
  String get settingsDeleteAccountDetail =>
      'Трајно брише ваш налог, његове уређаје и кључеве на серверу. Поруке које сте већ послали остају у туђим ћаскањима, шифроване.';

  @override
  String get settingsSignedIn => 'Пријављени сте';

  @override
  String get settingsRevokeDeviceTitle => 'Одјавити уређај?';

  @override
  String settingsRevokeDeviceMessage(String deviceName) {
    return '„$deviceName“ ће одмах изгубити приступ.';
  }

  @override
  String settingsSignOutDeviceTitle(String deviceName) {
    return 'Одјавити „$deviceName“?';
  }

  @override
  String get settingsSignOutDeviceButton => 'Одјави';

  @override
  String get settingsSignOutTitle => 'Одјавити се?';

  @override
  String get settingsSignOutMessage =>
      'Овај уређај престаје да прима поруке док се поново не пријавите лозинком.';

  @override
  String get settingsSignOutOthersTitle => 'Одјавити друге уређаје?';

  @override
  String get settingsSignOutOthersMessage =>
      'Све сесије осим ове биће завршене.';

  @override
  String get settingsSignOutOthersConfirm => 'Одјави остале';

  @override
  String get settingsDeleteAccountTitle => 'Избрисати налог?';

  @override
  String get settingsDeleteAccountMessage =>
      'Ово трајно брише ваш налог. Губите:\n• пријаву, приступне кључеве, корисничко име и профил\n• сваки уређај пријављен на њега\n• чланства, отпремљене датотеке, резервне копије и кључ за опоравак на серверу\n\nПоруке које сте већ послали остају у туђим ћаскањима, шифроване, а неки шифровани записи могу остати у складу са правилима сервера о чувању података. Ово се не може поништити.';

  @override
  String get settingsDeleteAccountConfirm => 'Избриши налог';

  @override
  String get settingsReauthTitle => 'Потврдите лозинку';

  @override
  String get settingsReauthField => 'Тренутна лозинка';

  @override
  String get settingsNewPassword => 'Нова лозинка';

  @override
  String get settingsNewPasswordHelper => 'Најмање 12 знакова.';

  @override
  String get settingsConfirmNewPassword => 'Потврдите нову лозинку';

  @override
  String get settingsPasswordsMismatch => 'Лозинке се не подударају.';

  @override
  String get settingsChangePasswordConfirm => 'Промени';

  @override
  String get settingsPasswordChanged =>
      'Лозинка је промењена. Ваши други уређаји су одјављени.';

  @override
  String get settingsPasswordRequired => 'Унесите нову лозинку.';

  @override
  String get settingsPasswordTooShort => 'Користите најмање 12 знакова.';

  @override
  String get settingsPasswordTooLong =>
      'Та лозинка је предугачка. Користите краћу.';

  @override
  String get settingsPushDesktopTitle =>
      'Обавештења на рачунару још нису доступна';

  @override
  String get settingsPushDesktopDetail =>
      'Поруке стижу док апликација ради, чак и у позадини.';

  @override
  String get settingsPushServerDisabledTitle =>
      'Овај сервер нема услугу доставе обавештења';

  @override
  String get settingsPushServerDisabledDetail =>
      'Оператер сервера није подесио push обавештења. Поруке стижу док је апликација отворена.';

  @override
  String get settingsPushRegisteringTitle => 'Подешавање push обавештења';

  @override
  String get settingsPushRegisteringDetail =>
      'Чека се да се овај уређај региструје.';

  @override
  String get settingsPushNoDistributorTitle =>
      'Није регистрован ниједан push дистрибутер';

  @override
  String get settingsPushNoDistributorDetail =>
      'Инсталирајте UnifiedPush дистрибутер и изаберите га испод, иначе ће поруке стизати само док је апликација отворена.';

  @override
  String get settingsPushFailedTitle => 'Регистрација за push није успела';

  @override
  String get settingsPushFailedDetail =>
      'Овај уређај није успео да се региструје за push обавештења. Покушаће поново при следећем покретању апликације.';

  @override
  String get settingsPushDeniedTitle => 'Обавештења су искључена';

  @override
  String get settingsPushDeniedDetail =>
      'Апликација се и даље синхронизује када се пробуди, али ништа не приказује. Дозволите обавештења за Veritra у системским подешавањима.';

  @override
  String get settingsPushNotAllowedTitle => 'Обавештења још нису дозвољена';

  @override
  String get settingsPushNotAllowedDetail =>
      'Дозволите обавештења испод да бисте били обавештавани. До тада се апликација синхронизује када се пробуди, али ништа не приказује.';

  @override
  String get settingsPushUnconfirmedTitle => 'Обавештења се не могу потврдити';

  @override
  String get settingsPushUnconfirmedDetail =>
      'Овај уређај није потврдио да су обавештења дозвољена, па можда ништа неће бити приказано. Проверите системска подешавања за Veritra.';

  @override
  String get settingsPushActiveTitle => 'Push обавештења су активна';

  @override
  String get settingsPushActiveDetail =>
      'Обавештења никада не садрже текст поруке нити имена пошиљалаца.';

  @override
  String settingsDeviceLastSeen(String time) {
    return 'Последња активност: $time';
  }

  @override
  String settingsDeviceAdded(String date) {
    return 'Додат $date';
  }

  @override
  String get settingsDeviceRevoked => 'Одјављен';

  @override
  String get settingsDeviceCurrent => 'Овај уређај';

  @override
  String get backupReplaceTitle => 'Заменити резервну копију?';

  @override
  String get backupReplaceMessage =>
      'Претходна резервна копија и њен код за опоравак престаће да раде. Нови код чувајте на безбедном месту.';

  @override
  String get backupReplaceConfirm => 'Замени резервну копију';

  @override
  String get inviteRevokeTitle => 'Искључити ову позивницу?';

  @override
  String get inviteRevokeMessage =>
      'Одмах престаје да ради. Особе које су се већ придружиле помоћу ње задржавају своје налоге.';

  @override
  String get inviteTurnOff => 'Искључи';

  @override
  String get inviteCannotReshare => 'Не може поново да се дели';

  @override
  String get connectFreshInstanceTitle => 'Овај сервер је нов';

  @override
  String get connectFreshInstanceMessage =>
      'Налог власника још не постоји — направите га испод.';

  @override
  String get connectFreshInstanceAction => 'Подеси овај сервер';

  @override
  String get connectRecoveryOffMessage =>
      'Опоравак налога је искључен на овом серверу, па се налог не може вратити након губитка свих уређаја, а резервне копије историје су искључене. Да бисте их укључили, подесите PRIVATE_MESSENGER_PUBLIC_ORIGIN на серверу.';

  @override
  String get connectInstanceUrl => 'Адреса сервера';

  @override
  String get connectCheckApproval => 'Провери сада';

  @override
  String get connectLinkInstead => 'Уместо тога повежи овај уређај';

  @override
  String get connectOtherWays => 'Други начини повезивања';

  @override
  String get connectRestoreBackup => 'Врати из резервне копије';

  @override
  String get connectLinkCode => 'Код за повезивање';

  @override
  String get connectLinkCodeRequired =>
      'Унесите код за повезивање са постојећег уређаја.';

  @override
  String get connectLinkCodeHint => 'Из Подешавања → Повежи нови уређај';

  @override
  String get connectScanQr => 'Скенирај QR код';

  @override
  String get connectVerificationTitle => 'Унесите овај код на другом уређају';

  @override
  String get connectVerificationMessage =>
      'Унесите овај код на уређају који већ користите. Никоме га не шаљите нити читајте наглас.';

  @override
  String get connectInviteCode => 'Код позивнице';

  @override
  String get connectInviteCodeRequired =>
      'Унесите код позивнице који сте добили.';

  @override
  String get connectInviteCodeHint => 'Од администратора овог сервера';

  @override
  String get connectInviteLink => 'Линк позивнице';

  @override
  String get connectInviteLinkHint => 'Налепите линк који сте добили';

  @override
  String get connectInviteLinkRequired =>
      'Налепите линк позивнице који сте добили.';

  @override
  String get connectInviteLinkInvalid =>
      'Ово није Veritra линк позивнице. Проверите да сте га копирали цео.';

  @override
  String get connectInviteLinkForGroup =>
      'Овај линк је за групу или заједницу. Прво се пријавите на свој налог, па изаберите „Придружи се линком“.';

  @override
  String get connectInviteTypeInstead =>
      'Уместо тога унесите адресу сервера и код';

  @override
  String get connectInviteLinkInstead => 'Уместо тога налепите линк позивнице';

  @override
  String get connectJoinLinkDetail =>
      'Налепите линк позивнице који сте добили или скенирајте његов QR код.';

  @override
  String get connectJoinAccountTitle => 'Изаберите корисничко име и лозинку';

  @override
  String connectJoiningServer(String server) {
    return 'Придружујете се серверу $server';
  }

  @override
  String get connectJoinChangeServer => 'Промени';

  @override
  String get connectScanInviteTitle => 'Скенирај QR код позивнице';

  @override
  String get connectUsername => 'Корисничко име';

  @override
  String get connectUsernameRequired => 'Унесите корисничко име.';

  @override
  String get connectUsernameHint => 'Ваше име на овом серверу';

  @override
  String get connectUsernameInvalid =>
      'Користите од 3 до 32 латинична слова, цифре, _ или -.';

  @override
  String get connectPassword => 'Лозинка';

  @override
  String get connectPasswordHint => 'Најмање 12 знакова';

  @override
  String get connectHidePassword => 'Сакриј лозинку';

  @override
  String get connectShowPassword => 'Прикажи лозинку';

  @override
  String get connectConfirmPassword => 'Потврдите лозинку';

  @override
  String get connectConfirmPasswordHint => 'Поновите лозинку';

  @override
  String get connectSetupToken => 'Код за подешавање';

  @override
  String get connectSetupTokenHint =>
      'Обавезан, осим при повезивању преко loopback адресе';

  @override
  String get connectUrlRequired => 'Унесите адресу сервера.';

  @override
  String get connectUrlInvalid =>
      'Унесите пун URL, нпр. https://chat.example.org';

  @override
  String get connectUrlOriginOnly =>
      'Унесите само адресу сервера, без путање, нпр. https://chat.example.org';

  @override
  String get connectUrlHttpsRequired =>
      'Veritra захтева HTTPS. Користите https:// адресу сервера.';

  @override
  String get connectUrlLoopbackOnly =>
      'Користите https://, или http:// само за овај рачунар (localhost или 127.0.0.1).';

  @override
  String get connectPasswordRequired => 'Унесите лозинку.';

  @override
  String get connectModeOwnerTitle => 'Направите налог власника';

  @override
  String get connectModeSignInTitle => 'Пријавите се';

  @override
  String get connectModeJoinTitle => 'Придружите се уз позивницу';

  @override
  String get connectModeLinkTitle => 'Повежите овај уређај';

  @override
  String get connectModeOwnerDetail =>
      'Само при првом покретању: направите налог власника на новом серверу који сами хостујете.';

  @override
  String get connectModeSignInDetail =>
      'Пријавите се лозинком на уређају који је већ повезан са вашим налогом.';

  @override
  String get connectModeJoinDetail =>
      'Регистрација је могућа само уз позивницу. Унесите код позивнице који сте добили од администратора.';

  @override
  String get connectModeLinkDetail =>
      'Унесите код за повезивање генерисан на постојећем уређају (Подешавања → Повежи нови уређај).';

  @override
  String get connectNotDeviceLinkQr =>
      'То није Veritra QR код за повезивање уређаја.';

  @override
  String get connectOriginFilled =>
      'Адреса сервера је попуњена. Проверите је пре него што наставите.';

  @override
  String get connectConfirmServerTitle => 'Потврдите сервер';

  @override
  String connectConfirmServerMessage(String origin) {
    return 'Овај QR код предлаже $origin. Апликација ће ипак проверити сервер пре него што га употреби. Наставити са овом HTTPS адресом?';
  }

  @override
  String get connectUseOrigin => 'Повежи';

  @override
  String get connectSubmitOwner => 'Направи власника';

  @override
  String get connectSubmitSignIn => 'Пријави се';

  @override
  String get connectSubmitJoin => 'Придружи се уз позивницу';

  @override
  String get connectSubmitLink => 'Додај овај телефон';

  @override
  String get connectTagline =>
      'Самостално хостована размена порука, шифрована с краја на крај';

  @override
  String get connectStepBack => 'Назад';

  @override
  String get welcomeHaveInvite => 'Имам позивницу';

  @override
  String get welcomeHaveAccount => 'Већ имам налог';

  @override
  String get welcomeSetUpServer => 'Направи први налог власника';

  @override
  String get welcomeSetUpServerDetail => 'Ваш Veritra сервер мора већ да ради.';

  @override
  String get welcomeAccountTitle => 'Како желите да се пријавите?';

  @override
  String get welcomeNewDeviceTitle => 'Ово је нов уређај';

  @override
  String get welcomeNewDeviceDetail =>
      'Додајте га помоћу уређаја који већ користите.';

  @override
  String get welcomeSignedInBeforeTitle => 'Већ користим овај уређај';

  @override
  String get welcomeSignedInBeforeDetail =>
      'Пријавите се корисничким именом и лозинком.';

  @override
  String get welcomeLostDevicesTitle => 'Немам више ниједан уређај';

  @override
  String get welcomeLostDevicesDetail =>
      'Вратите се помоћу лозинке и кључа за опоравак.';

  @override
  String get qrScanLinkTitle => 'Скенирај QR код за повезивање';

  @override
  String get qrToggleTorch => 'Укључи или искључи лампу';

  @override
  String get qrSwitchCamera => 'Промени камеру';

  @override
  String get qrPointCamera =>
      'Усмерите камеру ка QR коду на постојећем уређају (Подешавања → Повежи нови уређај).';

  @override
  String get qrPointCameraInvite => 'Усмерите камеру ка QR коду позивнице.';

  @override
  String get qrPermissionDenied =>
      'Veritra треба камеру за скенирање. Дозволите је у Подешавањима или унесите код ручно.';

  @override
  String get qrUnsupported =>
      'Овај уређај не може да скенира QR кодове. Ручно унесите код за повезивање.';

  @override
  String get qrCameraFailed =>
      'Камера није могла да се покрене. Ручно унесите код за повезивање.';

  @override
  String get qrEnterManually => 'Унеси код ручно';

  @override
  String get qrOpenSettings => 'Отвори подешавања';

  @override
  String get qrOpenSettingsFailed =>
      'Подешавања нису могла да се отворе. Дозволите камеру за Veritra у подешавањима уређаја.';

  @override
  String get newConversationTitle => 'Нови разговор';

  @override
  String get newConversationDirect => 'Директна порука';

  @override
  String get newConversationGroup => 'Група';

  @override
  String get newConversationGroupName => 'Назив групе';

  @override
  String get newConversationWho => 'Коме желите да пишете?';

  @override
  String get newConversationAddMembers => 'Додај чланове';

  @override
  String get newConversationStartDm => 'Порука';

  @override
  String get newConversationCreateGroup => 'Направи групу';

  @override
  String get newConversationPickPerson => 'Прво изаберите особу којој пишете.';

  @override
  String get newConversationAddOneMember => 'Додајте бар још једног члана.';

  @override
  String get blockedEmptyTitle => 'Нема блокираних налога';

  @override
  String get blockedEmptyMessage =>
      'Блокирајте налог из директне поруке да би сервер престао да вам доставља поруке тог налога.';

  @override
  String get blockedLabel => 'Блокиран';

  @override
  String blockedOn(String date) {
    return 'Блокиран $date';
  }

  @override
  String get blockedUnblock => 'Деблокирај';

  @override
  String blockedUnblocked(String label) {
    return 'Налог $label је деблокиран.';
  }

  @override
  String blockedUnblockFailed(String label) {
    return 'Деблокирање налога $label није успело.';
  }

  @override
  String get blockedLoadFailed => 'Учитавање блокираних налога није успело';

  @override
  String get commonRetry => 'Покушај поново';

  @override
  String get accountPickerHelper =>
      'Унесите тачно корисничко име или налепите ИД налога (acct_…).';

  @override
  String get accountPickerKnown => 'Људи које знате';

  @override
  String get accountPickerNoMatch =>
      'Није пронађен налог са тачно тим корисничким именом.';

  @override
  String get searchHint => 'Претражите заједнице, канале или @корисничко име…';

  @override
  String get searchClear => 'Обриши претрагу';

  @override
  String get searchLookUpAccount => 'Потражите @корисничко име';

  @override
  String get searchIntroTitle => 'Претражите људе и заједнице';

  @override
  String get searchIntroMessage =>
      'Заједнице и канали се проналазе на овом уређају док куцате. Да бисте пронашли особу, унесите @ и њено тачно корисничко име, па притисните Enter: на сервер се шаље само то. Садржај порука је шифрован с краја на крај и на серверу се никада не може претраживати.';

  @override
  String get searchNoResultsTitle => 'Нема резултата';

  @override
  String get searchNoResultsMessage =>
      'Ништа се не подудара. Да бисте пронашли особу, унесите @ и њено тачно корисничко име. Могу се пронаћи само заједнице и канали чије називе овај уређај има.';

  @override
  String get searchNoOpenChannel => 'Још нема канала који можете да отворите';

  @override
  String get searchTypeConversation => 'Разговор';

  @override
  String get searchTypeCommunity => 'Заједница';

  @override
  String get searchTypeChannel => 'Канал';

  @override
  String get searchTypeAccount => 'Налог';

  @override
  String get searchHeadingCommunities => 'Заједнице';

  @override
  String get searchHeadingChannels => 'Канали';

  @override
  String get searchHeadingConversations => 'Разговори';

  @override
  String searchUnblockAccount(String label) {
    return 'Деблокирај $label';
  }

  @override
  String searchBlockAccount(String label) {
    return 'Блокирај $label';
  }

  @override
  String searchBlocked(String label) {
    return 'Налог $label је блокиран.';
  }

  @override
  String get searchBlockConfirm => 'Блокирај';

  @override
  String get searchBlockFailed => 'Блокирање није могло да се ажурира.';

  @override
  String get inviteCreateSection => 'Направите позивницу';

  @override
  String get inviteMaxUses => 'Највише коришћења';

  @override
  String inviteMaxUsesOption(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '$countString';
  }

  @override
  String get inviteExpires => 'Истиче';

  @override
  String durationDays(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString дана',
      few: '$countString дана',
      one: '$countString дан',
    );
    return '$_temp0';
  }

  @override
  String get inviteCreate => 'Направи позивницу';

  @override
  String get inviteEmptyTitle => 'Још нема позивница';

  @override
  String get inviteEmptyMessage =>
      'Кодови позивница које направите појављују се овде. Делите их преко безбедног канала.';

  @override
  String get inviteLoadFailed =>
      'Ваше позивнице нису могле да се учитају. Проверите везу и покушајте поново.';

  @override
  String get inviteYourInvites => 'Ваше позивнице';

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

    return 'Искоришћено $usesString од $maxUsesString';
  }

  @override
  String inviteUsedOf(int uses, int maxUses) {
    final intl.NumberFormat usesNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String usesString = usesNumberFormat.format(uses);
    final intl.NumberFormat maxUsesNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String maxUsesString = maxUsesNumberFormat.format(maxUses);

    return '$usesString од $maxUsesString искоришћено';
  }

  @override
  String inviteUsedUnlimited(int uses) {
    final intl.NumberFormat usesNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String usesString = usesNumberFormat.format(uses);

    return '$usesString искоришћено';
  }

  @override
  String get inviteNeverExpires => 'Никада не истиче';

  @override
  String inviteExpiresAt(String time) {
    return 'Истиче $time';
  }

  @override
  String inviteExpiresIn(String time) {
    return 'Истиче за $time';
  }

  @override
  String get inviteExpired => 'Истекла';

  @override
  String get inviteActions => 'Радње за позивницу';

  @override
  String get inviteCodeCopied => 'Код позивнице је копиран.';

  @override
  String get inviteCopyCode => 'Копирај код';

  @override
  String get inviteCopyLink => 'Копирај линк';

  @override
  String get inviteLinkCopied => 'Линк позивнице је копиран.';

  @override
  String get inviteShowQr => 'Прикажи QR код';

  @override
  String get inviteQrTitle => 'QR код позивнице';

  @override
  String get inviteQrHint =>
      'На новом телефону отворите Veritra, додирните „Имам позивницу“ и скенирајте овај код.';

  @override
  String get profileThisInstance => 'овај сервер';

  @override
  String get profileTitle => 'Профил';

  @override
  String get profileYourAccount => 'Ваш налог';

  @override
  String get profileDisplaySection => 'Приказно име и слика';

  @override
  String get profileDisplayNameLabel => 'Приказно име';

  @override
  String get profileDisplayNameHint =>
      'Како вас виде људи са којима разговарате';

  @override
  String get profileDisplayHelp =>
      'Име и слику виде само људи са којима делите разговор. Сервер их не може прочитати.';

  @override
  String get profileEditTile => 'Име и слика';

  @override
  String get profileEditTitle => 'Име и слика';

  @override
  String get profilePhotoChoose => 'Изабери слику';

  @override
  String get profilePhotoRemove => 'Уклони слику';

  @override
  String get profilePhotoUnusable =>
      'Ова слика се не може користити. Пробајте другу.';

  @override
  String get profileSave => 'Сачувај';

  @override
  String get profileSaved => 'Сачувано';

  @override
  String get profileSaveConflict =>
      'Овај профил је промењен на другом уређају. Покушајте поново за тренутак.';

  @override
  String get profileSaveInvalid => 'То име или слика се не могу користити.';

  @override
  String profileNameTooLong(int max) {
    return 'Највише $max знакова.';
  }

  @override
  String get profileNameInvalid =>
      'Користите слова и бројеве; без контролних знакова и знакова смера.';

  @override
  String get groupProfileTitle => 'Назив и слика групе';

  @override
  String get groupProfileNameLabel => 'Назив групе';

  @override
  String get groupProfileHelp =>
      'Чланови ове групе виде њено име и слику. Сервер их не може прочитати.';

  @override
  String get profileBlockNote =>
      'У групама које делите можда и даље виде ваш профил.';

  @override
  String get profileSectionIdentity => 'Идентитет';

  @override
  String get profileSectionAdvanced => 'Напредно';

  @override
  String get profileNotAvailable => 'Није доступно';

  @override
  String get profileCurrentDevice => 'Тренутни уређај';

  @override
  String get profileInstanceRole => 'Улога на серверу';

  @override
  String get profileSectionEncryption => 'Шифровање';

  @override
  String get profileEncryptionPending =>
      'Идентитет за шифровање још није спреман';

  @override
  String get profileEncryptionPendingDetail =>
      'Провера безбедносног броја и измена профила остају недоступне док не буде објављен механизам за шифровање који је прошао ревизију.';

  @override
  String profileCopyLabel(String label) {
    return 'Копирај: $label';
  }

  @override
  String get navChats => 'Ћаскања';

  @override
  String get navCommunities => 'Заједнице';

  @override
  String get shellNoConversationTitle => 'Није изабран ниједан разговор';

  @override
  String get shellNoConversationMessage =>
      'Изаберите разговор са листе да бисте га читали овде.';

  @override
  String get shellRestoring => 'Враћање овог уређаја…';

  @override
  String get shellResetTitle => 'Ресетовати овај уређај?';

  @override
  String get shellResetMessage =>
      'Овај уређај ће бити празан и мора поново да се повеже. Његове тренутне поруке овде остају нечитљиве; склањају се у страну, а не бришу, за случај да се кључ врати.';

  @override
  String get shellResetConfirm => 'Ресетуј';

  @override
  String get shellRecoveryTitle => 'Потребан је опоравак уређаја';

  @override
  String get shellRecoveryFallback =>
      'Овом уређају је потребна пажња пре него што може да се користи.';

  @override
  String get shellRetryRestore => 'Поново покушај враћање';

  @override
  String get shellContinueToSignIn => 'Настави на пријаву';

  @override
  String get shellResetDevice => 'Ресетуј овај уређај';

  @override
  String get communityNew => 'Нова заједница';

  @override
  String get communityJoinAction => 'Придружи се';

  @override
  String get communityNewAction => 'Нова';

  @override
  String get communityEmptyTitle => 'Још нема заједница';

  @override
  String get communityEmptyMessage =>
      'Направите заједницу да окупите људе око заједничких канала — подразумевано приватно, свуда шифровано.';

  @override
  String get communityOtherChannels => 'Други канали у којима сте';

  @override
  String get communityChannelSubtitle => 'Канал заједнице';

  @override
  String get communityName => 'Назив заједнице';

  @override
  String communityNewChannelIn(String community) {
    return 'Нови канал у заједници $community';
  }

  @override
  String get communityChannelName => 'Назив канала';

  @override
  String get communityNoChannels => 'Још нема канала';

  @override
  String communityChannelCount(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString канала',
      few: '$countString канала',
      one: '$countString канал',
    );
    return '$_temp0';
  }

  @override
  String get communityNewChannel => 'Нови канал';

  @override
  String communityActionsTooltip(String community) {
    return 'Радње за $community';
  }

  @override
  String get communityNoChannelsHint => 'Користите + да направите први.';

  @override
  String get communityPlaceholderName => 'Заједница';

  @override
  String get channelPlaceholderName => 'Канал';

  @override
  String get channelPrivatePlaceholderName => 'Приватни канал';

  @override
  String get communityInfoEditFailed =>
      'Није могуће сачувати податке. Покушајте поново.';

  @override
  String get communityEditInfo => 'Уреди заједницу';

  @override
  String get channelEditInfo => 'Уреди канал';

  @override
  String get channelTopic => 'Тема';

  @override
  String get channelEditFailed => 'Канал није сачуван. Покушајте поново.';

  @override
  String get channelSave => 'Сачувај';

  @override
  String get channelEditNotAllowed =>
      'Овде више не можете да сачувате измене, јер се ваша улога или налог променио.';

  @override
  String get communityNotMember => 'Још нисте члан';

  @override
  String get backupIntro =>
      'Резервна копија садржи кључеве и историју порука овог уређаја, шифроване на овом уређају. Сервер је чува, али не може да је прочита. За враћање на новом уређају потребан је код за опоравак који се приказује када је направите.';

  @override
  String get backupSectionStatus => 'Статус';

  @override
  String get backupNone => 'Још нема резервне копије са овог уређаја';

  @override
  String backupLast(String time) {
    return 'Последња резервна копија: $time';
  }

  @override
  String get backupReplacesPrevious =>
      'Нова резервна копија замењује претходну и њен код.';

  @override
  String get backupMake => 'Направи резервну копију';

  @override
  String get backupMakeNew => 'Направи нову резервну копију';

  @override
  String get backupSaveCodeTitle => 'Сачувајте код за опоравак';

  @override
  String get backupSaveCodeMessage =>
      'Свако ко има овај код може да врати ваше поруке. Чувајте га на безбедном месту, ван мреже. Приказује се само сада и престаје да ради када се искористи или када направите нову резервну копију.';

  @override
  String get commonCopy => 'Копирај';

  @override
  String get backupSavedIt => 'Код је на сигурном';

  @override
  String get backupRestoreMessage =>
      'Ваше поруке и подешавања враћају се на овај уређај. Резервна копија не садржи пријаву, па се овај уређај затим придружује вашем налогу као нови уређај.';

  @override
  String get backupRecoveryCode => 'Код за опоравак';

  @override
  String get backupRestore => 'Врати';

  @override
  String get deviceLinkTitle => 'Повежи уређај';

  @override
  String get deviceLinkIntro =>
      'Додајте нови телефон или рачунар свом налогу у три корака. На новом уређају отворите Veritra и изаберите Повежите овај уређај.';

  @override
  String get deviceLinkCreate => 'Направи везу';

  @override
  String get deviceLinkCreateNew => 'Направи нову везу';

  @override
  String get deviceLinkQrSemantics =>
      'QR код са везом за повезивање уређаја. Скенирајте га новим уређајем.';

  @override
  String get deviceLinkQrHint =>
      'Скенирајте га апликацијом Veritra на новом уређају или унесите код за повезивање испод.';

  @override
  String get deviceLinkStatusLabel => 'СТАТУС';

  @override
  String deviceLinkState(String state) {
    String _temp0 = intl.Intl.selectLogic(
      state,
      {
        'pending': 'на чекању',
        'claimed': 'преузето',
        'approved': 'одобрено',
        'expired': 'истекло',
        'other': '$state',
      },
    );
    return '$_temp0';
  }

  @override
  String get deviceLinkClaimedBy => 'Преузео уређај';

  @override
  String get deviceLinkRefreshStatus => 'Освежи статус';

  @override
  String get deviceLinkApproveDevice => 'Одобри уређај';

  @override
  String get deviceLinkApprove => 'Одобри';

  @override
  String get deviceLinkApproveHint =>
      'Нови уређај сада приказује осмоцифрени код. Унесите га овде.';

  @override
  String get deviceLinkApproveWarning =>
      'Никада не користите код који вам је неко послао или прочитао. Унесите само код који сами видите на екрану новог уређаја.';

  @override
  String get deviceLinkCodeField => 'Код са новог уређаја';

  @override
  String get deviceLinkCompareTitle => 'Унесите код са новог уређаја';

  @override
  String get deviceLinkStepScan => 'Скенирај';

  @override
  String get deviceLinkStepCompare => 'Упореди';

  @override
  String get deviceLinkStepDone => 'Готово';

  @override
  String deviceLinkStepOf(int step, String name) {
    return 'Корак $step од 3: $name';
  }

  @override
  String get deviceLinkScanTitle => 'Скенирајте овај код новим уређајем';

  @override
  String deviceLinkExpiresAt(String time) {
    return 'Овај код важи до $time.';
  }

  @override
  String get deviceLinkWaitingClaim =>
      'Чека се нови уређај. Овај екран се сам освежава.';

  @override
  String get deviceLinkCannotScan => 'Не можете да скенирате?';

  @override
  String get deviceLinkTypeCodeHint =>
      'На новом уређају изаберите унос кода за повезивање, па унесите овај:';

  @override
  String deviceLinkNewDevice(String name) {
    return 'Нови уређај: $name';
  }

  @override
  String get deviceLinkChecking =>
      'Нови уређај се проверава. Ако се ово не промени, покушајте поново.';

  @override
  String get deviceLinkDoneTitle => 'Нови уређај је повезан';

  @override
  String get deviceLinkDoneDetail =>
      'Историја разговора се шифрована копира на њега. Држите оба уређаја на мрежи док се не заврши.';

  @override
  String get deviceLinkEndedHere =>
      'Ова веза је истекла. Направите нову да бисте повезали уређај.';

  @override
  String get deviceLinkUnavailableHere =>
      'Повезивање уређаја није доступно у овој верзији.';

  @override
  String get deviceLinkAlreadyPending =>
      'На овом уређају већ чека веза уређаја. Прво је проверите или откажите.';

  @override
  String get deviceLinkRecoveryInProgress =>
      'На овом уређају чека опоравак налога, па се уређај не може повезати овде док се не заврши или откаже.';

  @override
  String get deviceLinkEnded =>
      'Ова веза је отказана или је истекла. Затражите нову са свог другог уређаја.';

  @override
  String get deviceLinkApprovalInvalid =>
      'То одобрење није могло да се провери, па уређај није повезан. Направите нову везу на свом другом уређају и покушајте поново.';

  @override
  String get deviceLinkCodeMismatch =>
      'Тај код се не поклапа са оним на новом уређају. Проверите га и покушајте поново.';

  @override
  String get deviceLinkRefreshFirst =>
      'Прво освежите статус, а затим одобрите уређај.';

  @override
  String get deviceLinkCancelWaiting => 'Откажи ову везу';

  @override
  String get deviceLinkWaitingApproval =>
      'Чека се да ваш други уређај одобри. Овај екран се сам освежава.';

  @override
  String get deviceLinkWaitingCode =>
      'Чека се ваш други уређај. Код за потврду ће се ускоро појавити овде.';

  @override
  String get deviceLinkCommitmentMismatch =>
      'Провера везе са вашег другог уређаја се није поклопила, па уређај није повезан. Направите нову везу на свом другом уређају и покушајте поново.';

  @override
  String get historyCopySendWorking => 'Шаље се ваша историја на нови уређај…';

  @override
  String get historyCopySendWaiting =>
      'Ваша историја је спремна. Чека се да је нови уређај прими.';

  @override
  String get historyCopyReceiveWorking =>
      'Прима се ваша историја са другог уређаја…';

  @override
  String get historyCopyReceiveWaiting =>
      'Чека се да ваш други уређај пошаље историју. Оставите га на мрежи.';

  @override
  String get historyCopyFailed =>
      'Копирање ваше историје није завршено. Покушаће се поново.';

  @override
  String get historyCopyEnded =>
      'Копирање ваше историје је заустављено. Поново повежите уређај да бисте је копирали.';

  @override
  String get bannerQueued =>
      'Поруке које шаљете остају у реду чекања на овом уређају.';

  @override
  String get bannerReconnecting => 'Поновно повезивање са сервером…';

  @override
  String bannerLastSynced(String time) {
    return 'Последња синхронизација: $time.';
  }

  @override
  String bannerOfflineSemantics(String detail) {
    return 'Ван мреже. $detail';
  }

  @override
  String bannerConnectingSemantics(String detail) {
    return 'Повезивање са сервером. $detail';
  }

  @override
  String get bannerOffline => 'Ван мреже';

  @override
  String get bannerConnecting => 'Повезивање…';

  @override
  String get bannerPaused => 'Поруке су паузиране';

  @override
  String noticesMore(int count) {
    return 'још $count';
  }

  @override
  String get noticesShowFewer => 'Прикажи мање';

  @override
  String get bannerTryAgain => 'Покушај поново';

  @override
  String get bannerRelink => 'Поново повежи овај уређај';

  @override
  String get bannerRestoreBackup => 'Врати из резервне копије';

  @override
  String get bannerRelinkTitle => 'Поново повезати овај уређај?';

  @override
  String get bannerRelinkMessage =>
      'Ово одјављује овај уређај и брише његове поруке и кључеве за шифровање. После тога га поново повежите са другог уређаја. Поруке које постоје само на овом уређају не могу се повратити.';

  @override
  String get bannerRelinkConfirm => 'Избриши и одјави';

  @override
  String get attachmentPickUnavailable =>
      'На овом уређају није могуће бирати датотеке.';

  @override
  String get attachmentSendTitle => 'Послати ову датотеку?';

  @override
  String attachmentSendMessage(String name, String size) {
    return 'Датотека $name ($size) се шифрује на овом уређају пре отпремања. Сви у овом разговору могу да је отворе.';
  }

  @override
  String get attachmentSend => 'Пошаљи';

  @override
  String get attachmentSendFailed => 'Датотека није могла да се пошаље.';

  @override
  String get attachmentDemoImagesOnly =>
      'У демо верзији на овом уређају могу да се отварају само слике.';

  @override
  String attachmentSaved(String fileName) {
    return 'Сачувано: $fileName.';
  }

  @override
  String get attachmentDownloadFailed =>
      'Датотека није могла да се преузме или дешифрује.';

  @override
  String attachmentImageSemantics(String fileName, String size) {
    return 'Слика $fileName, $size';
  }

  @override
  String attachmentFileSemantics(String fileName, String size) {
    return 'Датотека $fileName, $size';
  }

  @override
  String get attachmentSave => 'Сачувај';

  @override
  String get attachmentImageFailed =>
      'Слика није могла да се преузме или дешифрује.';

  @override
  String get attachmentImageUnshowable => 'Ова слика не може да се прикаже.';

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
  String get chatListSearch => 'Претрага';

  @override
  String get chatListNewChat => 'Ново ћаскање';

  @override
  String get chatListEmptyTitle => 'Још нема разговора';

  @override
  String get chatListEmptyMessage =>
      'Започните директну поруку или направите групу. Све је шифровано с краја на крај.';

  @override
  String get chatListStartChat => 'Започни ћаскање';

  @override
  String get chatListInviteSomeone => 'Позови некога';

  @override
  String get chatListArchivedEmptyTitle => 'Нема архивираних ћаскања';

  @override
  String get chatListArchivedEmptyMessage =>
      'Ћаскања која архивирате чувају се овде, ван главне листе.';

  @override
  String get chatListUnmute => 'Укључи обавештења';

  @override
  String get chatListMute => 'Искључи обавештења';

  @override
  String get chatListDetails => 'Детаљи разговора';

  @override
  String get chatListMuted => 'Утишано';

  @override
  String chatPreviewYou(String text) {
    return 'Ви: $text';
  }

  @override
  String chatPreviewFrom(String name, String text) {
    return '$name: $text';
  }

  @override
  String get chatPreviewPhoto => 'Фотографија';

  @override
  String get chatPreviewVoiceNote => 'Гласовна порука';

  @override
  String get chatPreviewPoll => 'Анкета';

  @override
  String chatListDisappearingAfter(String duration) {
    return 'Нестајуће поруке: $duration';
  }

  @override
  String chatListUnreadSpoken(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString непрочитаних порука',
      few: '$countString непрочитане поруке',
      one: '$countString непрочитана порука',
    );
    return '$_temp0';
  }

  @override
  String get navUnreadMessages => 'Непрочитане поруке';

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
  String get conversationGroupChat => 'Групно ћаскање';

  @override
  String get conversationPrivateGroup => 'Приватна група';

  @override
  String get conversationEncrypted => 'Шифровано';

  @override
  String conversationDisappearing(String duration) {
    return 'Нестајуће ($duration)';
  }

  @override
  String durationHours(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString сати',
      few: '$countString сата',
      one: '$countString сат',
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
      other: '$countString минута',
      few: '$countString минута',
      one: '$countString минут',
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
      other: '$countString секунди',
      few: '$countString секунде',
      one: '$countString секунда',
    );
    return '$_temp0';
  }

  @override
  String durationChipDays(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '$countString д';
  }

  @override
  String durationChipHours(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '$countString ч';
  }

  @override
  String durationChipMinutes(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '$countString мин';
  }

  @override
  String get safetyMarkTitle => 'Означити као верификовано?';

  @override
  String get safetyMarkMessage =>
      'Урадите ово само након што сте број упоредили са другом особом уживо или у позиву у који имате поверења. Обоје морате да видите потпуно истих шездесет цифара.';

  @override
  String get safetyTheyMatch => 'Подударају се';

  @override
  String get safetySaveFailed =>
      'Верификација није могла да се сачува. Покушајте поново.';

  @override
  String get safetyScanTitle => 'Скенирај безбедносни код';

  @override
  String get safetyReadFailed =>
      'Безбедносни број није могао да се прочита. Покушајте поново.';

  @override
  String get safetyMismatchTitle => 'Кодови се не подударају';

  @override
  String get safetyMismatchMessage =>
      'Ово није исти безбедносни код. Проверите да ли сте скенирали код за овај разговор и да ли су оба уређаја примила најновије поруке, па покушајте поново. Ако се и даље не подудара, не сматрајте овај разговор верификованим.';

  @override
  String get commonOk => 'У реду';

  @override
  String get safetyCodesMatch => 'Кодови се подударају.';

  @override
  String get safetyCodesMatchVerified =>
      'Кодови се подударају. Означено као верификовано.';

  @override
  String get safetyTitle => 'Безбедносни број';

  @override
  String get safetyGroupIntro =>
      'Упоредите овај број са осталим члановима да бисте били сигурни да нико други не може да чита овај разговор.';

  @override
  String safetyPeerIntro(String peer) {
    return 'Упоредите овај број са корисником $peer да бисте били сигурни да нико други не може да чита ваш разговор.';
  }

  @override
  String get safetyUnavailable => 'Безбедносни број није доступан';

  @override
  String get safetyUnavailableDetail =>
      'Овај уређај се још није придружио шифрованој групи или стање његове групе није могло да се прочита.';

  @override
  String safetyDigitsSemantics(String groups) {
    return 'Безбедносни број, дванаест група од по пет цифара: $groups';
  }

  @override
  String get safetyQrSemantics =>
      'QR код овог безбедносног броја. Друга особа може да га скенира ради поређења.';

  @override
  String get safetyVerifiedDetail => 'Верификовали сте овај број.';

  @override
  String get safetyChangedDetail =>
      'Откако сте верификовали, у овом разговору је неки уређај додат, уклоњен или замењен. Поново упоредите нови број.';

  @override
  String get safetyChangedWhileComparing =>
      'Безбедносни број се променио док сте га упоређивали, па ништа није сачувано. Поново упоредите нови број.';

  @override
  String get safetyUnverifiedDetail => 'Још није верификовано.';

  @override
  String get safetyVerified => 'Верификовано';

  @override
  String get safetyChanged => 'Промењено';

  @override
  String get safetyUnverified => 'Није верификовано';

  @override
  String get safetyScanTheirCode => 'Скенирај код друге особе';

  @override
  String get safetyMarkVerified => 'Означи као верификовано';

  @override
  String get safetyHowTitle => 'Како упоређујете?';

  @override
  String get safetyTogether => 'Заједно смо';

  @override
  String get safetyTogetherDetail => 'Скенирајте кодове једно другом.';

  @override
  String get safetyOnCall => 'У позиву смо';

  @override
  String get safetyOnCallDetail => 'Прочитајте број наглас једно другом.';

  @override
  String get safetyTogetherSteps =>
      'Нека скенирају овај код својим телефоном, а затим ви скенирајте њихов.';

  @override
  String get safetyTogetherNoCamera =>
      'Нека скенирају овај код својим телефоном или упоредите бројеве испод.';

  @override
  String get safetyCompareByEye =>
      'Или упоредите бројеве група по група. Свака група мора бити иста:';

  @override
  String get safetyCallSteps =>
      'Наизменично читајте групе наглас, ред по ред. Свака група мора бити иста. Тек тада означите број као верификован.';

  @override
  String get safetyOtherWay => 'Упореди на други начин';

  @override
  String get detailsNotFound => 'Разговор није пронађен.';

  @override
  String get detailsConversationIdLabel => 'ИД РАЗГОВОРА';

  @override
  String get detailsCopyId => 'Копирај ИД';

  @override
  String get detailsConversationId => 'ИД разговора';

  @override
  String get detailsCreatedLabel => 'НАПРАВЉЕН';

  @override
  String get detailsMuteDetail =>
      'Зауставља push обавештења за овај разговор. Поруке и даље стижу и рачунају се као непрочитане.';

  @override
  String get detailsActionMute => 'Утишај';

  @override
  String get detailsActionUnmute => 'Укључи';

  @override
  String get detailsActionCall => 'Позови';

  @override
  String get detailsSectionMembers => 'Чланови';

  @override
  String get communityTabInvites => 'Позивнице';

  @override
  String get communityTabRequests => 'Захтеви';

  @override
  String get detailsSectionAdvanced => 'Напредно';

  @override
  String get detailsLoadingMembers => 'Учитавање чланова…';

  @override
  String get detailsMembersUnavailable => 'Списак чланова није доступан';

  @override
  String get detailsMembersUnavailableDetail =>
      'Сервер није вратио списак чланова за овај разговор.';

  @override
  String get detailsAddMember => 'Додај члана';

  @override
  String get detailsAddMemberDetail => 'Пронађите налог по корисничком имену';

  @override
  String get detailsAddMemberNoPermission => 'Потребна је дозвола модератора';

  @override
  String get detailsMembershipNote =>
      'Ово је евиденција чланства на серверу. Шифрована достава прати засебно ажурирање групе, па промена овде сама по себи није доказ о томе ко може да дешифрује нове поруке.';

  @override
  String get detailsSafetyDetail =>
      'Упоредите га са другим члановима да бисте проверили да нико не пресреће овај разговор.';

  @override
  String get detailsLeaveDm => 'Напусти овај разговор';

  @override
  String get detailsLeave => 'Напусти разговор';

  @override
  String get detailsLeaveDetail =>
      'Престајете да примате нове поруке. Поруке које су већ на уређајима других чланова се не бришу.';

  @override
  String get detailsSectionDisappearing => 'Нестајуће поруке';

  @override
  String get detailsDisappearingNote =>
      'Када је ово подешено, поруке послате од тада бришу се са сервера након овог временског периода. Постојеће поруке задржавају тајмер са којим су послате.';

  @override
  String get detailsRetentionLocked =>
      'Ово могу да мењају само власник, администратор или модератор овог ћаскања.';

  @override
  String get detailsRetentionLockedDm =>
      'Ово може да мења само особа која је започела ово ћаскање.';

  @override
  String get detailsRetentionOff => 'Искључено';

  @override
  String detailsRemoveTitle(String label) {
    return 'Уклонити $label?';
  }

  @override
  String get detailsRemoveMessage =>
      'Тај налог престаје да прима нове поруке у овом разговору. Поруке које је већ примио остају на његовом уређају, а шифрована достава се мења тек када се ажурирање групе потврди.';

  @override
  String get detailsRemoveConfirm => 'Уклони';

  @override
  String detailsRemoved(String label) {
    return 'Налог $label је уклоњен из разговора.';
  }

  @override
  String detailsRemoveFailed(String label) {
    return 'Уклањање налога $label није успело.';
  }

  @override
  String get detailsLeaveTitle => 'Напустити разговор?';

  @override
  String get detailsLeaveMessage =>
      'Престајете да примате нове поруке, а разговор се уклања са овог уређаја. Поруке које су други чланови већ примили се не бришу.';

  @override
  String get detailsLeaveConfirm => 'Напусти';

  @override
  String get detailsRetentionOffMessage =>
      'Нове поруке више неће нестајати. Поруке које већ имају тајмер задржавају га.';

  @override
  String detailsRetentionOnMessage(String duration) {
    return 'Поруке послате од сада биће обрисане са сервера $duration након слања. Постојеће поруке се не мењају.';
  }

  @override
  String get detailsRetentionOffTitle => 'Искључити нестајуће поруке?';

  @override
  String detailsRetentionOnTitle(String duration) {
    return 'Подесити нестајање на $duration?';
  }

  @override
  String get detailsApply => 'Примени';

  @override
  String get detailsAdd => 'Додај';

  @override
  String detailsMemberAdded(String label) {
    return 'Налог $label је додат у разговор. Шифрована достава почиње када се ажурирање групе потврди.';
  }

  @override
  String get roleOwner => 'Власник';

  @override
  String get roleAdmin => 'Администратор';

  @override
  String get roleModerator => 'Модератор';

  @override
  String get roleMember => 'Члан';

  @override
  String get memberServiceLabel => 'Сервис';

  @override
  String senderServiceLabel(String name) {
    return '$name (сервис)';
  }

  @override
  String get detailsYou => 'Ви';

  @override
  String detailsJoined(String date) {
    return 'Члан од $date';
  }

  @override
  String detailsRemoveMember(String label) {
    return 'Уклони $label';
  }

  @override
  String get detailsBlockedDetail =>
      'Поруке тог налога су скривене за овај налог док га не деблокирате.';

  @override
  String get detailsBlockDetail =>
      'Сервер престаје да доставља поруке тог налога вашем налогу. Тај налог о томе неће бити обавештен, а поруке које су већ на вашим уређајима остају.';

  @override
  String get chatStatusMuted => 'Утишано';

  @override
  String get chatNoConversationMessage =>
      'Изаберите разговор са листе ћаскања.';

  @override
  String get chatEmptyTitle => 'Још нема порука';

  @override
  String get chatEmptyMessageDm => 'Само ви двоје можете ово да читате.';

  @override
  String get chatEmptyMessageGroup => 'Само чланови могу ово да читају.';

  @override
  String get chatNoticeEncryptedDm =>
      'Поруке овде су шифроване с краја на крај. Само ви двоје можете да их читате.';

  @override
  String get chatNoticeEncryptedGroup =>
      'Поруке овде су шифроване с краја на крај. Само чланови могу да их читају.';

  @override
  String get chatJumpToLatest => 'Иди на најновије';

  @override
  String chatReact(String reaction) {
    return 'Реагуј: $reaction';
  }

  @override
  String get chatReply => 'Одговори';

  @override
  String get chatCopyText => 'Копирај текст';

  @override
  String get chatSelectText => 'Изабери текст';

  @override
  String get chatEdit => 'Измени';

  @override
  String get chatDeleteForEveryone => 'Избриши за све';

  @override
  String get chatDeleteTitle => 'Избрисати за све?';

  @override
  String get chatDeleteMessage =>
      'Уређаји чланова уклањају текст. Сервер га никада није имао.';

  @override
  String get chatDelete => 'Избриши';

  @override
  String get chatEditEmpty =>
      'Унесите нови текст или уместо тога избришите поруку.';

  @override
  String get chatEditTitle => 'Измени поруку';

  @override
  String get chatLoadFailed => 'Учитавање порука није успело';

  @override
  String get chatReplyEarlier => 'Одговор на ранију поруку';

  @override
  String get chatReplyDeleted => 'Одговор на обрисану поруку';

  @override
  String get chatLoadOlder => 'Учитај старије поруке';

  @override
  String get chatPendingSendingSemantics => 'Шифрована порука се шаље';

  @override
  String get chatPendingTerminalSemantics =>
      'Слање шифроване поруке трајно није успело. Можете је копирати или одбацити.';

  @override
  String get chatPendingFailedSemantics =>
      'Слање шифроване поруке није успело. Можете покушати поново.';

  @override
  String get chatPendingSending => 'Шаље се шифрована порука';

  @override
  String get chatPendingTerminal => 'Порука захтева пажњу';

  @override
  String get chatPendingNotSentRetry => 'Није послато · Покушај поново';

  @override
  String get chatDiscard => 'Одбаци';

  @override
  String get chatSenderYou => 'вас';

  @override
  String get chatAttachmentUnopenable => 'Овај прилог не може да се отвори.';

  @override
  String get chatMessageActions => 'Радње за поруку';

  @override
  String chatDeletedSemantics(String sender) {
    return 'Обрисана порука од $sender';
  }

  @override
  String chatUnverifiedSemantics(String time) {
    return 'Порука од пошиљаоца који није верификован, $time';
  }

  @override
  String chatMessageSemantics(String sender, String time, String text) {
    return 'Порука од $sender, $time: $text';
  }

  @override
  String chatAttachmentSemantics(String sender, String time) {
    return 'Прилог од $sender, $time';
  }

  @override
  String chatEncryptedSemantics(String sender, String time) {
    return 'Шифрована порука од $sender, $time';
  }

  @override
  String get chatMessageDeleted => 'Порука је обрисана';

  @override
  String get chatSenderUnverified =>
      'Пошиљалац није могао да се верификује. Порука је скривена.';

  @override
  String get chatMessageUnsupported =>
      'Ова порука захтева новију верзију апликације Veritra';

  @override
  String get chatMessageInvalid => 'Једна порука није могла да се прочита';

  @override
  String get chatMessageUndecryptable => 'Ова порука није могла да се откључа';

  @override
  String get chatMessageUnapprovedDevice =>
      'Сакривена је порука са уређаја који није одобрен.';

  @override
  String get chatHiddenWhatHappened => 'Шта се догодило?';

  @override
  String get chatHiddenWhatHappenedDetail =>
      'Нисмо могли да потврдимо да је ова порука стигла са једног од одобрених уређаја пошиљаоца, па остаје скривена и не може да се прикаже. Упоредите безбедносне бројеве са њим да проверите његове уређаје.';

  @override
  String get chatKeyRenewalNoAdmin =>
      'Ниједан администратор ни модератор у овом каналу не може да обнови његов кључ; замолите неког од њих да се придружи.';

  @override
  String chatSentFromRemovedDevice(String name) {
    return 'Послато са уређаја који је уклоњен са налога корисника $name';
  }

  @override
  String get chatSentFromOwnRemovedDevice =>
      'Послато са уређаја који сте уклонили';

  @override
  String chatReactionFromRemovedDevice(String reaction) {
    return '$reaction послато са уклоњеног уређаја';
  }

  @override
  String chatReactionFromFormerMember(String reaction) {
    return '$reaction од бившег члана';
  }

  @override
  String chatDevicesNotJoined(String name) {
    return 'Неки уређаји корисника $name се још нису придружили.';
  }

  @override
  String get chatHoldNotSetUp =>
      'Ово ћаскање још није спремно на овом уређају, па ништа не може да се пошаље.';

  @override
  String get chatHoldFinishSetUp => 'Заврши подешавање';

  @override
  String get chatHoldElsewhere =>
      'Ово ћаскање је подешено на другом уређају и овде још није спремно. Док не буде, са овог уређаја ништа не може да се пошаље.';

  @override
  String chatHoldChecking(String name) {
    return 'Проверавају се уређаји корисника $name. Слање у овом ћаскању је паузирано док се не провере.';
  }

  @override
  String chatHoldWaiting(String name) {
    return 'Чека се да $name отвори апликацију и одобри своје уређаје. Слање у овом ћаскању је паузирано.';
  }

  @override
  String chatHoldJoining(String name) {
    return 'Уређаји корисника $name још нису у овом ћаскању. Слање у овом ћаскању је паузирано док се бар један не придружи.';
  }

  @override
  String chatHoldBehind(String name) {
    return 'Сервер има старији списак уређаја корисника $name него што га је ова апликација видела, обично после враћања сервера из резервне копије. Слање у овом ћаскању је паузирано док се списак не ажурира.';
  }

  @override
  String chatHoldRemoved(String name) {
    return 'Уређај уклоњен са налога корисника $name још је у овом ћаскању. Слање је паузирано док не изађе.';
  }

  @override
  String get chatHoldOwnRemoved =>
      'Уређај који сте уклонили још је у овом ћаскању. Слање је паузирано док не изађе.';

  @override
  String chatHoldUnapproved(String name) {
    return 'У овом ћаскању је уређај који није на одобреној листи корисника $name. Слање је паузирано док не буде одобрен или не изађе.';
  }

  @override
  String get chatHoldOwnUnapproved =>
      'У ово ћаскање је додат уређај који нисте одобрили. Слање је паузирано. Проверите своје уређаје у Подешавањима.';

  @override
  String chatHoldConflict(String name) {
    return 'Листа уређаја корисника $name промењена је на начин који не може да се провери. Слање у овом ћаскању је паузирано.';
  }

  @override
  String get chatHoldOwnConflict =>
      'Ваша листа уређаја промењена је на начин који не може да се провери. Слање у овом ћаскању је паузирано.';

  @override
  String chatHoldOutsider(String name) {
    return 'У овом ћаскању је и корисник $name, а требало би да будете само ви и још једна особа. Слање је паузирано док је тај корисник у њему.';
  }

  @override
  String get chatHoldCheckAgain => 'Провери поново';

  @override
  String get chatHoldCompare => 'Упореди безбедносне бројеве';

  @override
  String get chatHoldTrust => 'Веруј тренутној листи';

  @override
  String chatHoldTrustTitle(String name) {
    return 'Желите ли да верујете тренутној листи уређаја корисника $name?';
  }

  @override
  String chatHoldTrustBody(String name) {
    return 'Уређај или кључ за опоравак корисника $name потписао је две различите верзије листе уређаја. Замолите корисника $name да провери своје уређаје и уклони оне које не препознаје. Исти безбедносни бројеви показују да обоје видите исте уређаје у овом ћаскању, али не и која је верзија права. Верујте листи тек када $name потврди уређаје у овом ћаскању.';
  }

  @override
  String chatHoldTrustBodyAbsent(String name) {
    return 'Уређај или кључ за опоравак корисника $name потписао је две различите верзије листе уређаја, а апликација не може да зна која је права. Замолите корисника $name да провери своје уређаје и уклони оне које не препознаје. Верујте листи тек када $name потврди уређаје на њој.';
  }

  @override
  String chatHoldTrustNewDevices(String name, int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return 'Уређаји који нису били на листи корисника $name пре ове промене: $countString. Ако верујете листи, они ће бити одобрени и могу бити додати у Ваша ћаскања.';
  }

  @override
  String chatHoldTrustRecoveryKey(String name) {
    return 'Ова верзија мења и кључ за опоравак корисника $name. Ко год има тај кључ може да замени све уређаје корисника $name.';
  }

  @override
  String get chatHoldTrustConfirm => 'Веруј листи';

  @override
  String get chatHoldTrustRefused =>
      'Листа коју сервер сада приказује није ниједна од две потписане верзије, па ништа није промењено. Покушајте поново касније.';

  @override
  String chatHoldTrusted(String name) {
    return 'Тренутној листи уређаја корисника $name сада се верује.';
  }

  @override
  String get chatMessageWelcomeUnavailable =>
      'Придруживање овом ћаскању није успело. Замолите члана да вас поново дода.';

  @override
  String chatReactionCount(String reaction, int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '$reaction $countString';
  }

  @override
  String get chatEdited => 'измењено';

  @override
  String get chatTickSent => 'Послато';

  @override
  String get chatTickDelivered => 'Достављено';

  @override
  String get chatTickRead => 'Прочитано';

  @override
  String chatTypingOne(String name) {
    return '$name куца…';
  }

  @override
  String chatTypingTwo(String first, String second) {
    return '$first и $second куцају…';
  }

  @override
  String get chatTypingMany => 'Неколико особа куца…';

  @override
  String chatReplyingTo(String preview) {
    return 'Одговор на: $preview';
  }

  @override
  String get chatCancelReply => 'Откажи одговор';

  @override
  String get chatChannelChanged =>
      'Овај канал се променио. Провери га и пошаљи поново.';

  @override
  String chatPostingIn(String channel, String community) {
    return 'Објава у #$channel · $community';
  }

  @override
  String chatUnsentDraft(String preview) {
    return 'Непослат текст од раније: $preview';
  }

  @override
  String get chatUnsentDraftUse => 'Користи овде';

  @override
  String get chatSendingFile => 'Слање датотеке';

  @override
  String get chatAttachFile => 'Приложи датотеку';

  @override
  String get chatAddTooltip => 'Додај датотеку или анкету';

  @override
  String get chatComposerHint => 'Порука';

  @override
  String get chatPostingRestricted => 'Само администратори могу да објављују';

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
      'Слање је овде паузирано: ажурирање шифровања за овај разговор није могло да се пошаље. Покушајте поново или га одбаците. Остали разговори и даље раде.';

  @override
  String get chatPausedDiscard => 'Одбаци ажурирање';

  @override
  String get chatPausedNoticeRetryOnly =>
      'Слање је овде паузирано: ажурирање шифровања за овај разговор није могло да се пошаље. Покушајте поново. Остали разговори и даље раде.';

  @override
  String get chatPausedDiscardRefused =>
      'Ово ажурирање шифровања не може да се одбаци. Покушајте поново или напустите разговор.';

  @override
  String get chatPausedRoleChangeNotMade =>
      'Ажурирање је одбачено, па промена улоге није извршена. Поновите је ако је и даље желите.';

  @override
  String get chatSyncPausedNotice =>
      'Поруке у овом разговору су паузиране: ажурирање шифровања није могло да се примени. Ниједна порука није прескочена, а остали разговори и даље раде.';

  @override
  String get chatSyncHeldNotice =>
      'Поруке у овом разговору чекају: промена чланства или улоге тражи потврду коју овај уређај још нема. Поново се проверава аутоматски. Ниједна порука није прескочена, а остали разговори и даље раде.';

  @override
  String get chatRemovalHoldNotice =>
      'Ваша порука чека да се заврши ажурирање шифровања после уклањања члана, а затим се шаље.';

  @override
  String get chatNoPeerReadOnly =>
      'Нико други у овом разговору не може поново да дода овај уређај, па је историја овде само за читање. Започните нови разговор да бисте слали поруке.';

  @override
  String get chatWaitingForReadd =>
      'Поново сте додати у овај разговор, али овај уређај још није у његовој групи за шифровање. Не може овде да чита ни да шаље нове поруке док га не дода апликација другог члана. То се дешава само од себе чим неко од њих буде на мрежи.';

  @override
  String get chatWaitingForReaddHeld =>
      'Ваша порука чека дотле, а затим се шаље, ако апликација остане покренута; у супротном остаје у пољу за унос. Добиће је сви који тада буду у разговору, а чланови се дотле могу променити.';

  @override
  String get chatNoPeerCheckFailed =>
      'Чланови овог разговора тренутно не могу да се провере. Покушајте поново за тренутак.';

  @override
  String get chatAttachment => 'Прилог';

  @override
  String chatAttachmentOne(String name) {
    return 'Прилог: $name';
  }

  @override
  String chatAttachmentMany(String name, int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return 'Прилози: $name и још $countString';
  }

  @override
  String get demoBannerLabel => 'Демо верзија · шифровање без ревизије';

  @override
  String demoBannerNotice(String label) {
    return '$label. Није за стварне разговоре.';
  }

  @override
  String dateTimeJoined(String date, String time) {
    return '$date · $time';
  }

  @override
  String get backupErrorNetwork =>
      'Сервер није доступан. Покушајте поново; враћање се наставља тамо где је стало.';

  @override
  String get backupErrorNotFound =>
      'Овај код за опоравак је непознат, истекао је или је већ искоришћен.';

  @override
  String get backupErrorBusy =>
      'Ова резервна копија се управо преузима на другом месту. Покушајте поново за неколико минута.';

  @override
  String get backupErrorWrongKey =>
      'Овај код за опоравак не отвара резервну копију.';

  @override
  String get backupErrorCorrupt =>
      'Резервна копија је оштећена и не може да се врати.';

  @override
  String get backupErrorDeviceNotEmpty =>
      'Овај уређај већ има налог. Одјавите се и ресетујте уређај пре враћања резервне копије.';

  @override
  String get backupErrorTooLarge =>
      'Резервна копија је већа од онога што ова апликација подржава.';

  @override
  String get backupErrorStorage =>
      'Овај уређај није могао да сачува резервну копију.';

  @override
  String get backupRestoredLinkToFinish =>
      'Ваше поруке и подешавања су враћени на овај уређај. Да бисте завршили, повежите овај уређај са другог уређаја који је пријављен на ваш налог. Ако сте изгубили све уређаје, користите „Изгубили сте све уређаје?“ са лозинком и кључем за опоравак.';

  @override
  String get syncErrorCursorExpired =>
      'Овај уређај је био одсутан дуже него што сервер чува ажурирања. Вратите резервну копију или поново повежите овај уређај.';

  @override
  String get syncErrorControlMissing =>
      'Ажурирање шифровања за неки разговор недостаје или је оштећено. Поруке су паузиране да ниједна не би била прескочена.';

  @override
  String get syncErrorMlsState =>
      'Овај уређај није могао да ажурира своје стање шифровања. Поруке су паузиране да ниједна не би била прескочена.';

  @override
  String get syncErrorUndecryptable =>
      'Порука није могла да се прочита на овом уређају. Поруке су паузиране да ниједна не би била прескочена.';

  @override
  String get syncErrorUnsupportedEvent =>
      'Сервер је послао ажурирање које ова верзија апликације не препознаје. Ажурирајте апликацију, па покушајте поново.';

  @override
  String get syncErrorCryptoUnavailable =>
      'Шифровање није доступно у овој верзији апликације, па шифрована ажурирања не могу да се примене.';

  @override
  String get syncErrorStopped =>
      'Синхронизација је заустављена. Покушајте поново.';

  @override
  String get syncErrorLocalStorage =>
      'Овај уређај није могао да чита или пише у своје локално складиште. Поруке су паузиране да ниједна не би била прескочена. Ослободите простор или поново покрените апликацију, па покушајте поново.';

  @override
  String get syncErrorRecordLimit =>
      'Један разговор је постао превелик да би овај уређај сачувао његове шифроване податке. Поруке су паузиране да ниједна не би била прескочена. Напустите тај разговор да бисте наставили.';

  @override
  String get syncErrorRecordLimitDevice =>
      'Шифровани подаци овог уређаја постали су превелики за чување. Поруке су паузиране да ниједна не би била прескочена. Поново повежите овај уређај да бисте наставили.';

  @override
  String syncErrorRecordLimitNamed(String title) {
    return 'Разговор „$title“ је постао превелик да би овај уређај сачувао његове шифроване податке. Поруке су паузиране да ниједна не би била прескочена. Напустите тај разговор да бисте наставили.';
  }

  @override
  String bannerLeaveNamed(String title) {
    return 'Напусти „$title“';
  }

  @override
  String bannerLeaveNamedTitle(String title) {
    return 'Напустити „$title“?';
  }

  @override
  String get syncErrorStorageBusy =>
      'Складиште овог уређаја је заузето или пуно. Синхронизација ће ускоро покушати поново.';

  @override
  String get apiErrorSessionInvalid =>
      'Ваша сесија више није важећа. Пријавите се поново.';

  @override
  String get apiErrorInvalidCredentials =>
      'Пријава није успела. Проверите корисничко име и лозинку.';

  @override
  String get apiErrorRecentAuth => 'Потврдите лозинку пре ове осетљиве радње.';

  @override
  String get apiErrorDeviceNotLinked =>
      'Овај уређај мора бити повезан пре пријаве лозинком.';

  @override
  String get apiErrorForbidden => 'Немате дозволу за то.';

  @override
  String get apiErrorNotFound => 'Та ставка није пронађена. Можда је уклоњена.';

  @override
  String get apiErrorAlreadySetup =>
      'Овај сервер већ има власника. Уместо тога се пријавите или се придружите уз позивницу.';

  @override
  String get apiErrorLastOwner =>
      'Пренесите власништво пре него што онемогућите последњи налог власника.';

  @override
  String get apiErrorWeakPassword => 'Лозинка мора имати 12–72 знака.';

  @override
  String get apiErrorInvalidInvite =>
      'Тај код позивнице није важећи, истекао је или је већ искоришћен до краја.';

  @override
  String get apiErrorInvalidDeviceLink =>
      'Тај код за повезивање није важећи или је истекао. Генеришите нови на повезаном уређају.';

  @override
  String get apiErrorTranscriptMismatch =>
      'Локално верификовани акредитиви уређаја су се променили. Генеришите нову везу и поново упоредите оба уређаја.';

  @override
  String get apiErrorInvalidDeviceName => 'Тај назив уређаја није важећи.';

  @override
  String get apiErrorInvalidName => 'Тај назив није важећи.';

  @override
  String get apiErrorInvalidMaxUses =>
      'Ограничење броја коришћења позивнице није важеће.';

  @override
  String get apiErrorInvalidExpiry => 'То време истека није важеће.';

  @override
  String get apiErrorInvalidConversationKind =>
      'Сервер је одбио ову врсту разговора.';

  @override
  String get apiErrorInvalidRetention =>
      'То трајање нестајућих порука није подржано.';

  @override
  String get apiErrorInvalidRole => 'Та улога члана није важећа.';

  @override
  String get apiErrorAccountRequired =>
      'Изаберите налог који желите да додате.';

  @override
  String get apiErrorUploadTooLarge => 'Та датотека је превелика за отпремање.';

  @override
  String get apiErrorKeyPackageRefused =>
      'Сервер је одбио кључеве за шифровање ове верзије апликације. Потребан је клијент са подршком за продукционо шифровање.';

  @override
  String get apiErrorStorage =>
      'Сервер је имао проблем са складиштем. Покушајте поново ускоро.';

  @override
  String get apiErrorStorageFull =>
      'Сервер нема више простора за овај налог. Избришите старије прилоге или затражите од администратора више простора.';

  @override
  String get apiErrorBlobIntegrity =>
      'Шифровани прилог није могао да се верификује. Одбаците га и покушајте поново.';

  @override
  String get apiErrorSetupToken =>
      'Код за подешавање недостаје или је погрешан. Користите онај који је сервер исписао при покретању (демо га чува у data/demo/setup-token).';

  @override
  String get apiErrorDraining =>
      'Сервер се поново покреће. Покушајте поново ускоро.';

  @override
  String get apiErrorIdempotencyConflict =>
      'Ова порука је већ послата са другачијим подацима. Одбаците је и напишите нову поруку.';

  @override
  String get apiErrorMessageExpired => 'Та порука је истекла.';

  @override
  String get apiErrorRecoveryInProgress =>
      'Друго враћање већ преузима ову резервну копију. Покушајте поново ускоро.';

  @override
  String get apiErrorWriteRateLimited =>
      'Тренутно шаљете много. Сачекајте минут и покушајте поново.';

  @override
  String get apiErrorServerStorageLow =>
      'Серверу скоро понестаје простора, па су нове поруке и отпремања паузирани. Замолите администратора да ослободи простор.';

  @override
  String get apiErrorDeviceLimit =>
      'Овај налог већ има највећи дозвољени број уређаја. Прво уклоните један у Подешавањима.';

  @override
  String get apiErrorDeviceLinkLimit =>
      'Превише повезивања уређаја је на чекању. Прво довршите или откажите једно.';

  @override
  String get apiErrorConversationLimit =>
      'Достигли сте највећи дозвољени број разговора на овом серверу. Прво напустите или избришите један.';

  @override
  String get apiErrorConversationMemberLimit => 'Овај разговор је пун.';

  @override
  String get apiErrorChannelLimit =>
      'Ова заједница већ има највише канала које може да има (128).';

  @override
  String get apiErrorConflict =>
      'Ово се у међувремену променило на серверу. Освежите и покушајте поново.';

  @override
  String get apiErrorRateLimited =>
      'Превише покушаја. Сачекајте тренутак и покушајте поново.';

  @override
  String get apiErrorEncryption =>
      'Сервер је одбио шифроване податке из ове верзије апликације.';

  @override
  String get apiErrorServer =>
      'Сервер је имао проблем. Покушајте поново ускоро.';

  @override
  String get apiErrorInvalidRequest =>
      'Сервер је одбио захтев. Проверите унос и покушајте поново.';

  @override
  String get errorUnexpectedResponse => 'Сервер је вратио неочекиван одговор.';

  @override
  String get errorConversationPaused => 'Слање је паузирано у овом разговору.';

  @override
  String get errorConversationApprovalHeld =>
      'Слање у овом ћаскању је паузирано због нечијих уређаја. Обавештење у ћаскању каже чијих и зашто.';

  @override
  String get errorDirectChatPerson =>
      'Апликација није могла да потврди да је ово ћаскање са особом под чијим именом је приказано, па ништа није послато. Вратите се на ћаскања, проверите име и отворите га поново.';

  @override
  String get errorDirectChatNotKnown =>
      'Овај уређај још не може да утврди с ким је ово ћаскање, па ништа није послато. Покушајте касније.';

  @override
  String errorDirectChatSomeoneElse(String name) {
    return 'Сервер је вратио ћаскање које није са корисником $name, па није отворено. Ништа није промењено ни послато.';
  }

  @override
  String errorDirectChatUnsure(String name) {
    return 'Овај уређај још не може да утврди да ли је то ћаскање са корисником $name, па није отворено. Покушајте касније.';
  }

  @override
  String get errorDeviceListNotApproved =>
      'Тај уређај још није на одобреној листи свог власника. Биће додат када буде.';

  @override
  String errorDeviceListsUnchecked(String name) {
    return 'Нисмо могли да проверимо уређаје корисника $name. Проверите везу и покушајте поново.';
  }

  @override
  String errorDeviceListBehind(String name) {
    return 'Још не можете да додате корисника $name. Сервер има старији списак уређаја тог корисника него што га је ова апликација видела, обично после враћања сервера из резервне копије. Покушајте касније.';
  }

  @override
  String get errorOwnDeviceListBehind =>
      'Ваши уређаји тренутно не могу да се мењају. Овај сервер има њихов старији списак, обично после враћања сервера из резервне копије. Проверите везу и покушајте поново касније. Ако сте изгубили уређај, промените лозинку и уклоните приступне кључеве које би могао да користи. Тако се ваши други уређаји одјављују, а изгубљени више не може да се пријави.';

  @override
  String get errorOwnDeviceListUnsettled =>
      'Списак ваших уређаја се управо проверавао. Покушајте поново.';

  @override
  String get errorDeviceListConflict =>
      'Одобрена листа уређаја вашег налога промењена је на начин који не може да се провери. Упоредите безбедносне бројеве са контактом пре него што промените уређаје.';

  @override
  String get errorOutboxFull =>
      'Ваш ред шифрованих порука је пун. Пошаљите или одбаците поруку на чекању пре него што напишете нову.';

  @override
  String get errorCryptoStateFormatUnsupported =>
      'Шифровани подаци на овом уређају сачувани су у формату који ова верзија апликације не може да прочита. Поново повежите овај уређај да бисте наставили да шаљете поруке.';

  @override
  String get errorConversationTooLarge =>
      'Овај разговор је постао превелик да би овај уређај сачувао његове шифроване податке. Ништа није промењено. Можете да напустите овај разговор да би остали разговори радили.';

  @override
  String get errorCryptoRecordLimit =>
      'Шифровани подаци овог уређаја постали су превелики за чување. Ништа није промењено. Поново повежите овај уређај да бисте наставили да шаљете поруке.';

  @override
  String get errorConversationPausedDetail =>
      'Слање је паузирано у овом разговору јер је сервер одбио ажурирање шифровања. Остали разговори и даље раде.';

  @override
  String get errorEncryptionUnavailable =>
      'Ова верзија апликације још не садржи продукциони механизам за шифровање, па ова радња није доступна.';

  @override
  String get errorActionUnavailable =>
      'Ова радња није доступна у овој верзији апликације.';

  @override
  String get errorGeneric => 'Дошло је до грешке. Покушајте поново.';

  @override
  String get errorTimeout =>
      'Серверу је требало предуго да одговори. Покушајте поново.';

  @override
  String get errorUnreachable =>
      'Сервер није доступан. Проверите адресу сервера и везу.';

  @override
  String get probeChecking => 'Провера сервера…';

  @override
  String get probeReached => 'Veritra сервер је доступан.';

  @override
  String probeConnectedTo(String name) {
    return 'Повезано са сервером $name.';
  }

  @override
  String get probeInvalidOrigin =>
      'Унесите HTTPS адресу сервера, на пример https://chat.example.org.';

  @override
  String get probeInsecure =>
      'Veritra захтева HTTPS. Поставите сервер који сами хостујете иза TLS-а са поузданим сертификатом или иза Caddy-ја.';

  @override
  String get probeDnsFailure =>
      'Та адреса није пронађена. Проверите назив хоста и покушајте поново.';

  @override
  String get probeTlsFailure =>
      'Сертификат сервера није прихваћен. Користите поуздан сертификат или подесите Caddy TLS.';

  @override
  String get probeTimedOut =>
      'Серверу је требало предуго да одговори. Проверите адресу и везу.';

  @override
  String get probeNotVeritra => 'Та адреса не изгледа као Veritra сервер.';

  @override
  String get probeUnavailable =>
      'Сервер није доступан. Проверите адресу и везу.';

  @override
  String get outboxSendFailed =>
      'Ова шифрована порука није могла да се пошаље. Копирајте је или је одбаците.';

  @override
  String get outboxSealedRefused =>
      'Није послато скривено: сервер није хтео да прими ову поруку без вашег имена. Пошаљите је нормално (сервер ће видети да је од вас) или је одбаците.';

  @override
  String get chatSendNormally => 'Пошаљи нормално';

  @override
  String get outboxSealedResendHeld =>
      'Овај разговор ажурира шифровање. Покушајте поново за тренутак.';

  @override
  String get outboxSealedResendUnavailable =>
      'Ова порука више не може да се пошаље нормално. Копирајте је или је одбаците.';

  @override
  String get recoveryRestoreFailed =>
      'Овај уређај није могао да врати своју шифровану сесију. Покушајте поново или наставите на пријаву без брисања локалних података.';

  @override
  String get recoveryProfileLocked =>
      'Овај профил је већ отворен у другом Veritra прозору. Затворите тај прозор, па покушајте поново.';

  @override
  String get recoveryKeyUnavailable =>
      'Овај уређај није могао да прочита своје безбедно складиште. Откључајте уређај и покушајте поново. Ваше поруке су сачуване.';

  @override
  String get recoveryKeyMissing =>
      'Кључ који штити поруке овог уређаја недостаје или се не подудара. Ништа није обрисано. Можете покушати поново или ресетовати овај уређај и поново га повезати.';

  @override
  String get recoveryResetFailed =>
      'Ресетовање није завршено. Ништа није обрисано. Покушајте поново.';

  @override
  String get recoveryUpgradeFailed =>
      'Овај уређај није могао да ажурира складиште порука за ову верзију апликације Veritra, на пример зато што је уређај пун. Ништа није промењено нити обрисано. Ослободите мало простора, па покушајте поново.';

  @override
  String get recoveryUpgradeStillFull =>
      'Овај уређај ни сада није могао да ажурира складиште порука. Ништа није промењено нити обрисано. Ослободите још простора и покушајте поново или ресетујте овај уређај и поново га повежите.';

  @override
  String get recoveryUpgradeError =>
      'Овај уређај није могао да ажурира складиште порука за ову верзију апликације Veritra. Ништа није промењено нити обрисано. Покушајте поново. Ако и даље не успева, можете да ресетујете овај уређај и поново га повежете.';

  @override
  String get recoveryStorageDamaged =>
      'Складиште порука на овом уређају је оштећено и не може да се прочита, па је синхронизација заустављена. Ништа није обрисано. Покушајте поново или ресетујте овај уређај и поново га повежите.';

  @override
  String get recoverySqliteFeatureMissing =>
      'Ова верзија апликације Veritra не може да отвори своје складиште порука: у машини базе података недостаје подршка за шифровање или претрагу. Ваши подаци нису промењени нити обрисани. Инсталирајте верзију апликације Veritra која их подржава.';

  @override
  String get errorPasswordLoginNeedsLink =>
      'Нови телефон? Додајте га помоћу уређаја који већ користите.';

  @override
  String get attachmentSendFailedState => 'Прилог није могао да се пошаље.';

  @override
  String get errorRelinkRequired => 'Овај уређај мора поново да се повеже.';

  @override
  String get recoveryKeyStepMovedBack =>
      'Вратили сте се на корак враћања, па овај кључ за опоравак није сачуван. Завршите или прескочите враћање, па поставите кључ.';

  @override
  String get pushTestSent =>
      'Проба је послата. Обавештење би требало да стигне у року од једног минута.';

  @override
  String get pushTestGone =>
      'Услуга доставе више не прихвата овај уређај. Регистрација се понавља.';

  @override
  String get pushTestRejected =>
      'Услуга доставе није прихватила пробу. Покушајте поново касније.';

  @override
  String get pushTestRateLimited => 'Сачекајте минут пре слања нове пробе.';

  @override
  String get pushTestNotRegistered =>
      'Овај уређај још није регистрован за push обавештења.';

  @override
  String get pushTestFailed => 'Проба није могла да се пошаље.';

  @override
  String errorServerNotAllowed(String url) {
    return 'Ова верзија апликације не дозвољава адресу сервера $url. Користите https:// адресу сервера.';
  }

  @override
  String get muteEightHours => 'На 8 сати';

  @override
  String get muteOneWeek => 'На недељу дана';

  @override
  String get muteAlways => 'Док поново не укључим';

  @override
  String get muteStatusAlways => 'Утишано док поново не укључите обавештења.';

  @override
  String muteStatusUntil(String time) {
    return 'Утишано до $time.';
  }

  @override
  String get chatMoreReactions => 'Више реакција';

  @override
  String get emojiSearchHint =>
      'Претражите по имену или унесите или налепите емоџи';

  @override
  String emojiUseTyped(String emoji) {
    return 'Користи $emoji';
  }

  @override
  String get emojiNoResults =>
      'Нема емоџија са тим именом. Унесите или налепите га.';

  @override
  String get emojiGroupSmileys => 'Смајлији';

  @override
  String get emojiGroupPeople => 'Људи';

  @override
  String get emojiGroupAnimals => 'Животиње и природа';

  @override
  String get emojiGroupFood => 'Храна и пиће';

  @override
  String get emojiGroupTravel => 'Путовања и места';

  @override
  String get emojiGroupActivities => 'Активности';

  @override
  String get emojiGroupObjects => 'Предмети';

  @override
  String get emojiGroupSymbols => 'Симболи';

  @override
  String get emojiGroupFlags => 'Заставе';

  @override
  String get searchModeMessages => 'Поруке';

  @override
  String get searchModePeople => 'Људи';

  @override
  String get searchMessagesHint => 'Претражите поруке на овом уређају…';

  @override
  String get searchMessagesIntroTitle => 'Претрага овог уређаја';

  @override
  String get searchMessagesIntroMessage =>
      'Налази текст у порукама које овај уређај чува. Претрага се одвија овде и никада се не шаље серверу.';

  @override
  String get searchMessagesNoResultsTitle => 'Нема пронађених порука';

  @override
  String get searchMessagesNoResultsMessage =>
      'Ништа на овом уређају не одговара. Поруке које су истекле или су обрисане нестају и из претраге.';

  @override
  String get searchMessagesFailed =>
      'Претрага није могла да прочита локалну базу података.';

  @override
  String attachmentTooLarge(String fileName, String limit) {
    return 'Датотека $fileName је већа него што овај сервер дозвољава ($limit).';
  }

  @override
  String attachmentEmptyFile(String fileName) {
    return 'Датотека $fileName је празна и не може да се пошаље.';
  }

  @override
  String attachmentTooMany(int count) {
    return 'Највише $count датотека може да чека на заједничко слање.';
  }

  @override
  String attachmentRemove(String fileName) {
    return 'Уклони $fileName';
  }

  @override
  String get attachmentOpenFailed =>
      'Датотека није могла да се отвори. Овај уређај можда нема апликацију за њу.';

  @override
  String get attachmentDropHint => 'Отпустите датотеке да бисте их приложили';

  @override
  String attachmentSentCount(int done, int total) {
    return 'Шаље се датотека $done од $total';
  }

  @override
  String get settingsAdmin => 'Администрација';

  @override
  String get settingsAdminDetail => 'Налози и дневник ревизије';

  @override
  String get settingsBots => 'Ботови';

  @override
  String get botsIntro =>
      'Бот објављује аутоматске поруке, на пример упозорења сервера, у групама у које је додат.';

  @override
  String get botsOwnerKeyFirst =>
      'Прво направите власнички кључ бота (veritra-notify owner-key). Опозив само зауставља бота на овом серверу; за трајно повлачење бота потребан је тај кључ.';

  @override
  String get botsNew => 'Нови бот';

  @override
  String get botsName => 'Име бота';

  @override
  String get botsCreate => 'Направи бота';

  @override
  String get botsNameTaken =>
      'Ово име је заузето или га чува неискоришћен код за подешавање. Изаберите друго име или откажите код испод.';

  @override
  String botsCodeTitle(String name) {
    return 'Код за подешавање бота @$name';
  }

  @override
  String get botsCodeMessage =>
      'Унесите овај код у програм бота. Приказује се само једном, сада. Бот ће се појавити на списку када његов програм искористи код.';

  @override
  String botsCodeExpires(String time) {
    return 'Важи за једну употребу, до $time';
  }

  @override
  String botsCreateUnsure(String name) {
    return 'Од сервера није стигао употребљив одговор. Ако је код за подешавање направљен, изгубљен је и налази се на списку испод: тамо га откажите. Можете безбедно поново да пробате име @$name.';
  }

  @override
  String get botsCodeKeepOpen =>
      'Када копирате код, не затварајте апликацију, како би могла да га обрише из оставе.';

  @override
  String get botsCodeCopiedShort => 'Копирано';

  @override
  String get botsCodeCopied => 'Код за подешавање је копиран.';

  @override
  String get botsCodeDone => 'Сачувао/ла сам код';

  @override
  String get botsList => 'Ботови на овом серверу';

  @override
  String get botsEmptyTitle => 'Још нема ботова';

  @override
  String get botsEmptyMessage =>
      'Бот се појављује овде када његов програм искористи код за подешавање.';

  @override
  String get botsAddedByYou => 'Додали сте га ви';

  @override
  String get botsAddedByOther => 'Додао га је неко други';

  @override
  String get botsRevoke => 'Опозови';

  @override
  String botsRevokeNamed(String name) {
    return 'Опозови бота @$name';
  }

  @override
  String get botsRevokeTitle => 'Опозвати овог бота?';

  @override
  String botsRevokeMessage(String name) {
    return 'Бот @$name ће одмах престати да ради и више неће моћи да шаље ни прима поруке. Ово се не може поништити. За замену направите новог бота са другим именом.';
  }

  @override
  String get botsRevokedPill => 'Опозван';

  @override
  String get botsStoppedPill => 'Суспендован';

  @override
  String get botsOwnerStoppedPill => 'Власник суспендован';

  @override
  String get botsOpenCodes => 'Неискоришћени кодови за подешавање';

  @override
  String get botsCancelCode => 'Откажи код';

  @override
  String get botsKeepCode => 'Задржи код';

  @override
  String botsCancelCodeNamed(String name) {
    return 'Откажи код за подешавање бота @$name';
  }

  @override
  String get botsCancelCodeTitle => 'Отказати овај код за подешавање?';

  @override
  String botsCancelCodeMessage(String name) {
    return 'Код за бота @$name ће одмах престати да важи, и за програм који га управо користи. Име је затим поново слободно.';
  }

  @override
  String get botsCodeGone =>
      'Овај код је већ искоришћен, отказан или истекао. Ако је искоришћен, његов бот је на списку: опозовите га ако га не препознајете.';

  @override
  String get botsListCut =>
      'На овом серверу има више ботова или кодова него што овај списак приказује. Прво су ботови који још могу да се пријаве.';

  @override
  String get adminAccountsTab => 'Налози';

  @override
  String get adminAuditTab => 'Дневник ревизије';

  @override
  String get adminSuspend => 'Суспендуј';

  @override
  String get adminUnsuspend => 'Поново активирај';

  @override
  String get adminSuspendTitle => 'Суспендовати овај налог?';

  @override
  String adminSuspendMessage(String username) {
    return 'Налог @$username биће одјављен свуда и неће моћи да се пријави док га поново не активирате.';
  }

  @override
  String get adminUnsuspendTitle => 'Поново активирати овај налог?';

  @override
  String adminUnsuspendMessage(String username) {
    return '@$username ће поново моћи да се пријави.';
  }

  @override
  String get adminSuspendedPill => 'Суспендован';

  @override
  String adminAccountSummary(String role, int devices, String storage) {
    String _temp0 = intl.Intl.pluralLogic(
      devices,
      locale: localeName,
      other: '$devices уређаја',
      few: '$devices уређаја',
      one: '$devices уређај',
    );
    return '$role · $_temp0 · $storage';
  }

  @override
  String adminEventBy(String actor) {
    return 'Извршилац: $actor';
  }

  @override
  String get adminActorUnknown => 'Неко';

  @override
  String adminEventSuspended(String actor, String target) {
    return '$actor је суспендовао/ла $target';
  }

  @override
  String adminEventReactivated(String actor, String target) {
    return '$actor је поново активирао/ла $target';
  }

  @override
  String adminEventRegistered(String actor) {
    return '$actor се придружио/ла серверу';
  }

  @override
  String adminEventOwnerCreated(String actor) {
    return '$actor је направио/ла налог власника';
  }

  @override
  String adminEventSignedIn(String actor) {
    return '$actor се пријавио/ла';
  }

  @override
  String adminEventSignedOut(String actor) {
    return '$actor се одјавио/ла';
  }

  @override
  String adminEventSignedOutOthers(String actor) {
    return '$actor је одјавио/ла остале своје уређаје';
  }

  @override
  String adminEventPasswordChanged(String actor) {
    return '$actor је променио/ла лозинку';
  }

  @override
  String adminEventDeviceSignedOut(String actor) {
    return '$actor је одјавио/ла један уређај';
  }

  @override
  String adminEventInviteCreated(String actor) {
    return '$actor је направио/ла позивницу';
  }

  @override
  String adminEventInviteRevoked(String actor) {
    return '$actor је искључио/ла позивницу';
  }

  @override
  String adminEventOther(String actor, String event) {
    return '$actor: $event';
  }

  @override
  String get adminLoadMore => 'Учитај још';

  @override
  String get adminNoAccounts => 'Нема налога';

  @override
  String get adminNoEvents => 'Још нема догађаја ревизије';

  @override
  String requestsSection(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return 'Захтеви ($countString)';
  }

  @override
  String get requestsTitle => 'Захтев за поруку';

  @override
  String requestFrom(String name) {
    return '$name жели да вам пише';
  }

  @override
  String get requestUnknownSender => 'Неко кога не познајете';

  @override
  String get requestExplanation =>
      'Ништа од ове особе се не приказује нити преузима, и она не може да види да сте нешто прочитали, док не прихватите.';

  @override
  String get requestSharedTitle => 'Шта та особа види';

  @override
  String get requestSharedNow =>
      'Сада: не зна да сте ово отворили и не шаље се потврда о читању.';

  @override
  String get requestSharedAccept =>
      'Ако прихватите: видеће када куцате и, ако су потврде о читању укључене у подешавањима, када прочитате њихове поруке.';

  @override
  String get requestSharedDelete => 'Ако избришете: не добија обавештење.';

  @override
  String get requestAccept => 'Прихвати';

  @override
  String get requestBlock => 'Блокирај';

  @override
  String get requestDelete => 'Избриши';

  @override
  String get requestBlockTitle => 'Блокирати ову особу?';

  @override
  String requestBlockMessage(String name) {
    return '$name више неће моћи да вам пише, а овај разговор ће бити уклоњен.';
  }

  @override
  String get requestDeleteTitle => 'Избрисати овај захтев?';

  @override
  String get requestDeleteMessage =>
      'Разговор се уклања са овог уређаја. Пошиљалац није обавештен.';

  @override
  String get w8PinnedMessage => 'Закачена порука';

  @override
  String get w8Pin => 'Закачи поруку';

  @override
  String get w8Unpin => 'Откачи поруку';

  @override
  String w8PinDays(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'Закачи на $days дана',
      few: 'Закачи на $days дана',
      one: 'Закачи на $days дан',
    );
    return '$_temp0';
  }

  @override
  String get w8Forward => 'Проследи';

  @override
  String get w8Forwarded => 'Прослеђено';

  @override
  String get w8ForwardedMany => 'Прослеђено више пута';

  @override
  String get w8Star => 'Означи звездицом';

  @override
  String get w8Unstar => 'Уклони звездицу';

  @override
  String get w8DeleteForMe => 'Избриши за мене';

  @override
  String get w8DeletedForMe => 'Избрисано на овом уређају';

  @override
  String get w8DeleteForMeUndoFailed => 'Ова порука не може да се врати.';

  @override
  String get w8Archive => 'Архивирај';

  @override
  String get w8Unarchive => 'Врати из архиве';

  @override
  String get w8PinChat => 'Закачи ћаскање';

  @override
  String get w8UnpinChat => 'Откачи ћаскање';

  @override
  String get w8ArchivedChats => 'Архивирана ћаскања';

  @override
  String get w8Chats => 'Ћаскања';

  @override
  String get w8MentionsMuted => 'Помињања у утишаним ћаскањима';

  @override
  String get w8MentionsMutedDetail =>
      'Обавештење када вас члан помене, чак и у утишаном ћаскању.';

  @override
  String get chatPreviewsSetting => 'Прикажи последњу поруку';

  @override
  String get chatPreviewsSettingDetail => 'Чита се само са овог уређаја.';

  @override
  String get b2LinkPreviews => 'Прегледи линкова';

  @override
  String get b2LinkPreviewsDetail =>
      'Када пошаљете линк, овај уређај може да преузме страницу и стави преглед у шифровану поруку. Сајт види адресу овог уређаја. Сервер и особе којима пишете никада не преузимају страницу.';

  @override
  String get b2LinkPreviewsOff => 'Искључено';

  @override
  String get b2LinkPreviewsKnown => 'Познати сајтови';

  @override
  String get b2LinkPreviewsAll => 'Сви сајтови';

  @override
  String get w8HiddenSpoiler => 'Порука са скривеним спојлером';

  @override
  String get w8StarredMessages => 'Поруке са звездицом';

  @override
  String get w8MessageActionsLocalNote =>
      'Звездице и брисање за мене важе само на овом уређају.';

  @override
  String get w8ChatActionsLocalNote =>
      'Архивирање и закачивање ћаскања важе само на овом уређају.';

  @override
  String get k2CopiedHistory => 'Копирана историја · снимак са уређаја';

  @override
  String get k2HistoryOnlyTitle => 'Копирана историја';

  @override
  String get k2HistoryOnlyNotice =>
      'Копирано са вашег другог уређаја. Само за читање: овај уређај није члан овог разговора, па се овде ништа не може послати.';

  @override
  String get k2HistoryUntitled => 'Ранији разговор';

  @override
  String get k2HistoryOtherMember => 'Други члан';

  @override
  String get k2HistoryAttachment => 'Прилог, није преузет на овом уређају';

  @override
  String get k2HistoryEmpty =>
      'У овом разговору није остала ниједна копирана порука.';

  @override
  String get settingsRecoveryKey => 'Кључ за опоравак';

  @override
  String get recoveryUnavailableHere =>
      'Опоравак налога није доступан у овој верзији апликације.';

  @override
  String get recoveryKeyTitle => 'Кључ за опоравак';

  @override
  String get recoveryKeyIntro =>
      'Ако изгубите све уређаје, лозинка и овај кључ за опоравак враћају ваш налог на нови уређај. Чувајте кључ на папиру, на сигурном месту. Он не враћа историју порука.';

  @override
  String recoveryKeyStatusSet(String date) {
    return 'Постављен $date';
  }

  @override
  String get recoveryKeyStatusNotSet => 'Није постављен';

  @override
  String get recoveryKeyStatusUnknown => 'Стање тренутно није доступно';

  @override
  String get recoveryKeyStatusOff => 'Овај сервер има искључен опоравак налога';

  @override
  String get recoveryKeyCreate => 'Направи кључ за опоравак';

  @override
  String get recoveryKeyReplace => 'Замени кључ за опоравак';

  @override
  String get recoveryKeyReplaceNote =>
      'Нови кључ одмах замењује стари и отказује опоравак који чека.';

  @override
  String get recoveryKeyShowTitle => 'Запишите кључ за опоравак';

  @override
  String get recoveryKeyShowDetail =>
      'Запишите ова 52 знака на папир или их сачувајте у менаџеру лозинки. Свако ко има овај кључ и вашу лозинку може да преузме ваш налог. Не правите снимак екрана и не чувајте га у разговору.';

  @override
  String get recoveryKeyWritten => 'Кључ је на сигурном';

  @override
  String get recoveryKeyCopy => 'Копирај за менаџер лозинки';

  @override
  String get recoveryKeyCopied =>
      'Копирано. Налепите га сада у менаџер лозинки. Апликација га брише из оставе када наставите или после отприлике минут и по.';

  @override
  String get recoveryKeyConfirmTitle => 'Унесите кључ за опоравак';

  @override
  String get recoveryKeyConfirmDetail =>
      'Унесите цео кључ са папира или из менаџера лозинки да бисте га проверили. Цртице и размаци нису битни.';

  @override
  String get recoveryKeyField => 'Кључ за опоравак';

  @override
  String get recoveryKeyRequired => 'Унесите кључ за опоравак.';

  @override
  String get recoveryKeyMismatch =>
      'То није приказани кључ. Проверите папир и покушајте поново.';

  @override
  String recoveryKeyGroupWrong(int group) {
    return 'Група $group се не поклапа. Проверите је на свом запису.';
  }

  @override
  String recoveryKeyGroupsMatched(int count) {
    return 'Поклапа се $count од 13 група.';
  }

  @override
  String get recoveryKeyCheck => 'Провери мој кључ';

  @override
  String get recoveryKeyCheckOk => 'Ово је ваш кључ. Ништа још није сачувано.';

  @override
  String get recoveryKeyCheckSavedTitle => 'Провери сачувани кључ';

  @override
  String get recoveryKeyCheckSavedDetail =>
      'Унесите кључ за опоравак који сте сачували, са папира или из менаџера лозинки. Проверава се на овом уређају и никад се не шаље. Цртице и размаци нису битни.';

  @override
  String get recoveryKeyCheckSavedCurrent =>
      'Ово је тренутни кључ за опоравак вашег налога. Чувајте га на сигурном, заједно са адресом сервера.';

  @override
  String get recoveryKeyCheckSavedNotCurrent =>
      'Ово јесте кључ за опоравак, али није тренутни кључ овог налога. Можда је то старији кључ који је замењен, или кључ другог налога. Ако не можете да нађете тренутни, направите нови кључ.';

  @override
  String get recoveryKeyCheckSavedUnknown =>
      'Кључ тренутно не може да се провери. Покушајте касније.';

  @override
  String get recoveryKeyTooLong =>
      'Ово је дуже од кључа. Проверите да ли има вишка знакова.';

  @override
  String get recoveryKeyShowAgain => 'Прикажи кључ поново';

  @override
  String get recoveryKeySave => 'Сачувај кључ за опоравак';

  @override
  String get recoveryKeySaved => 'Кључ за опоравак је сачуван.';

  @override
  String get recoveryFollowUpTitle => 'Завршите опоравак налога';

  @override
  String recoveryFollowUpStepOf(int step, int total) {
    return 'Корак $step од $total';
  }

  @override
  String get recoveryFollowUpKeyDetail =>
      'Ваш налог је враћен на овај уређај, а ваши други уређаји су одјављени. Пре него што се разговори отворе, замените кључ за опоравак, а затим лозинку: можда их неко други зна.';

  @override
  String get recoveryFollowUpPasswordDetail =>
      'Последњи корак: изаберите нову лозинку.';

  @override
  String get connectLostAllDevices => 'Изгубили сте све уређаје?';

  @override
  String get recoveryStartTitle => 'Опоравак налога';

  @override
  String get recoveryStartDetail =>
      'Користите ово само ако сте изгубили сваки уређај пријављен на ваш налог. Потребни су вам лозинка и кључ за опоравак. Ако је неки ваш уређај коришћен у последњих 7 дана, овај уређај се придружује тек после 7 дана, а ти уређаји могу да откажу опоравак. Историја порука се враћа само из резервне копије враћене на овај уређај.';

  @override
  String get recoveryStartPointLost =>
      'Користите ово само ако сте изгубили сваки уређај пријављен на ваш налог.';

  @override
  String get recoveryStartPointNeed =>
      'Потребни су вам лозинка и кључ за опоравак.';

  @override
  String get recoveryStartPointWait =>
      'Ако је неки ваш уређај коришћен у последњих 7 дана, чекате 7 дана, а ваши уређаји могу да откажу опоравак.';

  @override
  String get recoveryStartHowItWorks => 'Како опоравак ради';

  @override
  String get recoveryStartSubmit => 'Започни опоравак';

  @override
  String get recoveryKeyUnreadable =>
      'Тај кључ за опоравак није исправан. Проверите да ли има грешака у куцању.';

  @override
  String get recoveryKeyNotThisAccount =>
      'То није кључ за опоравак овог налога. Проверите папир и покушајте поново.';

  @override
  String get recoveryKeyConfirmedForList => 'Кључ за опоравак је потврђен.';

  @override
  String get recoveryRetypeDone => 'Опоравак је довршен на овом уређају.';

  @override
  String get recoveryClaimRefused =>
      'Лозинка или кључ за опоравак није исправан, адреса сервера се разликује од записане, или овај налог не може да се опорави.';

  @override
  String get recoveryBackupOtherAccount =>
      'Резервна копија враћена на овај уређај припада другом налогу или серверу. Овде опоравите тај налог или прво ресетујте овај уређај.';

  @override
  String get recoverySignedInAlready => 'Овај уређај је већ пријављен.';

  @override
  String get recoveryAlreadyPending => 'Опоравак већ чека на овом уређају.';

  @override
  String get recoveryDeviceLinkInProgress =>
      'На овом уређају је у току повезивање уређаја, па опоравак налога не може да почне овде.';

  @override
  String get recoveryWaitingTitle => 'Опоравак чека';

  @override
  String recoveryWaitingDetail(String date) {
    return 'Овај уређај се придружује вашем налогу после $date. Апликација сама проверава док је отворена. Ваши други уређаји могу да откажу овај опоравак.';
  }

  @override
  String recoveryTimeLeft(String time) {
    return 'Преостало: $time';
  }

  @override
  String get recoveryReadyDetail =>
      'Чекање је завршено. Проверите сада да бисте завршили.';

  @override
  String get recoveryCheckNow => 'Провери сада';

  @override
  String get recoveryAbandon => 'Прекини опоравак';

  @override
  String get recoveryAbandonTitle => 'Прекинути опоравак на овом уређају?';

  @override
  String get recoveryAbandonMessage =>
      'Овај уређај заборавља захтев. Да бисте покушали поново, поново су вам потребни лозинка и кључ за опоравак.';

  @override
  String get recoveryRequestEnded =>
      'Овај опоравак је отказан или је истекао. Отказује га промена лозинке или кључа за опоравак, или неки ваш уређај. Можете да почнете поново.';

  @override
  String get recoveryLoginTitle => 'Пријавите се да бисте завршили';

  @override
  String get recoveryLoginDetail =>
      'Ваш налог је опорављен на овом уређају, али одговор није стигао. Унесите лозинку да бисте завршили.';

  @override
  String get recoveryLoginSubmit => 'Пријави се';

  @override
  String recoveryAccountLabel(String username) {
    return 'Налог: $username';
  }

  @override
  String recoveryPendingNotice(String device, String date) {
    return 'Неко опоравља ваш налог на уређају „$device“, до $date. Нисте ви? Откажите или промените лозинку или кључ за опоравак.';
  }

  @override
  String get recoveryPendingTitle => 'Покушај опоравка налога';

  @override
  String get recoveryPendingNotMe => 'То нисам ја';

  @override
  String get recoveryPendingCancel => 'Откажи опоравак';

  @override
  String get recoveryCancelTitle => 'Отказати овај опоравак?';

  @override
  String get recoveryCancelMessage =>
      'Нови уређај се неће придружити вашем налогу. Ако то нисте били ви, промените и лозинку.';

  @override
  String get recoveryCancelled => 'Опоравак је отказан.';

  @override
  String get passwordLeakNotice =>
      'Ваша лозинка је много пута употребљена са погрешним кључем за опоравак. Промените лозинку.';

  @override
  String get passwordLeakDismiss => 'Затвори';

  @override
  String get apiErrorRecoveryNotConfigured =>
      'Овај сервер није укључио опоравак налога.';

  @override
  String get apiErrorRecoveryBackoff =>
      'Превише покушаја. Сачекајте мало, па покушајте поново.';

  @override
  String get apiErrorInvalidRecoveryKey =>
      'Сервер је одбио овај кључ за опоравак. Направите нови.';

  @override
  String get recoveryAlreadyEnded =>
      'Овај опоравак је већ завршен или га је заменио новији.';

  @override
  String get apiErrorPasswordUnchanged =>
      'Изаберите лозинку која се разликује од тренутне.';

  @override
  String get recoveryKeyServerAddress => 'Уз њега запишите и адресу сервера:';

  @override
  String recoveryKeyOriginMismatch(String current, String origin) {
    return 'Овај уређај користи $current, али адреса сервера за опоравак је $origin. Опоравак ради само преко адресе $origin.';
  }

  @override
  String get joinTitle => 'Придружи се линком';

  @override
  String get joinLinkLabel => 'Позивни линк';

  @override
  String get joinLinkHint => 'Налепите линк који сте добили';

  @override
  String get joinCheck => 'Провери линк';

  @override
  String get joinLinkInvalid => 'Ово није позивни линк за овај сервер.';

  @override
  String get joinLinkUnusable => 'Овај линк више не ради. Затражите нови.';

  @override
  String get joinKindGroup => 'Група';

  @override
  String get joinKindCommunity => 'Заједница';

  @override
  String joinInvitedBy(String username) {
    return 'Позива вас $username';
  }

  @override
  String get joinRequestButton => 'Затражи придруживање';

  @override
  String get joinRequestNote =>
      'Власник или администратор мора да одобри ваш захтев. До тада немате приступ.';

  @override
  String get joinAlreadyMember => 'Већ сте члан.';

  @override
  String get joinRequestSent =>
      'Захтев је послат. Остаје у „Вашим захтевима“ док неко не одлучи.';

  @override
  String get joinYourRequests => 'Ваши захтеви';

  @override
  String get joinNoRequests => 'Још нема захтева.';

  @override
  String get joinStatusPending => 'Чека одобрење';

  @override
  String get joinStatusApproved =>
      'Одобрено. Шифровани приступ следи када уређај неког члана ажурира групу.';

  @override
  String get joinStatusRejected => 'Одбијено';

  @override
  String get joinStatusCancelled => 'Отказано';

  @override
  String get joinCancelRequest => 'Откажи захтев';

  @override
  String get membInviteSection => 'Позивни линкови';

  @override
  String get membInviteManage => 'Позивнице и захтеви за придруживање';

  @override
  String get membInviteCreate => 'Направи позивни линк';

  @override
  String get membInviteCreateDetail =>
      'Важи 7 дана и за највише 10 људи, а сваку особу и даље морате да одобрите.';

  @override
  String get membInviteCreatedNote =>
      'Копирајте овај линк сада. Није сачуван на серверу и не може се поново приказати.';

  @override
  String get membInviteCopy => 'Копирај линк';

  @override
  String get membInviteCopied => 'Линк је копиран.';

  @override
  String get membInviteNone => 'Нема активних линкова.';

  @override
  String membInviteUses(int used, int max, String date) {
    return '$used од $max искоришћено · истиче $date';
  }

  @override
  String get membInviteRevoke => 'Опозови линк';

  @override
  String get membInviteTurnOff => 'Искључи';

  @override
  String get membInviteTurnOffTitle => 'Искључити овај линк?';

  @override
  String get membInviteTurnOffMessage =>
      'Нико више не може да се придружи помоћу њега. Особе које су већ затражиле задржавају своје захтеве.';

  @override
  String get joinReqSection => 'Захтеви за придруживање';

  @override
  String get joinReqNone => 'Нико не чека.';

  @override
  String get settingsInvitesSection => 'Позивнице у заједнице';

  @override
  String get settingsInvitesSharedOnlyTitle =>
      'Позивнице у заједнице само од људи са којима сте у групи';

  @override
  String get settingsInvitesSharedOnlyNote =>
      'Позивнице од свих осталих биће одбијене.';

  @override
  String get joinInviteFromStranger =>
      'Прихватате позивнице у заједнице само од људи са којима сте у групи. Да бисте се придружили, искључите то у Подешавања › Приватност и безбедност › Блокирани налози.';

  @override
  String get joinRequestNoticeText => 'Нови захтев за придруживање';

  @override
  String get joinRequestNoticeDismiss => 'Одбаци';

  @override
  String get joinReqPausedNote =>
      'Позивнице су паузиране. Захтеве сада можете одбити, а одобрити их када пауза истекне.';

  @override
  String get moderationSectionDepartedTimeouts => 'Утишани након одласка';

  @override
  String get moderationDepartedTimeoutsNote =>
      'Ово утишавање се враћа ако се особа поново придружи.';

  @override
  String get moderationNoDepartedTimeouts => 'Нико ко је отишао није утишан.';

  @override
  String moderationDepartedTimeoutUntil(String time) {
    return 'До $time';
  }

  @override
  String moderationLiftTimeout(String username) {
    return 'Укини утишавање за $username';
  }

  @override
  String joinReqAskedAt(String date) {
    return 'Затражено $date';
  }

  @override
  String joinReqApprove(String username) {
    return 'Одобри $username';
  }

  @override
  String joinReqReject(String username) {
    return 'Одбиј $username';
  }

  @override
  String get joinReqDeclineButton => 'Одбиј';

  @override
  String get joinReqApproveButton => 'Одобри';

  @override
  String get joinReqRejectedSnack => 'Захтев је одбијен.';

  @override
  String communityRemoveTitle(String username) {
    return 'Уклонити $username из заједнице?';
  }

  @override
  String get communityRemoveMessage =>
      'Члан одмах губи приступ свим каналима. Поруке које су већ на његовим уређајима се не бришу.';

  @override
  String get communityRemoveConfirm => 'Уклони';

  @override
  String get communityLeaveTitle => 'Напустити ову заједницу?';

  @override
  String get communityLeave => 'Напусти заједницу';

  @override
  String get communityLeaveDetail =>
      'Напуштате све канале одједном. Поново се можете придружити новим линком.';

  @override
  String get communityLeaveConfirm => 'Напусти';

  @override
  String get pollComposerTitle => 'Нова анкета';

  @override
  String get pollQuestionLabel => 'Питање';

  @override
  String pollOptionLabel(String number) {
    return 'Опција $number';
  }

  @override
  String get pollAddOption => 'Додај опцију';

  @override
  String get pollRemoveOption => 'Уклони опцију';

  @override
  String get pollMultipleChoice => 'Дозволи више одговора';

  @override
  String get pollSend => 'Пошаљи анкету';

  @override
  String get pollInvalidHint => 'Додајте питање и бар две различите опције.';

  @override
  String get pollVisibleNotice =>
      'Сви у овом разговору виде ко је за шта гласао.';

  @override
  String pollVoteTotal(String count) {
    return 'Гласова: $count';
  }

  @override
  String get pollChooseOne => 'Изаберите једну опцију';

  @override
  String get pollChooseSeveral => 'Изаберите једну или више опција';

  @override
  String get pollClose => 'Затвори анкету';

  @override
  String get pollClosedNotice => 'Ова анкета је затворена.';

  @override
  String get voiceNoteRecord => 'Сними гласовну поруку';

  @override
  String get voiceNoteStop => 'Заустави и приложи';

  @override
  String get voiceNoteDiscard => 'Одбаци снимак';

  @override
  String voiceNoteRecording(String time) {
    return 'Снимање $time';
  }

  @override
  String get voiceNotePermissionDenied =>
      'Приступ микрофону је искључен. Дозволите га у подешавањима система да бисте снимали.';

  @override
  String get voiceNoteRecordFailed => 'Снимање није могло да почне.';

  @override
  String get voiceNotePlay => 'Пусти';

  @override
  String get voiceNotePause => 'Паузирај';

  @override
  String voiceNoteSemantics(String size) {
    return 'Гласовна порука, $size';
  }

  @override
  String get voiceNotePlayFailed => 'Гласовна порука није могла да се пусти.';

  @override
  String get callStartVoice => 'Гласовни позив';

  @override
  String get callStartVideo => 'Видео позив';

  @override
  String get callUnknownContact => 'Непознат контакт';

  @override
  String get callIncoming => 'Долазни позив';

  @override
  String get callIncomingVideo => 'Долазни видео позив';

  @override
  String get callRinging => 'Позивам…';

  @override
  String get callConnecting => 'Повезујем…';

  @override
  String get callInProgress => 'Позив у току';

  @override
  String get callAccept => 'Прихвати';

  @override
  String get callDecline => 'Одбиј';

  @override
  String get callHangUp => 'Прекини';

  @override
  String get callMute => 'Искључи звук';

  @override
  String get callUnmute => 'Укључи звук';

  @override
  String get callSpeaker => 'Звучник';

  @override
  String get callCameraOff => 'Искључи камеру';

  @override
  String get callCameraOn => 'Укључи камеру';

  @override
  String get callDismiss => 'Затвори';

  @override
  String get callBack => 'Узврати позив';

  @override
  String callNoticeMissed(String name) {
    return 'Пропуштен позив: $name';
  }

  @override
  String callNoticeDeclined(String name) {
    return '$name је одбио/ла позив';
  }

  @override
  String callNoticeNoAnswer(String name) {
    return '$name се није јавио/ла';
  }

  @override
  String callNoticeBusy(String name) {
    return '$name је звао/ла док сте били у другом позиву';
  }

  @override
  String get callNoticeFailed =>
      'Позив није успео да се повеже. За позиве је потребна подешена релејна (TURN) услуга сервера.';

  @override
  String get roomStart => 'Групни позив';

  @override
  String get roomTitle => 'Групни позив';

  @override
  String get roomJoining => 'Придружујем се…';

  @override
  String get roomConnected => 'У позиву';

  @override
  String get roomEncryptedNote =>
      'Глас и видео су шифровани с краја на крај. Сервер их преноси, али не може да их чује.';

  @override
  String get roomLeave => 'Напусти';

  @override
  String get roomYou => 'Ви';

  @override
  String get roomMute => 'Искључи звук';

  @override
  String get roomUnmute => 'Укључи звук';

  @override
  String get roomShareScreen => 'Подели екран';

  @override
  String get roomStopSharing => 'Заустави дељење';

  @override
  String get roomFailedFull => 'Овај позив је пун.';

  @override
  String get roomFailedUnavailable =>
      'Групни позиви нису подешени на овом серверу.';

  @override
  String get roomFailedWelcome =>
      'Безбедно придруживање није успело. Покушајте поново.';

  @override
  String get roomFailedOther => 'Позив није могао да се настави.';

  @override
  String get roomFailedCryptor =>
      'Овај уређај не може да заштити медије позива, па се није придружио.';

  @override
  String roomPeople(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count особа',
      few: '$count особе',
      one: '$count особа',
    );
    return '$_temp0';
  }

  @override
  String get roomCameraOn => 'Укључи камеру';

  @override
  String get roomCameraOff => 'Искључи камеру';

  @override
  String get roomPickSourceTitle => 'Изаберите шта желите да поделите';

  @override
  String get roomSourceScreen => 'Екран';

  @override
  String get roomSourceWindow => 'Прозор';

  @override
  String get roomSharingYou => 'Делите свој екран';

  @override
  String get roomNoticeCamera => 'Камера није могла да се покрене.';

  @override
  String get roomNoticeScreen => 'Екран није могао да се подели.';

  @override
  String get roomNoticeNoSource => 'Нема екрана ни прозора за дељење.';

  @override
  String get roomNoticeVideoFull =>
      'У овом позиву има превише људи за видео. Само глас.';

  @override
  String roomTileScreen(String name) {
    return 'Екран: $name';
  }

  @override
  String get moderationTitle => 'Модерација';

  @override
  String get moderationDetail =>
      'Забране, утишавање чланова, спори режим, паузирање позивница и дневник активности';

  @override
  String get moderationLoadFailed => 'Није могуће учитати';

  @override
  String memberModerateTooltip(String username) {
    return 'Модерирај $username';
  }

  @override
  String get memberBanAction => 'Забрани…';

  @override
  String get memberTimeoutAction => 'Привремено утишај…';

  @override
  String get memberTimeoutLift => 'Укини утишавање';

  @override
  String memberTimedOutUntil(String time) {
    return 'Утишан/а до $time';
  }

  @override
  String memberServerTimeoutUntil(String time) {
    return 'Утишан/а до $time (само на серверу)';
  }

  @override
  String get memberTimeoutApplyToRecord => 'Примените на запис';

  @override
  String get memberTimeoutAppliedToRecord => 'Утишавање је додато у запис.';

  @override
  String banTitle(String username) {
    return 'Забранити налог $username?';
  }

  @override
  String get banMessage =>
      'Налог се уклања из заједнице и не може да се врати док се забрана не укине.';

  @override
  String get banConfirm => 'Забрани';

  @override
  String timeoutTitle(String username) {
    return 'Колико дуго утишати $username?';
  }

  @override
  String get timeoutDone => 'Утишавање је постављено.';

  @override
  String get moderationSectionInvites => 'Позивнице';

  @override
  String get moderationInvitesOpen => 'Позивни линкови раде нормално.';

  @override
  String moderationInvitesPaused(String time) {
    return 'Паузирано до $time.';
  }

  @override
  String get moderationPauseInvites => 'Паузирај позивнице';

  @override
  String get moderationResumeInvites => 'Поново укључи позивнице';

  @override
  String get moderationSectionSlow => 'Спори режим';

  @override
  String get moderationSlowOff => 'Искључено';

  @override
  String moderationSlowEvery(String interval) {
    return 'Једна порука на сваких $interval';
  }

  @override
  String moderationSlowTitle(String channel) {
    return 'Спори режим у каналу $channel';
  }

  @override
  String get moderationSectionBans => 'Забрањени налози';

  @override
  String get moderationNoBans => 'Нема забрањених налога.';

  @override
  String moderationUnban(String username) {
    return 'Укини забрану за $username';
  }

  @override
  String get moderationBanEnforced =>
      'Апликације чланова такође одбијају да поново додају овај налог.';

  @override
  String get moderationBanNotInRecord =>
      'Ову забрану спроводи само сервер. Апликације чланова је још не проверавају.';

  @override
  String get moderationBanRecordOnly =>
      'Апликације чланова одбијају да поново додају овај налог. Сервер га више не забрањује.';

  @override
  String moderationBanApply(String username) {
    return 'Нека апликације чланова спроводе забрану за $username';
  }

  @override
  String get moderationSectionLog => 'Дневник активности';

  @override
  String get moderationNoEvents => 'Још ништа.';

  @override
  String moderationLogKick(String actor, String target) {
    return '$actor је уклонио/ла $target';
  }

  @override
  String moderationLogBan(String actor, String target) {
    return '$actor је забранио/ла налог $target';
  }

  @override
  String moderationLogUnban(String actor, String target) {
    return '$actor је укинуо/ла забрану за $target';
  }

  @override
  String moderationLogTimeout(String actor, String target) {
    return '$actor је утишао/ла $target';
  }

  @override
  String moderationLogTimeoutCleared(String actor, String target) {
    return '$actor је укинуо/ла утишавање за $target';
  }

  @override
  String moderationLogSlowMode(String actor) {
    return '$actor је променио/ла спори режим';
  }

  @override
  String moderationLogInvitesPaused(String actor) {
    return '$actor је паузирао/ла позивнице';
  }

  @override
  String moderationLogInvitesResumed(String actor) {
    return '$actor је поново укључио/ла позивнице';
  }

  @override
  String get c6ReportMessage => 'Пријави поруку';

  @override
  String get c6ReportTitle => 'Пријави ову поруку';

  @override
  String get c6ReportIntro =>
      'Овим се шаље ова једна порука и разлог који изаберете, са оним што је потребно да се провери, људима који овде обрађују пријаве. Запечаћена је, па је сам сервер не може прочитати. Ништа друго из ћаскања се не шаље.';

  @override
  String get c6ReportPreviewLabel => 'Ова порука ће бити послата';

  @override
  String get c6ReportPreviewNoText =>
      'Порука без текста, на пример прилог. Шаљу се њени подаци, укључујући кључ којим се датотека отвара, али не и сама датотека.';

  @override
  String get c6ReportReasonLabel => 'Зашто пријављујете ову поруку?';

  @override
  String get c6ReportReasonNote =>
      'Разлог виде само они који добију пријаву. Запечаћен је заједно са поруком.';

  @override
  String get c6ReportReasonSpam => 'Нежељене поруке или превара';

  @override
  String get c6ReportReasonHarassment => 'Узнемиравање или малтретирање';

  @override
  String get c6ReportReasonHate => 'Говор мржње';

  @override
  String get c6ReportReasonViolence => 'Претње или насиље';

  @override
  String get c6ReportReasonSexual => 'Сексуални садржај';

  @override
  String get c6ReportReasonChildSafety => 'Угрожава дете';

  @override
  String get c6ReportReasonSelfHarm => 'Самоповређивање или самоубиство';

  @override
  String get c6ReportReasonPrivateInfo => 'Дели нечије приватне податке';

  @override
  String get c6ReportReasonOther => 'Нешто друго';

  @override
  String get c6ReportSend => 'Пошаљи пријаву';

  @override
  String get c6ReportSent => 'Пријава је послата.';

  @override
  String c6ReportRecipientCount(int count) {
    return 'Власника сервера који добијају копију: $count';
  }

  @override
  String get c6ReportPinTitle => 'Проверите кључеве власника';

  @override
  String get c6ReportPinBody =>
      'Замолите сваког власника да вам прочита код из Подешавања, Пријаве, на свом уређају. Ако се поклапа, верујте му. Ако се не поклапа, не шаљите пријаву.';

  @override
  String c6ReportOwnerKey(String owner, String fingerprint) {
    return 'Власник $owner: $fingerprint';
  }

  @override
  String get c6ReportKeyChanged =>
      'Кључ овог власника се променио откад сте му последњи пут веровали. Питајте га да ли га је променио.';

  @override
  String get c6ReportKeyMissing =>
      'Власник коме сте раније веровали сада не добија копију. Могуће је да је сервер задржава.';

  @override
  String get c6ReportTrust => 'Верујем, настави';

  @override
  String get c6ReportCommunityUnavailable =>
      'Ова заједница нема проверене улоге, па апликација не зна ко су њени модератори.';

  @override
  String get c6ReportModeratorKeysPending =>
      'Кључ ниједног модератора још није стигао на овај уређај. Кључеви стижу преко заједнице. Покушајте поново касније.';

  @override
  String c6ReportModeratorCount(int count) {
    return 'Модератора који добијају копију: $count';
  }

  @override
  String c6ReportModeratorsUnconfirmed(int count) {
    return 'Модератора чији кључ још није стигао на овај уређај и који не добијају копију: $count';
  }

  @override
  String get c6ReportNoOwnerKey =>
      'Ниједан власник сервера још не може да прима пријаве. Замолите власника да подеси кључ за пријаве.';

  @override
  String get c6ReportNotReportable =>
      'Ова порука се не може пријавити. Примљена је пре увођења пријава, послата је без доказа или је обрисана.';

  @override
  String get c6ReportKeysNotPinned =>
      'Један кључ власника још није проверен. Поново отворите пријаву и проверите га.';

  @override
  String get c6ReportAlready => 'Већ сте пријавили ову поруку.';

  @override
  String get c6ReportUnavailable =>
      'Пријављивање није доступно у овој верзији.';

  @override
  String get c6ReportsTitle => 'Пријаве';

  @override
  String get c6ReportsSettingsDetail =>
      'Поруке које су вам људи пријавили као власнику сервера';

  @override
  String get c6ReportsKeySection => 'Кључ за пријаве';

  @override
  String get c6ReportsKeyNone =>
      'Овај уређај нема кључ за пријаве. Без њега вам нико не може слати пријаве.';

  @override
  String get c6ReportsKeyActive =>
      'Овај уређај држи ваш кључ за пријаве. Прочитајте његов код људима који траже да га провере.';

  @override
  String c6ReportsKeyCode(String fingerprint) {
    return 'Код: $fingerprint';
  }

  @override
  String get c6ReportsKeyCreate => 'Направи кључ за пријаве';

  @override
  String get c6ReportsKeyCreateTitle => 'Направити нови кључ за пријаве овде?';

  @override
  String get c6ReportsKeyCreateBody =>
      'Ако већ имате кључ за пријаве на другом уређају, овај га замењује. Пријаве већ послате на стари кључ отварају се само на уређају који још држи тај кључ, а на овом су изгубљене. Људи морају да верују вашем новом кључу пре следеће пријаве.';

  @override
  String get c6ReportsKeyReplace => 'Замени кључ';

  @override
  String get c6ReportsKeyPublish => 'Објави кључ поново';

  @override
  String get c6ReportsKeyReady => 'Кључ за пријаве је објављен.';

  @override
  String get c6ReportsKeyChangedMeanwhile =>
      'Други уређај је променио ваш кључ за пријаве док сте одлучивали. Овде ништа није промењено. Проверите кључ испод и изаберите поново.';

  @override
  String get c6ReportsEmpty => 'Нема пријава';

  @override
  String get c6ReportsEmptyDetail =>
      'Пријаве се чувају док их не одбаците, а најдуже 90 дана.';

  @override
  String get c6ReportsCommunity => 'Пријаве заједнице';

  @override
  String get c6ReportsCommunityUnavailable =>
      'Пријаве у заједници иду њеним модераторима. Модератор их отвара из заједнице.';

  @override
  String c6ReportsFiled(String when) {
    return 'Пријављено $when';
  }

  @override
  String c6ReportsFiledBy(String reporter, String when) {
    return 'Пријавилац: $reporter, $when';
  }

  @override
  String c6ReportsWhere(String place) {
    return 'У: $place';
  }

  @override
  String get c6ReportsLocked => 'Не може да се отвори';

  @override
  String get c6ReportsLockedNoSeed =>
      'Овај уређај нема кључ за пријаве, па не може да отвори ову пријаву. Отворите је на уређају који је направио ваш кључ.';

  @override
  String get c6ReportsLockedOtherKey =>
      'Послато на старији кључ за пријаве који овај уређај не држи.';

  @override
  String get c6ReportsLockedDamaged =>
      'Ова пријава је оштећена или није била намењена вама.';

  @override
  String get c6ReportsMessageLabel => 'Пријављена порука';

  @override
  String get c6ReportsNoText =>
      'Није текстуална порука. Њени подаци, укључујући кључ којим се датотека отвара, налазе се у пријави, али не и сама датотека.';

  @override
  String c6ReportsReporter(String account) {
    return 'Пријавилац: $account';
  }

  @override
  String c6ReportsReason(String reason) {
    return 'Разлог који је навео пријавилац: $reason';
  }

  @override
  String c6ReportsRowReason(String reason) {
    return 'Разлог пријавиоца: $reason';
  }

  @override
  String get c6ReportsReasonNone =>
      'Разлог није наведен. Пријаве из старијих верзија апликације га немају.';

  @override
  String get c6ReportsReasonNotChecked =>
      'Провера обухвата само поруку, не и разлог.';

  @override
  String c6ReportsSender(String account) {
    return 'Пошиљалац: $account';
  }

  @override
  String get c6ReportsCheck => 'Провери према записима сервера';

  @override
  String get c6ReportsChecking => 'Проверавам…';

  @override
  String get c6ReportsCheckNote =>
      'Провером сервер сазнаје о којој се поруци ради у овој пријави.';

  @override
  String get c6ReportsWhyNotCertain => 'Зашто није сигурно?';

  @override
  String get c6ReportsWhyNotCertainCommon =>
      'Чак и поклапање показује само да се запис сервера слаже да је овај налог послао тачно ову поруку у овом разговору. Не показује шта је било пре или после ње, ни шта је њоме мишљено, и поуздано је само колико и тај запис.';

  @override
  String get c6ReportsCopyText => 'Копирај текст поруке';

  @override
  String get c6ReportsCopied => 'Текст поруке је копиран.';

  @override
  String get c6ReportsNothingBacksUp =>
      'Овде ништа не потврђује ову пријаву. Можете да је одбаците.';

  @override
  String get c6VerdictVerified => 'Поклапа се са записом сервера';

  @override
  String get c6VerdictVerifiedDetail =>
      'Сервер је забележио баш ову поруку овог пошиљаоца у овом разговору. То је поуздано само колико и сопствени запис сервера.';

  @override
  String get c6VerdictMismatch => 'Не поклапа се';

  @override
  String get c6VerdictMismatchDetail =>
      'Запис сервера се не слаже са овом пријавом. Сматрајте је недоказаном или лажном.';

  @override
  String get c6VerdictGone => 'Не може да се провери';

  @override
  String get c6VerdictGoneDetail =>
      'Сервер више нема ову поруку, па нема шта да се упореди.';

  @override
  String get c6VerdictUnfranked => 'Не може да се докаже';

  @override
  String get c6VerdictUnfrankedDetail =>
      'Ову поруку је послала апликација која не додаје доказ.';

  @override
  String get c6ReportsDismiss => 'Одбаци пријаву';

  @override
  String get c6ReportsDismissTitle => 'Одбацити ову пријаву?';

  @override
  String get c6ReportsDismissBody =>
      'Ово заувек уклања вашу копију. Остали власници задржавају своје.';

  @override
  String get c6ReportsDismissed => 'Пријава је одбачена.';

  @override
  String get c6ReportsKeyElsewhere =>
      'Ваш кључ за пријаве је на другом уређају. Пријаве за њега се отварају тамо, не овде.';

  @override
  String get c6ReportsKeyReplacedElsewhere =>
      'Други уређај је заменио ваш кључ за пријаве. Нове пријаве иду на кључ испод; овај уређај отвара само пријаве послате на његов старији кључ.';

  @override
  String get c6ReportsKeyUnpublished =>
      'Овај уређај држи кључ за пријаве који још није објављен. Објавите га да би вам људи могли слати пријаве.';

  @override
  String get c6SignOutSeedWarning =>
      'Овај уређај држи ваш кључ за пријаве. Одјавом се он брише, а пријаве већ послате на њега више се не могу отворити. Прво обрадите своје пријаве.';

  @override
  String get autoBackupTitle => 'Аутоматске резервне копије';

  @override
  String get autoBackupIntro =>
      'Сваког дана овај уређај прави резервну копију ваших разговора, закључану вашим кључем за опоравак. Само тај кључ је отвара; сервер не може. Нова копија замењује стару. Нестајуће поруке се никада не копирају.';

  @override
  String get autoBackupIntroPhone =>
      'Овај телефон прави резервну копију ваших разговора када отворите апликацију, највише једном дневно, закључану вашим кључем за опоравак. Само тај кључ је отвара; сервер не може. Нова копија замењује стару. Нестајуће поруке се никада не копирају.';

  @override
  String autoBackupLast(String date) {
    return 'Последња копија $date';
  }

  @override
  String get autoBackupPending => 'Прва копија још није направљена';

  @override
  String get autoBackupServerOff => 'Овај сервер има искључене резервне копије';

  @override
  String get autoBackupNoKey =>
      'Сачувајте кључ за опоравак да бисте укључили резервне копије';

  @override
  String get autoBackupNeedsKeyHere =>
      'Унесите кључ за опоравак да бисте укључили резервне копије овде';

  @override
  String get autoBackupKeyChanged =>
      'Ваш кључ за опоравак је промењен. Унесите нови кључ да би се копије наставиле овде.';

  @override
  String get autoBackupErrorNetwork =>
      'Последња копија није стигла до сервера. Покушаће поново.';

  @override
  String get autoBackupErrorSpace =>
      'Простор за копије је пун. Последња добра копија се чува.';

  @override
  String get autoBackupErrorTooLarge =>
      'Ваша историја је превелика за копију. Последња добра копија се чува.';

  @override
  String get autoBackupErrorFailed =>
      'Последња копија није успела. Покушаће поново.';

  @override
  String get autoBackupStale => 'Нема копије више од недељу дана.';

  @override
  String get autoBackupPhoneNote =>
      'Овај телефон прави копију када отворите апликацију.';

  @override
  String get autoBackupNow => 'Направи копију сада';

  @override
  String get autoBackupRunning => 'Прави се копија…';

  @override
  String get autoBackupTypeKey => 'Унесите кључ за опоравак';

  @override
  String get autoBackupKeySubmit => 'Укључи резервне копије';

  @override
  String get autoBackupKeyWrong => 'То није кључ за опоравак овог налога.';

  @override
  String get autoBackupKeyOn => 'Резервне копије су укључене на овом уређају.';

  @override
  String get autoBackupPromptMessage =>
      'Сачувајте кључ за опоравак. Укључује аутоматске резервне копије и враћа ваш налог ако изгубите све уређаје.';

  @override
  String get autoBackupPromptSave => 'Сачувај кључ';

  @override
  String get autoBackupPromptLater => 'Не сада';

  @override
  String get channelPrivate => 'Приватни канал';

  @override
  String get channelPrivateDisclosure =>
      'Само изабрани чланови виде овај канал. Сервер види ко је у њему.';

  @override
  String get channelOpenDisclosure => 'Сваки члан заједнице види овај канал.';

  @override
  String get channelCreateFailed => 'Канал није направљен. Покушајте поново.';

  @override
  String get channelMembersFailed =>
      'Канал је направљен. Неки чланови нису додати. Покушајте поново да додате само те чланове.';

  @override
  String channelMembersSkipped(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$countString чланова није додато јер су у превише разговора. Додајте их касније са списка чланова канала.',
      few:
          '$countString члана нису додата јер су у превише разговора. Додајте их касније са списка чланова канала.',
      one:
          '$countString члан није додат јер је у превише разговора. Додајте га касније са списка чланова канала.',
    );
    return '$_temp0';
  }

  @override
  String get channelAdminOnly =>
      'Само власници и администратори могу да праве канале.';

  @override
  String get k1ConfirmTitle => 'Проверите кључ за опоравак';

  @override
  String get k1ConfirmDetail =>
      'Унесите га још једном да будете сигурни да га имате. Никад не напушта овај уређај.';

  @override
  String get k1ConfirmOk => 'То је ваш кључ за опоравак.';

  @override
  String get k1ConfirmMismatch =>
      'Не поклапа се. Ако сте изгубили кључ, направите нови у подешавањима кључа за опоравак.';

  @override
  String get k1SecondCopyChoose => 'Чувај другу копију у фасцикли';

  @override
  String k1SecondCopyFolder(String folder) {
    return 'Друга копија: $folder';
  }

  @override
  String get k1SecondCopyDetail =>
      'Иста закључана копија, сачувана где изаберете. Отвара је само кључ за опоравак.';

  @override
  String get k1SecondCopyFailed =>
      'Последње копирање у ову фасциклу није успело. Проверите фасциклу.';

  @override
  String get k1SecondCopyOff => 'Заустави другу копију';

  @override
  String get k1SecondCopyUnavailable =>
      'Овај уређај не може да чува другу копију. Копија остаје на серверу.';

  @override
  String get k1SecondCopyChosenFolder =>
      'Друга копија: фасцикла коју сте изабрали';

  @override
  String get k1SecondCopyPickFailed =>
      'Та фасцикла не може да се користи. Изаберите другу.';

  @override
  String get k1SecondCopySave => 'Сачувај копију';

  @override
  String get k1SecondCopySaveDetail =>
      'Чува најновију копију са овог телефона где изаберете. Отвара је само кључ за опоравак. Сачувајте је поново с времена на време: ова копија се не ажурира сама.';

  @override
  String k1SecondCopySavedAt(String date) {
    return 'Копија сачувана $date';
  }

  @override
  String get k1SecondCopyNoneYet =>
      'Са овог телефона још нема копије. Направите копију сада, па је онда сачувајте.';

  @override
  String get k1SecondCopySaveFailed =>
      'Копија није сачувана. Покушајте поново.';

  @override
  String get recoveryFollowUpRestoreDetail =>
      'Пре него што замените кључ за опоравак, можете вратити историју из копија које су направили ваши изгубљени уређаји. Оне се отварају вашим старим кључем, који за њих престаје да важи кад га замените.';

  @override
  String get recoveryFollowUpRestoreSkip => 'Прескочи';

  @override
  String get recoveryFollowUpRestoreSkipWarning =>
      'Ако прескочите, старије копије постају неупотребљиве чим замените кључ за опоравак. Прескочити ипак?';

  @override
  String get k1RestoreOpen => 'Врати из резервне копије';

  @override
  String get k1RestoreTitle => 'Враћање из резервне копије';

  @override
  String get k1RestoreIntro =>
      'Изаберите копију коју је направио неки други ваш уређај и унесите кључ за опоравак. Историја се спаја са овом; поруке које већ постоје остају.';

  @override
  String get k1RestoreLoading => 'Тражење резервних копија…';

  @override
  String get k1RestoreEmpty => 'Није пронађена копија са другог уређаја.';

  @override
  String get k1RestoreLegacyRefused =>
      'Копије у старом формату (направљене пре аутоматских копија) више се не могу вратити. Нису мењане, али их апликација не отвара.';

  @override
  String get k1RestoreLoadFailed => 'Списак резервних копија није учитан.';

  @override
  String k1RestoreEntry(String device, String date) {
    return '$device · $date';
  }

  @override
  String k1RestoreEntryPrevious(String device, String date) {
    return '$device · $date (претходна копија)';
  }

  @override
  String get k1RestoreOlderCopy => 'Старија копија';

  @override
  String get k1RestoreDeviceUnnamed => 'Уређај';

  @override
  String get k1RestoreDeviceRevoked =>
      'Овај уређај је уклоњен са вашег налога.';

  @override
  String get k1RestoreDone => 'Историја је враћена.';

  @override
  String get k1RestoreWrongKey =>
      'То није исправан кључ за опоравак овог налога.';

  @override
  String get k1RestoreOtherKey =>
      'Ова копија је закључана другим кључем за опоравак.';

  @override
  String get k1RestoreCorrupt =>
      'Копија се не може отворити. Можда је оштећена.';

  @override
  String get k1RestoreNetwork => 'Сервер није доступан. Ништа није промењено.';

  @override
  String get k1RestoreUnavailable => 'Овај уређај не може да врати копију.';

  @override
  String get connectSignInPasskey => 'Пријава приступним кључем';

  @override
  String get passkeySignInFailed =>
      'Пријава приступним кључем није успела. Покушајте поново или користите лозинку.';

  @override
  String get passkeyUnavailable =>
      'Приступни кључеви нису доступни на овом уређају или нису подешени за овај сервер.';

  @override
  String get passkeyPinRefused =>
      'Сервер је затражио приступни кључ за другу адресу, па га је апликација одбила.';

  @override
  String get apiErrorPasskeyLimit =>
      'Достигли сте границу броја приступних кључева. Прво уклоните један.';

  @override
  String get apiErrorPasskeyExists => 'Овај приступни кључ је већ додат.';

  @override
  String get apiErrorInvalidPasskey =>
      'Сервер није могао да провери тај приступни кључ.';

  @override
  String get apiErrorPasskeysOff => 'Овај сервер не нуди приступне кључеве.';

  @override
  String get settingsPasskeys => 'Приступни кључеви';

  @override
  String get settingsPasskeysDetail =>
      'Пријава закључавањем екрана уместо лозинке';

  @override
  String get passkeysIntro =>
      'Приступни кључ вас пријављује на овом уређају уместо лозинке. За промене подешавања и даље се тражи лозинка. Услуга која чува ваш приступни кључ, на пример Google или Apple, сазнаје адресу овог сервера.';

  @override
  String get passkeysNotOffered =>
      'Приступни кључеви нису доступни за овај сервер на овом уређају.';

  @override
  String get passkeysEmpty => 'Још нема приступних кључева.';

  @override
  String get passkeysAdd => 'Додај приступни кључ';

  @override
  String get passkeysAdded => 'Приступни кључ је додат.';

  @override
  String passkeyCreated(String date) {
    return 'Додат $date';
  }

  @override
  String passkeyLastUsed(String date) {
    return 'Последња употреба $date';
  }

  @override
  String get passkeyBackedUp => 'Резервна копија постоји';

  @override
  String get passkeyRename => 'Преименуј';

  @override
  String get passkeyRemove => 'Уклони';

  @override
  String get passkeyNameLabel => 'Назив';

  @override
  String get passkeyRemoveTitle => 'Уклонити овај приступни кључ?';

  @override
  String passkeyRemoveBody(String name) {
    return '„$name“ се више неће пријављивати на овај налог. Можете га поново додати касније.';
  }

  @override
  String get passkeyRemoved => 'Приступни кључ је уклоњен.';

  @override
  String get passkeyNoticeAdded =>
      'Приступни кључ је додат вашем налогу. Нисте ви? Промените лозинку.';

  @override
  String get passkeyNoticeRemoved =>
      'Приступни кључ је уклоњен са вашег налога.';

  @override
  String get passkeyNoticeDismiss => 'Одбаци';

  @override
  String get passkeyNamePrefix => 'Приступни кључ';

  @override
  String get settingsAccounts => 'Налози';

  @override
  String get settingsAccountsDetail =>
      'Пребацивање између налога на овом уређају';

  @override
  String get accountsTitle => 'Налози';

  @override
  String get accountsIntro =>
      'У једном тренутку отворен је само један налог. Остали су паузирани: за њих не стижу поруке ни обавештења док се на њих не пребаците.';

  @override
  String get accountsOpenNow => 'Отворен';

  @override
  String get accountsPending => 'Још није пријављен';

  @override
  String get accountsRemoving => 'Уклањање…';

  @override
  String get accountsNewAccount => 'Нови налог';

  @override
  String get accountsAdd => 'Додај налог';

  @override
  String accountsFull(String count) {
    return 'Овај уређај држи $count налога, највише што може. Уклоните један да бисте додали други.';
  }

  @override
  String get accountsSameServer =>
      'Овај сервер може да закључи да су ови налози на истом уређају.';

  @override
  String get accountsSwitching => 'Пребацивање…';

  @override
  String accountsSwitchTo(String name) {
    return 'Пребаци на $name';
  }

  @override
  String get accountsRemove => 'Уклони са овог уређаја';

  @override
  String accountsRemoveTitle(String name) {
    return 'Уклонити $name са овог уређаја?';
  }

  @override
  String get accountsRemoveBody =>
      'Налог се одјављује, а његове поруке и кључеви бришу са овог уређаја. Налог остаје на свом серверу. Ако више нећете користити овај уређај, уклоните га са листе уређаја налога на другом уређају.';

  @override
  String get accountsPushFailTitle => 'Ипак пребацити?';

  @override
  String accountsPushFailBody(String name) {
    return 'Обавештења за $name нису могла да се искључе. Можда ћете добијати обавештења за овај налог док га поново не отворите.';
  }

  @override
  String get accountsSwitchAnyway => 'Ипак пребаци';

  @override
  String get accountsErrorOpen =>
      'Тај налог није могао да се отвори. Претходни налог је поново отворен.';

  @override
  String get accountsErrorRegistry => 'Списак налога није могао да се сачува.';

  @override
  String get accountsErrorRemove =>
      'Налог није могао да се уклони. Покушајте поново.';

  @override
  String get accountsDuplicate =>
      'Овај уређај већ има тај налог, па је додатна пријава уклоњена. Уклоните сувишни унос овог уређаја са листе уређаја налога.';

  @override
  String get accountsBack => 'Назад на моје налоге';

  @override
  String get settingsSectionUpdates => 'Ажурирања';

  @override
  String get settingsAutoUpdateCheck => 'Аутоматски проверавај ажурирања';

  @override
  String get settingsAutoUpdateCheckDetail =>
      'Проверавај нове верзије при покретању';

  @override
  String get settingsCheckForUpdates => 'Провери ажурирања';

  @override
  String get settingsCheckingForUpdates => 'Провера ажурирања…';

  @override
  String get settingsUpdateUpToDate => 'Veritra је ажурирана';

  @override
  String settingsUpdateAvailable(String version) {
    return 'Верзија $version је доступна';
  }

  @override
  String get settingsUpdateError => 'Провера ажурирања није успела';

  @override
  String get settingsUpdateDisabled =>
      'Аутоматска провера ажурирања је искључена';

  @override
  String get settingsUpdateUnavailable =>
      'Провера ажурирања није доступна у овој верзији';

  @override
  String get settingsUpdateDownload => 'Преузмите ажурирање';

  @override
  String get settingsUpdateDownloading => 'Преузимање ажурирања…';

  @override
  String get settingsUpdateDownloadFailed =>
      'Ажурирање није могло да се преузме или провери';

  @override
  String get settingsUpdateRestart => 'Поново покрените ради ажурирања';

  @override
  String settingsUpdateReady(String version) {
    return 'Верзија $version је спремна';
  }

  @override
  String get settingsScreenGuard => 'Заштита екрана';

  @override
  String get settingsScreenGuardDetail =>
      'Блокира снимке екрана и читање екрана од стране AI асистената у ћаскањима.';

  @override
  String get communityInfoTitle => 'Категорије и иконица';

  @override
  String get communityIconChoose => 'Изабери иконицу';

  @override
  String get communityIconRemove => 'Уклони иконицу';

  @override
  String get communityCategories => 'Категорије';

  @override
  String get communityCategoryNew => 'Нова категорија';

  @override
  String get communityCategoryName => 'Назив категорије';

  @override
  String get communityCategoryRename => 'Преименуј категорију';

  @override
  String get communityCategoryDelete => 'Избриши категорију';

  @override
  String get communityCategoryDeleteConfirm =>
      'Избрисати ову категорију? Њени канали остају и приказују се без категорије.';

  @override
  String get communityCategoryPlaceholder => 'Категорија';

  @override
  String get communityCategoryNone => 'Без категорије';

  @override
  String get communityChannelPlaces => 'Где су канали';

  @override
  String get communityInfoSaveFailed => 'Чување није успело. Покушајте поново.';

  @override
  String get communityInfoOpen => 'Категорије и иконица';

  @override
  String get rolesTitle => 'Улоге';

  @override
  String get rolesDetail => 'Проверава апликација сваког члана, а не сервер.';

  @override
  String get rolesNoRecord =>
      'Ова група је направљена пре проверених улога, па су приказане улоге оне које каже сервер.';

  @override
  String get rolesUnavailable =>
      'Улоге тренутно не могу да се прочитају на овом уређају.';

  @override
  String rolesYou(String name) {
    return '$name (ви)';
  }

  @override
  String get rolesElector => 'Гласа за новог власника';

  @override
  String get rolesMakeAdmin => 'Постави за администратора';

  @override
  String get rolesMakeModerator => 'Постави за модератора';

  @override
  String get rolesMakeMember => 'Постави за члана';

  @override
  String get rolesStepDown => 'Одступи';

  @override
  String rolesChangeTitle(String name) {
    return 'Променити улогу: $name?';
  }

  @override
  String rolesChangeMessage(String name, String role) {
    return '$name постаје $role. Сви у групи виде промену.';
  }

  @override
  String get rolesChangeConfirm => 'Промени улогу';

  @override
  String get rolesStepDownTitle => 'Одустати од улоге?';

  @override
  String get rolesStepDownMessage =>
      'Постајете члан. Само неко са вишом улогом може да вам врати улогу.';

  @override
  String get rolesElectorOn => 'Дозволи гласање за новог власника';

  @override
  String get rolesElectorOff => 'Забрани гласање за новог власника';

  @override
  String get rolesTransfer => 'Предај власништво';

  @override
  String rolesTransferConfirm(String name) {
    return 'Предати ову групу кориснику $name? Постајете администратор.';
  }

  @override
  String get rolesOwnership => 'Власништво';

  @override
  String rolesElectionOpen(String votes, String total) {
    return 'Избор власника је у току. Гласова: $votes од $total.';
  }

  @override
  String get rolesElectionNone =>
      'Ако власник није ту дуже од 30 дана, администратори могу да изаберу новог.';

  @override
  String get rolesStartElection => 'Покрени избор власника';

  @override
  String rolesVoteFor(String name) {
    return 'Гласај за: $name';
  }

  @override
  String get rolesCloseElection => 'Заврши избор';

  @override
  String get rolesOwnerCancelNote =>
      'Ви сте власник: ваша апликација сама завршава овај избор.';

  @override
  String get rolesEarlyWin =>
      'Ова предаја је дошла раније него што овај уређај дозвољава: 30 дана без власника и 7 дана отвореног избора, оба по његовом сату. Питајте остале чланове да ли је то било очекивано.';

  @override
  String get rolesElectorHint =>
      'Администратори без ознаке за гласање не могу да изаберу новог власника ако вас нема. Дајте је администраторима којима верујете.';

  @override
  String get rolesOnlyAdminsPost => 'Само администратори објављују';

  @override
  String get rolesRulesSection => 'Правила групе';

  @override
  String get rolesPinsAdminsOnly => 'Само администратори могу да закаче поруке';

  @override
  String get rolesPinsAdminsOnlyDetail =>
      'Када је укључено, само власник и администратори могу да закаче или откаче поруку. Апликација сваког члана занемарује качења свих осталих.';

  @override
  String get rolesChannelInfoRestricted =>
      'Само модератори и администратори могу да мењају називе канала';

  @override
  String get rolesChannelInfoRestrictedDetail =>
      'Када је укључено, само власник, администратори и модератори могу да мењају називе и теме канала. Апликација сваког члана занемарује измене свих осталих.';

  @override
  String get rolesRulesAdminsOnly =>
      'Само власник и администратори могу да мењају ова правила.';

  @override
  String get channelHistoryTitle => 'Историја за нове чланове';

  @override
  String get channelHistoryFullLabel =>
      'Људи који се придруже касније могу да читају раније објаве';

  @override
  String get channelHistoryOnConfirm =>
      'Нове објаве ће моћи да читају и људи који се придруже касније.';

  @override
  String get channelHistoryOnEarlier =>
      'Објаве направљене пре него што ово укључите остају скривене од њих.';

  @override
  String get channelHistoryOffConfirm =>
      'Људи који се придруже касније неће видети раније објаве.';

  @override
  String get channelHistoryOffKept =>
      'Чланови који већ имају раније објаве задржавају их.';

  @override
  String get channelHistoryOffAgain =>
      'Ако га касније поново укључите, нови чланови ће видети само објаве направљене после тога.';

  @override
  String get channelHistoryProofConfirm =>
      'Објаве су потписане, па се може доказати ко је написао објаву. Свако ко добије историју овог канала, на пример копију са сервера заједно са кључем са уређаја једног члана, може да покаже ко је написао сваку објаву. Аутори не могу да порекну своје објаве.';

  @override
  String get channelHistoryProofLine =>
      'Може се доказати ко је написао сваку објаву';

  @override
  String get channelHistoryProofAccept => 'Укључи';

  @override
  String get channelHistoryLineFull =>
      'Нове објаве могу да читају и људи који се придруже касније';

  @override
  String get channelHistoryLineFromJoin =>
      'Нове објаве могу да читају само људи који су чланови када су послате';

  @override
  String get channelHistoryPending => 'Чека се да промена прође';

  @override
  String get channelHistoryTimeout => 'Промена није прошла. Покушајте поново.';

  @override
  String get channelHistoryLost =>
      'Други администратор је истовремено променио ово подешавање. Проверите га и покушајте поново.';

  @override
  String get channelHistoryPaused =>
      'Историја за нове чланове је паузирана до следеће промене чланства.';

  @override
  String get channelHistoryEarlier => 'Учитај раније објаве';

  @override
  String get channelHistoryAttachmentHidden =>
      'Прилог од пре вашег придруживања';

  @override
  String get channelHistoryFormerMember => 'Од бившег члана';

  @override
  String get channelHistoryFormerMemberUnnamed => 'Бивши члан';

  @override
  String get channelConvertToPrivate => 'Учини овај канал приватним';

  @override
  String get channelConvertToOpen => 'Учини овај канал отвореним';

  @override
  String get channelConvertOpenTitle => 'Учинити овај канал отвореним?';

  @override
  String get channelConvertOpenConfirm =>
      'Раније објаве у овом каналу постаће видљиве свима који могу да читају отворени канал, укључујући чланове заједнице који никада нису били у овом приватном каналу.';

  @override
  String get channelConvertOpenConfirmKept =>
      'Раније објаве у овом каналу остају код оних који су их већ имали. Чланови заједнице који никада нису били у овом приватном каналу видеће само објаве настале након што канал постане отворен.';

  @override
  String get channelConvertOpenAccept => 'Учини отвореним';

  @override
  String get channelConvertPrivateTitle => 'Учинити овај канал приватним?';

  @override
  String get channelConvertPrivatePick =>
      'Сви означени биће додати у приватни канал и задржаће његове раније објаве. Свако коме уклоните ознаку губи приступ каналу и његовим ранијим објавама.';

  @override
  String get channelConvertPrivateNoReaders =>
      'Још нико други не чита овај канал.';

  @override
  String get channelConvertReadersFailed =>
      'Није могуће учитати ко чита овај канал. Покушајте поново.';

  @override
  String get channelConvertPrivateAccept => 'Учини приватним';

  @override
  String channelConvertNotAdded(String names) {
    return 'Канал је сада приватан, али ови означени читаоци нису могли да буду додати: $names. Додајте их са списка чланова канала.';
  }

  @override
  String get c6VerdictSenderUnverified => 'Пошиљалац није потврђен';

  @override
  String get c6VerdictSenderUnverifiedDetail =>
      'Порука се поклапа, али кључ пошиљаоца није могао да се провери у његовој потписаној листи уређаја.';

  @override
  String get c6VerdictServerTrusted => 'Поклапа се, ако је сервер поштен';

  @override
  String get c6VerdictServerTrustedDetail =>
      'Доказ се слаже, али је овај уређај први пут добио потписану листу уређаја пошиљаоца од сервера тек пошто је ова пријава стигла. Непоштен сервер је могао да измисли ту листу и овај доказ. Сматрајте пошиљаоца непотврђеним осим ако верујете серверу.';

  @override
  String get c6VerdictNotDesignated => 'Није доказиво вама';

  @override
  String get c6VerdictNotDesignatedDetail =>
      'Порука се поклапа, али је послата без имена и није учињена доказивом вашем тренутном кључу за пријаве. Апликација пошиљаоца није запамтила ваш кључ, или сте од тада заменили кључ. Овде не може да се докаже.';

  @override
  String get c6VerdictProofFailed => 'Доказ се не слаже';

  @override
  String get c6VerdictProofFailedDetail =>
      'Порука се поклапа, али њен доказ за вас се не слаже са пошиљаоцем којег наводи. Не ослањајте се на то ко ју је послао.';

  @override
  String get l2SealedProvableNone =>
      'На овом уређају још није запамћен кључ за пријаве ниједног власника. Порука коју пошаљете без имена тада не може никоме да се докаже ако буде пријављена. Апликација памти кључеве власника када их сервер први пут наведе.';

  @override
  String l2SealedProvableOwners(int count) {
    return 'Порука коју пошаљете без имена може, ако буде пријављена, да се докаже само власницима чије је кључеве за пријаве ова апликација запамтила: $count. Само они могу да провере доказ; он никог другог не убеђује.';
  }

  @override
  String get l2SealedKeyTitle => 'Слање без вашег имена';

  @override
  String get l2SealedKeyTile => 'Поруке без вашег имена';

  @override
  String get l2SealedOn => 'Укључено';

  @override
  String get l2SealedOff => 'Искључено';

  @override
  String get l2SealedSummaryOn =>
      'Сервер доставља ваше поруке а да не сазна ко их је послао.';

  @override
  String get l2SealedSummaryChanged =>
      'Паузирано: кључ сервера се променио. Ваше поруке носе ваше име.';

  @override
  String get l2SealedSummaryNotOffered =>
      'Овај сервер то тренутно не нуди, па ваше поруке носе ваше име.';

  @override
  String get l2SealedTechnicalDetails => 'Технички детаљи';

  @override
  String get l2SealedKeyIntro =>
      'Овај сервер потписује токене који омогућавају да ваше поруке стигну до њега без вашег имена. Апликација је запамтила његов кључ када га је први пут видела.';

  @override
  String get l2SealedKeyOff =>
      'Овај сервер то не нуди, па ваше поруке носе ваше име.';

  @override
  String get l2SealedKeyNone =>
      'Укључује се после следеће синхронизације са овим сервером.';

  @override
  String get l2SealedKeyPinned => 'Запамћени кључ';

  @override
  String get l2SealedKeyChanged =>
      'Док не одговорите, ваше поруке носе ваше име, као раније. Реците да само ако вам је оператер сервера то рекао: кључ направљен само за вас омогућио би серверу да издвоји ваше поруке.';

  @override
  String get l2SealedKeyNew => 'Нови кључ';

  @override
  String get l2SealedKeyAccept => 'Прихвати нови кључ';

  @override
  String get l2SealedKeyQuestion =>
      'Да ли вам је оператер сервера рекао да се његов кључ променио?';

  @override
  String get l2SealedKeyKeep => 'Не, или не знам сигурно';

  @override
  String get l2SealedKeyAcceptAnswer => 'Да, користи нови кључ';

  @override
  String get l2SealedKeyKept =>
      'Ништа се није променило. Ваше поруке носе ваше име док не прихватите нови кључ.';

  @override
  String get l2SealedKeyChangeAnswer => 'Промени одговор';

  @override
  String get l2SealedKeyAcceptWarning =>
      'Прихватите само ако вам је оператер сервера рекао да се кључ променио. Кључ направљен само за вас омогућио би серверу да ваше поруке разликује од туђих.';

  @override
  String get l2OwnerKeysReviewTile =>
      'Кључеви власника за пријаве су се променили. Прегледајте их.';

  @override
  String get l2OwnerKeysReviewIntro =>
      'Списак кључева власника за пријаве на серверу разликује се од кључева које је ова апликација запамтила. Док не прихватите промену, порука коју пошаљете без имена може да се докаже само власницима запамћеним раније.';

  @override
  String l2OwnerKeyChanged(String account) {
    return 'Власник $account има други кључ за пријаве.';
  }

  @override
  String l2OwnerKeyAdded(String account) {
    return 'Власник $account је нов.';
  }

  @override
  String l2OwnerKeyMissing(String account) {
    return 'Власник $account више није на списку.';
  }

  @override
  String get l2OwnerKeyAccept => 'Прихвати';

  @override
  String get l2OwnerKeyReject => 'Не, задржи како је било';

  @override
  String get l2OwnerKeyQuestion => 'Да ли сте очекивали ову промену?';

  @override
  String get l2OwnerKeyAcceptAnswer => 'Да, прихвати';

  @override
  String get l2OwnerKeyAcceptWarning =>
      'Прихватите само ако знате да су се власници или њихови кључеви променили. Ко има овај кључ може да провери ко је послао поруку без вашег имена ако му је покажу. Пријаве се никад не шаљу кључу прихваћеном овде; пријава тражи да упоредите кодове.';

  @override
  String get l2OwnerKeyStale =>
      'Списак се у међувремену променио. Погледајте га поново.';

  @override
  String chatPinnedCount(int current, int total) {
    return '$current од $total';
  }

  @override
  String get chatPinnedMessagesTitle => 'Закачене поруке';

  @override
  String get chatNewMessagesDivider => 'Нове поруке';

  @override
  String chatListDraftPrefix(String text) {
    return 'Нацрт: $text';
  }

  @override
  String get chatListPinned => 'Закачено';

  @override
  String get chatInsertEmoji => 'Уметни емоџи';

  @override
  String get chatQuickReact => 'Брза реакција';

  @override
  String get chatMoreActions => 'Још радњи';

  @override
  String get chatSearchThisChat => 'Овај разговор';

  @override
  String get chatSearchAllChats => 'Сви разговори';

  @override
  String get quickSwitcherTitle => 'Пређи на…';

  @override
  String get quickSwitcherHint => 'Пређи на разговор или канал…';

  @override
  String get quickSwitcherEmpty => 'Нема одговарајућих разговора или канала.';

  @override
  String get settingsLinkedDevices => 'Повезани уређаји';

  @override
  String settingsLinkedDevicesCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count активних уређаја',
      few: '$count активна уређаја',
      one: '$count активан уређај',
      zero: 'Нема активних уређаја',
    );
    return '$_temp0';
  }

  @override
  String get communitySelectPromptTitle => 'Изаберите канал';

  @override
  String get communitySelectPromptMessage =>
      'Изаберите заједницу и канал са леве стране за читање и објављивање.';

  @override
  String get communityToggleDetails => 'Детаљи заједнице';

  @override
  String get communityToggleCategory => 'Прикажи или сакриј категорију';
}

/// The translations for Serbian, using the Latin script (`sr_Latn`).
class AppLocalizationsSrLatn extends AppLocalizationsSr {
  AppLocalizationsSrLatn() : super('sr_Latn');

  @override
  String get commonCancel => 'Otkaži';

  @override
  String get commonContinue => 'Nastavi';

  @override
  String get commonCreate => 'Napravi';

  @override
  String get commonRefresh => 'Osveži';

  @override
  String get commonRevoke => 'Opozovi';

  @override
  String get commonUndo => 'Poništi';

  @override
  String get listTimeYesterday => 'Juče';

  @override
  String get validationNameRequired => 'Unesite naziv.';

  @override
  String get validationNameTooLong => 'Taj naziv je predugačak.';

  @override
  String get validationNameInvalid =>
      'Taj naziv sadrži znakove koji nisu dozvoljeni.';

  @override
  String get validationTopicInvalid =>
      'Ta tema je predugačka ili sadrži znakove koji nisu dozvoljeni.';

  @override
  String get validationGroupNameRequired => 'Unesite naziv grupe.';

  @override
  String get validationGroupNameTooLong => 'Taj naziv grupe je predugačak.';

  @override
  String get validationMessageTooLong =>
      'Predugačko za slanje. Skratite poruku ili je podelite na više poruka.';

  @override
  String get gatedAttachmentsUnavailable =>
      'Prilozi zahtevaju mehanizam za šifrovanje koji je prošao reviziju';

  @override
  String get confirmCancel => 'Otkaži';

  @override
  String get appearanceSystem => 'Sistemski';

  @override
  String get appearanceLight => 'Svetli';

  @override
  String get appearanceDark => 'Tamni';

  @override
  String aboutLegalese(String license, String url) {
    return 'Slobodan softver pod licencom GNU Affero General Public License, verzija 3 ili novija ($license). Izvorni kod: $url';
  }

  @override
  String aboutTitle(String productName) {
    return 'O aplikaciji $productName';
  }

  @override
  String aboutVersion(String version, String license) {
    return 'Verzija $version · $license';
  }

  @override
  String get aboutLicenses => 'Licence otvorenog koda';

  @override
  String get aboutLicensesDetail =>
      'Napomene o licencama za Veritra i njene komponente';

  @override
  String get settingsTitle => 'Podešavanja';

  @override
  String get settingsSectionAccount => 'Nalog';

  @override
  String get settingsSectionDevices => 'Uređaji';

  @override
  String get settingsSectionSafety => 'Bezbednost';

  @override
  String get settingsSectionYourData => 'Vaši podaci';

  @override
  String get settingsSectionNotifications => 'Obaveštenja';

  @override
  String get settingsSectionSession => 'Sesija';

  @override
  String get settingsSectionRecovery => 'Oporavak';

  @override
  String get settingsSectionComingSoon => 'Uskoro';

  @override
  String get settingsSectionAppearance => 'Izgled';

  @override
  String get settingsHideNotificationPreview => 'Sakrij pregled poruke';

  @override
  String get settingsHideNotificationPreviewDetail =>
      'Obaveštenja prikazuju „Nova poruka“ bez pošiljaoca i teksta.';

  @override
  String get notificationNewMessage => 'Nova poruka';

  @override
  String get trayOpen => 'Otvori';

  @override
  String get trayQuit => 'Zatvori aplikaciju';

  @override
  String get settingsSectionPrivacy => 'Privatnost';

  @override
  String get settingsSectionPrivacySafety => 'Privatnost i bezbednost';

  @override
  String get settingsReadReceiptsTitle => 'Potvrde o čitanju';

  @override
  String get settingsReadReceiptsDetail =>
      'Važi za sve vaše uređaje. Kada je isključeno, ne šaljete potvrde o čitanju i ne vidite kada su drugi pročitali vaše poruke. Oznake poslato i dostavljeno ostaju.';

  @override
  String get settingsReadReceiptsFailed =>
      'Podešavanje nije moglo da se promeni. Proverite vezu i pokušajte ponovo.';

  @override
  String get settingsReadReceiptsNotSaved =>
      'Ovaj uređaj nije mogao da sačuva podešavanje. Važi za sada, ali može da se vrati kada se aplikacija ponovo pokrene.';

  @override
  String get settingsSectionAbout => 'O aplikaciji';

  @override
  String get settingsSectionDangerZone => 'Opasna zona';

  @override
  String get settingsAccountId => 'ID naloga';

  @override
  String get settingsAccountIdUnknown => 'Nepoznato';

  @override
  String get settingsCopyAccountId => 'Kopiraj ID naloga';

  @override
  String settingsCopied(String label) {
    return 'Kopirano: $label.';
  }

  @override
  String get settingsChangePassword => 'Promeni lozinku';

  @override
  String get settingsChangePasswordDetail =>
      'Završava sesije na vašim drugim uređajima';

  @override
  String get settingsInvites => 'Pozivnice';

  @override
  String get settingsInvitesDetail =>
      'Napravite kodove da bi se drugi pridružili';

  @override
  String get settingsLinkDevice => 'Poveži novi uređaj';

  @override
  String get settingsLinkDeviceDetail =>
      'Generišite kod za uparivanje za drugi uređaj';

  @override
  String get settingsDeviceListSetup => 'Odobrite svoje uređaje';

  @override
  String get settingsDeviceListSetupDetail =>
      'Vaši kontakti ne mogu da dodaju vaše uređaje u ćaskanja dok ne potvrdite koji su vaši.';

  @override
  String get settingsRecoveryRetype =>
      'Ponovo unesite ključ za oporavak da biste dovršili oporavak';

  @override
  String get settingsRecoveryRetypeDetail =>
      'Vaši kontakti ne mogu da dodaju ovaj uređaj u ćaskanja dok to ne uradite.';

  @override
  String get settingsRecoveryConfirm =>
      'Potvrdite ključ za oporavak da bi oporavak i dalje radio';

  @override
  String get settingsRecoveryConfirmDetail =>
      'Vaš ključ za oporavak je postavljen pre lista odobrenih uređaja. Unesite ga jednom, inače će oporavak naloga njime biti odbijen.';

  @override
  String get deviceListReviewTitle => 'Koji uređaji su vaši?';

  @override
  String get deviceListReviewBody =>
      'Uklonite oznaku sa svakog uređaja koji ne prepoznajete. Označeni postaju vaši odobreni uređaji, a ostali se odjavljuju.';

  @override
  String get deviceListReviewConfirm => 'Odobri';

  @override
  String get settingsLoadingDevices => 'Učitavanje uređaja…';

  @override
  String get settingsBlockedAccounts => 'Blokirani nalozi';

  @override
  String get settingsBlockedNone => 'Niko nije blokiran';

  @override
  String settingsBlockedCount(int count) {
    return 'Blokirano: $count';
  }

  @override
  String get settingsBlockedReview => 'Pregledajte i poništite blokiranja';

  @override
  String get settingsExport => 'Izvezi podatke naloga';

  @override
  String get settingsExportDetail =>
      'Sačuvajte šifrovane poruke i metapodatke naloga lokalno';

  @override
  String get settingsExportFailed => 'Izvoz naloga nije uspeo.';

  @override
  String get settingsExportSaved => 'Izvoz naloga je sačuvan lokalno.';

  @override
  String get settingsAllowNotifications => 'Dozvoli obaveštenja';

  @override
  String get settingsAllowNotificationsDetail =>
      'Obaveštenja kažu samo da je stigla poruka.';

  @override
  String get settingsTurnOn => 'Uključi';

  @override
  String get settingsPushProvider => 'Usluga dostave';

  @override
  String get settingsPushProviderDetail =>
      'Izaberite UnifiedPush uslugu dostave za Android';

  @override
  String get settingsTestPush => 'Pošalji probno obaveštenje';

  @override
  String get settingsTestPushUnavailable =>
      'Dostupno kada se ovaj uređaj registruje';

  @override
  String settingsTestPushRegistered(String provider) {
    return 'Registrovano: $provider';
  }

  @override
  String get settingsSignOut => 'Odjavi se';

  @override
  String get settingsSignOutThisDevice =>
      'Samo ovaj uređaj. Ostali uređaji ostaju prijavljeni.';

  @override
  String get settingsSignOutOthers => 'Odjavi druge uređaje';

  @override
  String get settingsSignOutOthersDetail => 'Završava sve sesije osim ove';

  @override
  String get settingsBackup => 'Šifrovana rezervna kopija';

  @override
  String get settingsBackupDetail => 'Rezervna kopija i kod za oporavak';

  @override
  String get settingsRecoveryComingSoon => 'Oporavak';

  @override
  String get settingsRecoveryComingSoonDetail =>
      'Šifrovana rezervna kopija i ključ za oporavak';

  @override
  String get settingsCallsComingSoon => 'Pozivi';

  @override
  String get settingsCallsComingSoonDetail => 'Audio i video pozivi 1:1';

  @override
  String get settingsDirectCallsTitle => 'Direktni pozivi';

  @override
  String get settingsDirectCallsNote => 'Brže; sagovornik vidi vašu IP adresu.';

  @override
  String get settingsDeleteAccount => 'Izbriši nalog';

  @override
  String get settingsDeleteAccountDetail =>
      'Trajno briše vaš nalog, njegove uređaje i ključeve na serveru. Poruke koje ste već poslali ostaju u tuđim ćaskanjima, šifrovane.';

  @override
  String get settingsSignedIn => 'Prijavljeni ste';

  @override
  String get settingsRevokeDeviceTitle => 'Odjaviti uređaj?';

  @override
  String settingsRevokeDeviceMessage(String deviceName) {
    return '„$deviceName“ će odmah izgubiti pristup.';
  }

  @override
  String settingsSignOutDeviceTitle(String deviceName) {
    return 'Odjaviti „$deviceName“?';
  }

  @override
  String get settingsSignOutDeviceButton => 'Odjavi';

  @override
  String get settingsSignOutTitle => 'Odjaviti se?';

  @override
  String get settingsSignOutMessage =>
      'Ovaj uređaj prestaje da prima poruke dok se ponovo ne prijavite lozinkom.';

  @override
  String get settingsSignOutOthersTitle => 'Odjaviti druge uređaje?';

  @override
  String get settingsSignOutOthersMessage =>
      'Sve sesije osim ove biće završene.';

  @override
  String get settingsSignOutOthersConfirm => 'Odjavi ostale';

  @override
  String get settingsDeleteAccountTitle => 'Izbrisati nalog?';

  @override
  String get settingsDeleteAccountMessage =>
      'Ovo trajno briše vaš nalog. Gubite:\n• prijavu, pristupne ključeve, korisničko ime i profil\n• svaki uređaj prijavljen na njega\n• članstva, otpremljene datoteke, rezervne kopije i ključ za oporavak na serveru\n\nPoruke koje ste već poslali ostaju u tuđim ćaskanjima, šifrovane, a neki šifrovani zapisi mogu ostati u skladu sa pravilima servera o čuvanju podataka. Ovo se ne može poništiti.';

  @override
  String get settingsDeleteAccountConfirm => 'Izbriši nalog';

  @override
  String get settingsReauthTitle => 'Potvrdite lozinku';

  @override
  String get settingsReauthField => 'Trenutna lozinka';

  @override
  String get settingsNewPassword => 'Nova lozinka';

  @override
  String get settingsNewPasswordHelper => 'Najmanje 12 znakova.';

  @override
  String get settingsConfirmNewPassword => 'Potvrdite novu lozinku';

  @override
  String get settingsPasswordsMismatch => 'Lozinke se ne podudaraju.';

  @override
  String get settingsChangePasswordConfirm => 'Promeni';

  @override
  String get settingsPasswordChanged =>
      'Lozinka je promenjena. Vaši drugi uređaji su odjavljeni.';

  @override
  String get settingsPasswordRequired => 'Unesite novu lozinku.';

  @override
  String get settingsPasswordTooShort => 'Koristite najmanje 12 znakova.';

  @override
  String get settingsPasswordTooLong =>
      'Ta lozinka je predugačka. Koristite kraću.';

  @override
  String get settingsPushDesktopTitle =>
      'Obaveštenja na računaru još nisu dostupna';

  @override
  String get settingsPushDesktopDetail =>
      'Poruke stižu dok aplikacija radi, čak i u pozadini.';

  @override
  String get settingsPushServerDisabledTitle =>
      'Ovaj server nema uslugu dostave obaveštenja';

  @override
  String get settingsPushServerDisabledDetail =>
      'Operater servera nije podesio push obaveštenja. Poruke stižu dok je aplikacija otvorena.';

  @override
  String get settingsPushRegisteringTitle => 'Podešavanje push obaveštenja';

  @override
  String get settingsPushRegisteringDetail =>
      'Čeka se da se ovaj uređaj registruje.';

  @override
  String get settingsPushNoDistributorTitle =>
      'Nije registrovan nijedan push distributer';

  @override
  String get settingsPushNoDistributorDetail =>
      'Instalirajte UnifiedPush distributer i izaberite ga ispod, inače će poruke stizati samo dok je aplikacija otvorena.';

  @override
  String get settingsPushFailedTitle => 'Registracija za push nije uspela';

  @override
  String get settingsPushFailedDetail =>
      'Ovaj uređaj nije uspeo da se registruje za push obaveštenja. Pokušaće ponovo pri sledećem pokretanju aplikacije.';

  @override
  String get settingsPushDeniedTitle => 'Obaveštenja su isključena';

  @override
  String get settingsPushDeniedDetail =>
      'Aplikacija se i dalje sinhronizuje kada se probudi, ali ništa ne prikazuje. Dozvolite obaveštenja za Veritra u sistemskim podešavanjima.';

  @override
  String get settingsPushNotAllowedTitle => 'Obaveštenja još nisu dozvoljena';

  @override
  String get settingsPushNotAllowedDetail =>
      'Dozvolite obaveštenja ispod da biste bili obaveštavani. Do tada se aplikacija sinhronizuje kada se probudi, ali ništa ne prikazuje.';

  @override
  String get settingsPushUnconfirmedTitle => 'Obaveštenja se ne mogu potvrditi';

  @override
  String get settingsPushUnconfirmedDetail =>
      'Ovaj uređaj nije potvrdio da su obaveštenja dozvoljena, pa možda ništa neće biti prikazano. Proverite sistemska podešavanja za Veritra.';

  @override
  String get settingsPushActiveTitle => 'Push obaveštenja su aktivna';

  @override
  String get settingsPushActiveDetail =>
      'Obaveštenja nikada ne sadrže tekst poruke niti imena pošiljalaca.';

  @override
  String settingsDeviceLastSeen(String time) {
    return 'Poslednja aktivnost: $time';
  }

  @override
  String settingsDeviceAdded(String date) {
    return 'Dodat $date';
  }

  @override
  String get settingsDeviceRevoked => 'Odjavljen';

  @override
  String get settingsDeviceCurrent => 'Ovaj uređaj';

  @override
  String get backupReplaceTitle => 'Zameniti rezervnu kopiju?';

  @override
  String get backupReplaceMessage =>
      'Prethodna rezervna kopija i njen kod za oporavak prestaće da rade. Novi kod čuvajte na bezbednom mestu.';

  @override
  String get backupReplaceConfirm => 'Zameni rezervnu kopiju';

  @override
  String get inviteRevokeTitle => 'Isključiti ovu pozivnicu?';

  @override
  String get inviteRevokeMessage =>
      'Odmah prestaje da radi. Osobe koje su se već pridružile pomoću nje zadržavaju svoje naloge.';

  @override
  String get inviteTurnOff => 'Isključi';

  @override
  String get inviteCannotReshare => 'Ne može ponovo da se deli';

  @override
  String get connectFreshInstanceTitle => 'Ovaj server je nov';

  @override
  String get connectFreshInstanceMessage =>
      'Nalog vlasnika još ne postoji — napravite ga ispod.';

  @override
  String get connectFreshInstanceAction => 'Podesi ovaj server';

  @override
  String get connectRecoveryOffMessage =>
      'Oporavak naloga je isključen na ovom serveru, pa se nalog ne može vratiti nakon gubitka svih uređaja, a rezervne kopije istorije su isključene. Da biste ih uključili, podesite PRIVATE_MESSENGER_PUBLIC_ORIGIN na serveru.';

  @override
  String get connectInstanceUrl => 'Adresa servera';

  @override
  String get connectCheckApproval => 'Proveri sada';

  @override
  String get connectLinkInstead => 'Umesto toga poveži ovaj uređaj';

  @override
  String get connectOtherWays => 'Drugi načini povezivanja';

  @override
  String get connectRestoreBackup => 'Vrati iz rezervne kopije';

  @override
  String get connectLinkCode => 'Kod za povezivanje';

  @override
  String get connectLinkCodeRequired =>
      'Unesite kod za povezivanje sa postojećeg uređaja.';

  @override
  String get connectLinkCodeHint => 'Iz Podešavanja → Poveži novi uređaj';

  @override
  String get connectScanQr => 'Skeniraj QR kod';

  @override
  String get connectVerificationTitle => 'Unesite ovaj kod na drugom uređaju';

  @override
  String get connectVerificationMessage =>
      'Unesite ovaj kod na uređaju koji već koristite. Nikome ga ne šaljite niti čitajte naglas.';

  @override
  String get connectInviteCode => 'Kod pozivnice';

  @override
  String get connectInviteCodeRequired =>
      'Unesite kod pozivnice koji ste dobili.';

  @override
  String get connectInviteCodeHint => 'Od administratora ovog servera';

  @override
  String get connectInviteLink => 'Link pozivnice';

  @override
  String get connectInviteLinkHint => 'Nalepite link koji ste dobili';

  @override
  String get connectInviteLinkRequired =>
      'Nalepite link pozivnice koji ste dobili.';

  @override
  String get connectInviteLinkInvalid =>
      'Ovo nije Veritra link pozivnice. Proverite da ste ga kopirali ceo.';

  @override
  String get connectInviteLinkForGroup =>
      'Ovaj link je za grupu ili zajednicu. Prvo se prijavite na svoj nalog, pa izaberite „Pridruži se linkom“.';

  @override
  String get connectInviteTypeInstead =>
      'Umesto toga unesite adresu servera i kod';

  @override
  String get connectInviteLinkInstead => 'Umesto toga nalepite link pozivnice';

  @override
  String get connectJoinLinkDetail =>
      'Nalepite link pozivnice koji ste dobili ili skenirajte njegov QR kod.';

  @override
  String get connectJoinAccountTitle => 'Izaberite korisničko ime i lozinku';

  @override
  String connectJoiningServer(String server) {
    return 'Pridružujete se serveru $server';
  }

  @override
  String get connectJoinChangeServer => 'Promeni';

  @override
  String get connectScanInviteTitle => 'Skeniraj QR kod pozivnice';

  @override
  String get connectUsername => 'Korisničko ime';

  @override
  String get connectUsernameRequired => 'Unesite korisničko ime.';

  @override
  String get connectUsernameHint => 'Vaše ime na ovom serveru';

  @override
  String get connectUsernameInvalid =>
      'Koristite od 3 do 32 latinična slova, cifre, _ ili -.';

  @override
  String get connectPassword => 'Lozinka';

  @override
  String get connectPasswordHint => 'Najmanje 12 znakova';

  @override
  String get connectHidePassword => 'Sakrij lozinku';

  @override
  String get connectShowPassword => 'Prikaži lozinku';

  @override
  String get connectConfirmPassword => 'Potvrdite lozinku';

  @override
  String get connectConfirmPasswordHint => 'Ponovite lozinku';

  @override
  String get connectSetupToken => 'Kod za podešavanje';

  @override
  String get connectSetupTokenHint =>
      'Obavezan, osim pri povezivanju preko loopback adrese';

  @override
  String get connectUrlRequired => 'Unesite adresu servera.';

  @override
  String get connectUrlInvalid =>
      'Unesite pun URL, npr. https://chat.example.org';

  @override
  String get connectUrlOriginOnly =>
      'Unesite samo adresu servera, bez putanje, npr. https://chat.example.org';

  @override
  String get connectUrlHttpsRequired =>
      'Veritra zahteva HTTPS. Koristite https:// adresu servera.';

  @override
  String get connectUrlLoopbackOnly =>
      'Koristite https://, ili http:// samo za ovaj računar (localhost ili 127.0.0.1).';

  @override
  String get connectPasswordRequired => 'Unesite lozinku.';

  @override
  String get connectModeOwnerTitle => 'Napravite nalog vlasnika';

  @override
  String get connectModeSignInTitle => 'Prijavite se';

  @override
  String get connectModeJoinTitle => 'Pridružite se uz pozivnicu';

  @override
  String get connectModeLinkTitle => 'Povežite ovaj uređaj';

  @override
  String get connectModeOwnerDetail =>
      'Samo pri prvom pokretanju: napravite nalog vlasnika na novom serveru koji sami hostujete.';

  @override
  String get connectModeSignInDetail =>
      'Prijavite se lozinkom na uređaju koji je već povezan sa vašim nalogom.';

  @override
  String get connectModeJoinDetail =>
      'Registracija je moguća samo uz pozivnicu. Unesite kod pozivnice koji ste dobili od administratora.';

  @override
  String get connectModeLinkDetail =>
      'Unesite kod za povezivanje generisan na postojećem uređaju (Podešavanja → Poveži novi uređaj).';

  @override
  String get connectNotDeviceLinkQr =>
      'To nije Veritra QR kod za povezivanje uređaja.';

  @override
  String get connectOriginFilled =>
      'Adresa servera je popunjena. Proverite je pre nego što nastavite.';

  @override
  String get connectConfirmServerTitle => 'Potvrdite server';

  @override
  String connectConfirmServerMessage(String origin) {
    return 'Ovaj QR kod predlaže $origin. Aplikacija će ipak proveriti server pre nego što ga upotrebi. Nastaviti sa ovom HTTPS adresom?';
  }

  @override
  String get connectUseOrigin => 'Poveži';

  @override
  String get connectSubmitOwner => 'Napravi vlasnika';

  @override
  String get connectSubmitSignIn => 'Prijavi se';

  @override
  String get connectSubmitJoin => 'Pridruži se uz pozivnicu';

  @override
  String get connectSubmitLink => 'Dodaj ovaj telefon';

  @override
  String get connectTagline =>
      'Samostalno hostovana razmena poruka, šifrovana s kraja na kraj';

  @override
  String get connectStepBack => 'Nazad';

  @override
  String get welcomeHaveInvite => 'Imam pozivnicu';

  @override
  String get welcomeHaveAccount => 'Već imam nalog';

  @override
  String get welcomeSetUpServer => 'Napravi prvi nalog vlasnika';

  @override
  String get welcomeSetUpServerDetail => 'Vaš Veritra server mora već da radi.';

  @override
  String get welcomeAccountTitle => 'Kako želite da se prijavite?';

  @override
  String get welcomeNewDeviceTitle => 'Ovo je nov uređaj';

  @override
  String get welcomeNewDeviceDetail =>
      'Dodajte ga pomoću uređaja koji već koristite.';

  @override
  String get welcomeSignedInBeforeTitle => 'Već koristim ovaj uređaj';

  @override
  String get welcomeSignedInBeforeDetail =>
      'Prijavite se korisničkim imenom i lozinkom.';

  @override
  String get welcomeLostDevicesTitle => 'Nemam više nijedan uređaj';

  @override
  String get welcomeLostDevicesDetail =>
      'Vratite se pomoću lozinke i ključa za oporavak.';

  @override
  String get qrScanLinkTitle => 'Skeniraj QR kod za povezivanje';

  @override
  String get qrToggleTorch => 'Uključi ili isključi lampu';

  @override
  String get qrSwitchCamera => 'Promeni kameru';

  @override
  String get qrPointCamera =>
      'Usmerite kameru ka QR kodu na postojećem uređaju (Podešavanja → Poveži novi uređaj).';

  @override
  String get qrPointCameraInvite => 'Usmerite kameru ka QR kodu pozivnice.';

  @override
  String get qrPermissionDenied =>
      'Veritra treba kameru za skeniranje. Dozvolite je u Podešavanjima ili unesite kod ručno.';

  @override
  String get qrUnsupported =>
      'Ovaj uređaj ne može da skenira QR kodove. Ručno unesite kod za povezivanje.';

  @override
  String get qrCameraFailed =>
      'Kamera nije mogla da se pokrene. Ručno unesite kod za povezivanje.';

  @override
  String get qrEnterManually => 'Unesi kod ručno';

  @override
  String get qrOpenSettings => 'Otvori podešavanja';

  @override
  String get qrOpenSettingsFailed =>
      'Podešavanja nisu mogla da se otvore. Dozvolite kameru za Veritra u podešavanjima uređaja.';

  @override
  String get newConversationTitle => 'Novi razgovor';

  @override
  String get newConversationDirect => 'Direktna poruka';

  @override
  String get newConversationGroup => 'Grupa';

  @override
  String get newConversationGroupName => 'Naziv grupe';

  @override
  String get newConversationWho => 'Kome želite da pišete?';

  @override
  String get newConversationAddMembers => 'Dodaj članove';

  @override
  String get newConversationStartDm => 'Poruka';

  @override
  String get newConversationCreateGroup => 'Napravi grupu';

  @override
  String get newConversationPickPerson => 'Prvo izaberite osobu kojoj pišete.';

  @override
  String get newConversationAddOneMember => 'Dodajte bar još jednog člana.';

  @override
  String get blockedEmptyTitle => 'Nema blokiranih naloga';

  @override
  String get blockedEmptyMessage =>
      'Blokirajte nalog iz direktne poruke da bi server prestao da vam dostavlja poruke tog naloga.';

  @override
  String get blockedLabel => 'Blokiran';

  @override
  String blockedOn(String date) {
    return 'Blokiran $date';
  }

  @override
  String get blockedUnblock => 'Deblokiraj';

  @override
  String blockedUnblocked(String label) {
    return 'Nalog $label je deblokiran.';
  }

  @override
  String blockedUnblockFailed(String label) {
    return 'Deblokiranje naloga $label nije uspelo.';
  }

  @override
  String get blockedLoadFailed => 'Učitavanje blokiranih naloga nije uspelo';

  @override
  String get commonRetry => 'Pokušaj ponovo';

  @override
  String get accountPickerHelper =>
      'Unesite tačno korisničko ime ili nalepite ID naloga (acct_…).';

  @override
  String get accountPickerKnown => 'Ljudi koje znate';

  @override
  String get accountPickerNoMatch =>
      'Nije pronađen nalog sa tačno tim korisničkim imenom.';

  @override
  String get searchHint => 'Pretražite zajednice, kanale ili @korisničko ime…';

  @override
  String get searchClear => 'Obriši pretragu';

  @override
  String get searchLookUpAccount => 'Potražite @korisničko ime';

  @override
  String get searchIntroTitle => 'Pretražite ljude i zajednice';

  @override
  String get searchIntroMessage =>
      'Zajednice i kanali se pronalaze na ovom uređaju dok kucate. Da biste pronašli osobu, unesite @ i njeno tačno korisničko ime, pa pritisnite Enter: na server se šalje samo to. Sadržaj poruka je šifrovan s kraja na kraj i na serveru se nikada ne može pretraživati.';

  @override
  String get searchNoResultsTitle => 'Nema rezultata';

  @override
  String get searchNoResultsMessage =>
      'Ništa se ne podudara. Da biste pronašli osobu, unesite @ i njeno tačno korisničko ime. Mogu se pronaći samo zajednice i kanali čije nazive ovaj uređaj ima.';

  @override
  String get searchNoOpenChannel => 'Još nema kanala koji možete da otvorite';

  @override
  String get searchTypeConversation => 'Razgovor';

  @override
  String get searchTypeCommunity => 'Zajednica';

  @override
  String get searchTypeChannel => 'Kanal';

  @override
  String get searchTypeAccount => 'Nalog';

  @override
  String get searchHeadingCommunities => 'Zajednice';

  @override
  String get searchHeadingChannels => 'Kanali';

  @override
  String get searchHeadingConversations => 'Razgovori';

  @override
  String searchUnblockAccount(String label) {
    return 'Deblokiraj $label';
  }

  @override
  String searchBlockAccount(String label) {
    return 'Blokiraj $label';
  }

  @override
  String searchBlocked(String label) {
    return 'Nalog $label je blokiran.';
  }

  @override
  String get searchBlockConfirm => 'Blokiraj';

  @override
  String get searchBlockFailed => 'Blokiranje nije moglo da se ažurira.';

  @override
  String get inviteCreateSection => 'Napravite pozivnicu';

  @override
  String get inviteMaxUses => 'Najviše korišćenja';

  @override
  String inviteMaxUsesOption(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '$countString';
  }

  @override
  String get inviteExpires => 'Ističe';

  @override
  String durationDays(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString dana',
      few: '$countString dana',
      one: '$countString dan',
    );
    return '$_temp0';
  }

  @override
  String get inviteCreate => 'Napravi pozivnicu';

  @override
  String get inviteEmptyTitle => 'Još nema pozivnica';

  @override
  String get inviteEmptyMessage =>
      'Kodovi pozivnica koje napravite pojavljuju se ovde. Delite ih preko bezbednog kanala.';

  @override
  String get inviteLoadFailed =>
      'Vaše pozivnice nisu mogle da se učitaju. Proverite vezu i pokušajte ponovo.';

  @override
  String get inviteYourInvites => 'Vaše pozivnice';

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

    return 'Iskorišćeno $usesString od $maxUsesString';
  }

  @override
  String inviteUsedOf(int uses, int maxUses) {
    final intl.NumberFormat usesNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String usesString = usesNumberFormat.format(uses);
    final intl.NumberFormat maxUsesNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String maxUsesString = maxUsesNumberFormat.format(maxUses);

    return '$usesString od $maxUsesString iskorišćeno';
  }

  @override
  String inviteUsedUnlimited(int uses) {
    final intl.NumberFormat usesNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String usesString = usesNumberFormat.format(uses);

    return '$usesString iskorišćeno';
  }

  @override
  String get inviteNeverExpires => 'Nikada ne ističe';

  @override
  String inviteExpiresAt(String time) {
    return 'Ističe $time';
  }

  @override
  String inviteExpiresIn(String time) {
    return 'Ističe za $time';
  }

  @override
  String get inviteExpired => 'Istekla';

  @override
  String get inviteActions => 'Radnje za pozivnicu';

  @override
  String get inviteCodeCopied => 'Kod pozivnice je kopiran.';

  @override
  String get inviteCopyCode => 'Kopiraj kod';

  @override
  String get inviteCopyLink => 'Kopiraj link';

  @override
  String get inviteLinkCopied => 'Link pozivnice je kopiran.';

  @override
  String get inviteShowQr => 'Prikaži QR kod';

  @override
  String get inviteQrTitle => 'QR kod pozivnice';

  @override
  String get inviteQrHint =>
      'Na novom telefonu otvorite Veritra, dodirnite „Imam pozivnicu“ i skenirajte ovaj kod.';

  @override
  String get profileThisInstance => 'ovaj server';

  @override
  String get profileTitle => 'Profil';

  @override
  String get profileYourAccount => 'Vaš nalog';

  @override
  String get profileDisplaySection => 'Prikazno ime i slika';

  @override
  String get profileDisplayNameLabel => 'Prikazno ime';

  @override
  String get profileDisplayNameHint =>
      'Kako vas vide ljudi sa kojima razgovarate';

  @override
  String get profileDisplayHelp =>
      'Ime i sliku vide samo ljudi sa kojima delite razgovor. Server ih ne može pročitati.';

  @override
  String get profileEditTile => 'Ime i slika';

  @override
  String get profileEditTitle => 'Ime i slika';

  @override
  String get profilePhotoChoose => 'Izaberi sliku';

  @override
  String get profilePhotoRemove => 'Ukloni sliku';

  @override
  String get profilePhotoUnusable =>
      'Ova slika se ne može koristiti. Probajte drugu.';

  @override
  String get profileSave => 'Sačuvaj';

  @override
  String get profileSaved => 'Sačuvano';

  @override
  String get profileSaveConflict =>
      'Ovaj profil je promenjen na drugom uređaju. Pokušajte ponovo za trenutak.';

  @override
  String get profileSaveInvalid => 'To ime ili slika se ne mogu koristiti.';

  @override
  String profileNameTooLong(int max) {
    return 'Najviše $max znakova.';
  }

  @override
  String get profileNameInvalid =>
      'Koristite slova i brojeve; bez kontrolnih znakova i znakova smera.';

  @override
  String get groupProfileTitle => 'Naziv i slika grupe';

  @override
  String get groupProfileNameLabel => 'Naziv grupe';

  @override
  String get groupProfileHelp =>
      'Članovi ove grupe vide njeno ime i sliku. Server ih ne može pročitati.';

  @override
  String get profileBlockNote =>
      'U grupama koje delite možda i dalje vide vaš profil.';

  @override
  String get profileSectionIdentity => 'Identitet';

  @override
  String get profileSectionAdvanced => 'Napredno';

  @override
  String get profileNotAvailable => 'Nije dostupno';

  @override
  String get profileCurrentDevice => 'Trenutni uređaj';

  @override
  String get profileInstanceRole => 'Uloga na serveru';

  @override
  String get profileSectionEncryption => 'Šifrovanje';

  @override
  String get profileEncryptionPending =>
      'Identitet za šifrovanje još nije spreman';

  @override
  String get profileEncryptionPendingDetail =>
      'Provera bezbednosnog broja i izmena profila ostaju nedostupne dok ne bude objavljen mehanizam za šifrovanje koji je prošao reviziju.';

  @override
  String profileCopyLabel(String label) {
    return 'Kopiraj: $label';
  }

  @override
  String get navChats => 'Ćaskanja';

  @override
  String get navCommunities => 'Zajednice';

  @override
  String get shellNoConversationTitle => 'Nije izabran nijedan razgovor';

  @override
  String get shellNoConversationMessage =>
      'Izaberite razgovor sa liste da biste ga čitali ovde.';

  @override
  String get shellRestoring => 'Vraćanje ovog uređaja…';

  @override
  String get shellResetTitle => 'Resetovati ovaj uređaj?';

  @override
  String get shellResetMessage =>
      'Ovaj uređaj će biti prazan i mora ponovo da se poveže. Njegove trenutne poruke ovde ostaju nečitljive; sklanjaju se u stranu, a ne brišu, za slučaj da se ključ vrati.';

  @override
  String get shellResetConfirm => 'Resetuj';

  @override
  String get shellRecoveryTitle => 'Potreban je oporavak uređaja';

  @override
  String get shellRecoveryFallback =>
      'Ovom uređaju je potrebna pažnja pre nego što može da se koristi.';

  @override
  String get shellRetryRestore => 'Ponovo pokušaj vraćanje';

  @override
  String get shellContinueToSignIn => 'Nastavi na prijavu';

  @override
  String get shellResetDevice => 'Resetuj ovaj uređaj';

  @override
  String get communityNew => 'Nova zajednica';

  @override
  String get communityJoinAction => 'Pridruži se';

  @override
  String get communityNewAction => 'Nova';

  @override
  String get communityEmptyTitle => 'Još nema zajednica';

  @override
  String get communityEmptyMessage =>
      'Napravite zajednicu da okupite ljude oko zajedničkih kanala — podrazumevano privatno, svuda šifrovano.';

  @override
  String get communityOtherChannels => 'Drugi kanali u kojima ste';

  @override
  String get communityChannelSubtitle => 'Kanal zajednice';

  @override
  String get communityName => 'Naziv zajednice';

  @override
  String communityNewChannelIn(String community) {
    return 'Novi kanal u zajednici $community';
  }

  @override
  String get communityChannelName => 'Naziv kanala';

  @override
  String get communityNoChannels => 'Još nema kanala';

  @override
  String communityChannelCount(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString kanala',
      few: '$countString kanala',
      one: '$countString kanal',
    );
    return '$_temp0';
  }

  @override
  String get communityNewChannel => 'Novi kanal';

  @override
  String communityActionsTooltip(String community) {
    return 'Radnje za $community';
  }

  @override
  String get communityNoChannelsHint => 'Koristite + da napravite prvi.';

  @override
  String get communityPlaceholderName => 'Zajednica';

  @override
  String get channelPlaceholderName => 'Kanal';

  @override
  String get channelPrivatePlaceholderName => 'Privatni kanal';

  @override
  String get communityInfoEditFailed =>
      'Nije moguće sačuvati podatke. Pokušajte ponovo.';

  @override
  String get communityEditInfo => 'Uredi zajednicu';

  @override
  String get channelEditInfo => 'Uredi kanal';

  @override
  String get channelTopic => 'Tema';

  @override
  String get channelEditFailed => 'Kanal nije sačuvan. Pokušajte ponovo.';

  @override
  String get channelSave => 'Sačuvaj';

  @override
  String get channelEditNotAllowed =>
      'Ovde više ne možete da sačuvate izmene, jer se vaša uloga ili nalog promenio.';

  @override
  String get communityNotMember => 'Još niste član';

  @override
  String get backupIntro =>
      'Rezervna kopija sadrži ključeve i istoriju poruka ovog uređaja, šifrovane na ovom uređaju. Server je čuva, ali ne može da je pročita. Za vraćanje na novom uređaju potreban je kod za oporavak koji se prikazuje kada je napravite.';

  @override
  String get backupSectionStatus => 'Status';

  @override
  String get backupNone => 'Još nema rezervne kopije sa ovog uređaja';

  @override
  String backupLast(String time) {
    return 'Poslednja rezervna kopija: $time';
  }

  @override
  String get backupReplacesPrevious =>
      'Nova rezervna kopija zamenjuje prethodnu i njen kod.';

  @override
  String get backupMake => 'Napravi rezervnu kopiju';

  @override
  String get backupMakeNew => 'Napravi novu rezervnu kopiju';

  @override
  String get backupSaveCodeTitle => 'Sačuvajte kod za oporavak';

  @override
  String get backupSaveCodeMessage =>
      'Svako ko ima ovaj kod može da vrati vaše poruke. Čuvajte ga na bezbednom mestu, van mreže. Prikazuje se samo sada i prestaje da radi kada se iskoristi ili kada napravite novu rezervnu kopiju.';

  @override
  String get commonCopy => 'Kopiraj';

  @override
  String get backupSavedIt => 'Kod je na sigurnom';

  @override
  String get backupRestoreMessage =>
      'Vaše poruke i podešavanja vraćaju se na ovaj uređaj. Rezervna kopija ne sadrži prijavu, pa se ovaj uređaj zatim pridružuje vašem nalogu kao novi uređaj.';

  @override
  String get backupRecoveryCode => 'Kod za oporavak';

  @override
  String get backupRestore => 'Vrati';

  @override
  String get deviceLinkTitle => 'Poveži uređaj';

  @override
  String get deviceLinkIntro =>
      'Dodajte novi telefon ili računar svom nalogu u tri koraka. Na novom uređaju otvorite Veritra i izaberite Povežite ovaj uređaj.';

  @override
  String get deviceLinkCreate => 'Napravi vezu';

  @override
  String get deviceLinkCreateNew => 'Napravi novu vezu';

  @override
  String get deviceLinkQrSemantics =>
      'QR kod sa vezom za povezivanje uređaja. Skenirajte ga novim uređajem.';

  @override
  String get deviceLinkQrHint =>
      'Skenirajte ga aplikacijom Veritra na novom uređaju ili unesite kod za povezivanje ispod.';

  @override
  String get deviceLinkStatusLabel => 'STATUS';

  @override
  String deviceLinkState(String state) {
    String _temp0 = intl.Intl.selectLogic(
      state,
      {
        'pending': 'na čekanju',
        'claimed': 'preuzeto',
        'approved': 'odobreno',
        'expired': 'isteklo',
        'other': '$state',
      },
    );
    return '$_temp0';
  }

  @override
  String get deviceLinkClaimedBy => 'Preuzeo uređaj';

  @override
  String get deviceLinkRefreshStatus => 'Osveži status';

  @override
  String get deviceLinkApproveDevice => 'Odobri uređaj';

  @override
  String get deviceLinkApprove => 'Odobri';

  @override
  String get deviceLinkApproveHint =>
      'Novi uređaj sada prikazuje osmocifreni kod. Unesite ga ovde.';

  @override
  String get deviceLinkApproveWarning =>
      'Nikada ne koristite kod koji vam je neko poslao ili pročitao. Unesite samo kod koji sami vidite na ekranu novog uređaja.';

  @override
  String get deviceLinkCodeField => 'Kod sa novog uređaja';

  @override
  String get deviceLinkCompareTitle => 'Unesite kod sa novog uređaja';

  @override
  String get deviceLinkStepScan => 'Skeniraj';

  @override
  String get deviceLinkStepCompare => 'Uporedi';

  @override
  String get deviceLinkStepDone => 'Gotovo';

  @override
  String deviceLinkStepOf(int step, String name) {
    return 'Korak $step od 3: $name';
  }

  @override
  String get deviceLinkScanTitle => 'Skenirajte ovaj kod novim uređajem';

  @override
  String deviceLinkExpiresAt(String time) {
    return 'Ovaj kod važi do $time.';
  }

  @override
  String get deviceLinkWaitingClaim =>
      'Čeka se novi uređaj. Ovaj ekran se sam osvežava.';

  @override
  String get deviceLinkCannotScan => 'Ne možete da skenirate?';

  @override
  String get deviceLinkTypeCodeHint =>
      'Na novom uređaju izaberite unos koda za povezivanje, pa unesite ovaj:';

  @override
  String deviceLinkNewDevice(String name) {
    return 'Novi uređaj: $name';
  }

  @override
  String get deviceLinkChecking =>
      'Novi uređaj se proverava. Ako se ovo ne promeni, pokušajte ponovo.';

  @override
  String get deviceLinkDoneTitle => 'Novi uređaj je povezan';

  @override
  String get deviceLinkDoneDetail =>
      'Istorija razgovora se šifrovana kopira na njega. Držite oba uređaja na mreži dok se ne završi.';

  @override
  String get deviceLinkEndedHere =>
      'Ova veza je istekla. Napravite novu da biste povezali uređaj.';

  @override
  String get deviceLinkUnavailableHere =>
      'Povezivanje uređaja nije dostupno u ovoj verziji.';

  @override
  String get deviceLinkAlreadyPending =>
      'Na ovom uređaju već čeka veza uređaja. Prvo je proverite ili otkažite.';

  @override
  String get deviceLinkRecoveryInProgress =>
      'Na ovom uređaju čeka oporavak naloga, pa se uređaj ne može povezati ovde dok se ne završi ili otkaže.';

  @override
  String get deviceLinkEnded =>
      'Ova veza je otkazana ili je istekla. Zatražite novu sa svog drugog uređaja.';

  @override
  String get deviceLinkApprovalInvalid =>
      'To odobrenje nije moglo da se proveri, pa uređaj nije povezan. Napravite novu vezu na svom drugom uređaju i pokušajte ponovo.';

  @override
  String get deviceLinkCodeMismatch =>
      'Taj kod se ne poklapa sa onim na novom uređaju. Proverite ga i pokušajte ponovo.';

  @override
  String get deviceLinkRefreshFirst =>
      'Prvo osvežite status, a zatim odobrite uređaj.';

  @override
  String get deviceLinkCancelWaiting => 'Otkaži ovu vezu';

  @override
  String get deviceLinkWaitingApproval =>
      'Čeka se da vaš drugi uređaj odobri. Ovaj ekran se sam osvežava.';

  @override
  String get deviceLinkWaitingCode =>
      'Čeka se vaš drugi uređaj. Kod za potvrdu će se uskoro pojaviti ovde.';

  @override
  String get deviceLinkCommitmentMismatch =>
      'Provera veze sa vašeg drugog uređaja se nije poklopila, pa uređaj nije povezan. Napravite novu vezu na svom drugom uređaju i pokušajte ponovo.';

  @override
  String get historyCopySendWorking => 'Šalje se vaša istorija na novi uređaj…';

  @override
  String get historyCopySendWaiting =>
      'Vaša istorija je spremna. Čeka se da je novi uređaj primi.';

  @override
  String get historyCopyReceiveWorking =>
      'Prima se vaša istorija sa drugog uređaja…';

  @override
  String get historyCopyReceiveWaiting =>
      'Čeka se da vaš drugi uređaj pošalje istoriju. Ostavite ga na mreži.';

  @override
  String get historyCopyFailed =>
      'Kopiranje vaše istorije nije završeno. Pokušaće se ponovo.';

  @override
  String get historyCopyEnded =>
      'Kopiranje vaše istorije je zaustavljeno. Ponovo povežite uređaj da biste je kopirali.';

  @override
  String get bannerQueued =>
      'Poruke koje šaljete ostaju u redu čekanja na ovom uređaju.';

  @override
  String get bannerReconnecting => 'Ponovno povezivanje sa serverom…';

  @override
  String bannerLastSynced(String time) {
    return 'Poslednja sinhronizacija: $time.';
  }

  @override
  String bannerOfflineSemantics(String detail) {
    return 'Van mreže. $detail';
  }

  @override
  String bannerConnectingSemantics(String detail) {
    return 'Povezivanje sa serverom. $detail';
  }

  @override
  String get bannerOffline => 'Van mreže';

  @override
  String get bannerConnecting => 'Povezivanje…';

  @override
  String get bannerPaused => 'Poruke su pauzirane';

  @override
  String noticesMore(int count) {
    return 'još $count';
  }

  @override
  String get noticesShowFewer => 'Prikaži manje';

  @override
  String get bannerTryAgain => 'Pokušaj ponovo';

  @override
  String get bannerRelink => 'Ponovo poveži ovaj uređaj';

  @override
  String get bannerRestoreBackup => 'Vrati iz rezervne kopije';

  @override
  String get bannerRelinkTitle => 'Ponovo povezati ovaj uređaj?';

  @override
  String get bannerRelinkMessage =>
      'Ovo odjavljuje ovaj uređaj i briše njegove poruke i ključeve za šifrovanje. Posle toga ga ponovo povežite sa drugog uređaja. Poruke koje postoje samo na ovom uređaju ne mogu se povratiti.';

  @override
  String get bannerRelinkConfirm => 'Izbriši i odjavi';

  @override
  String get attachmentPickUnavailable =>
      'Na ovom uređaju nije moguće birati datoteke.';

  @override
  String get attachmentSendTitle => 'Poslati ovu datoteku?';

  @override
  String attachmentSendMessage(String name, String size) {
    return 'Datoteka $name ($size) se šifruje na ovom uređaju pre otpremanja. Svi u ovom razgovoru mogu da je otvore.';
  }

  @override
  String get attachmentSend => 'Pošalji';

  @override
  String get attachmentSendFailed => 'Datoteka nije mogla da se pošalje.';

  @override
  String get attachmentDemoImagesOnly =>
      'U demo verziji na ovom uređaju mogu da se otvaraju samo slike.';

  @override
  String attachmentSaved(String fileName) {
    return 'Sačuvano: $fileName.';
  }

  @override
  String get attachmentDownloadFailed =>
      'Datoteka nije mogla da se preuzme ili dešifruje.';

  @override
  String attachmentImageSemantics(String fileName, String size) {
    return 'Slika $fileName, $size';
  }

  @override
  String attachmentFileSemantics(String fileName, String size) {
    return 'Datoteka $fileName, $size';
  }

  @override
  String get attachmentSave => 'Sačuvaj';

  @override
  String get attachmentImageFailed =>
      'Slika nije mogla da se preuzme ili dešifruje.';

  @override
  String get attachmentImageUnshowable => 'Ova slika ne može da se prikaže.';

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
  String get chatListSearch => 'Pretraga';

  @override
  String get chatListNewChat => 'Novo ćaskanje';

  @override
  String get chatListEmptyTitle => 'Još nema razgovora';

  @override
  String get chatListEmptyMessage =>
      'Započnite direktnu poruku ili napravite grupu. Sve je šifrovano s kraja na kraj.';

  @override
  String get chatListStartChat => 'Započni ćaskanje';

  @override
  String get chatListInviteSomeone => 'Pozovi nekoga';

  @override
  String get chatListArchivedEmptyTitle => 'Nema arhiviranih ćaskanja';

  @override
  String get chatListArchivedEmptyMessage =>
      'Ćaskanja koja arhivirate čuvaju se ovde, van glavne liste.';

  @override
  String get chatListUnmute => 'Uključi obaveštenja';

  @override
  String get chatListMute => 'Isključi obaveštenja';

  @override
  String get chatListDetails => 'Detalji razgovora';

  @override
  String get chatListMuted => 'Utišano';

  @override
  String chatPreviewYou(String text) {
    return 'Vi: $text';
  }

  @override
  String chatPreviewFrom(String name, String text) {
    return '$name: $text';
  }

  @override
  String get chatPreviewPhoto => 'Fotografija';

  @override
  String get chatPreviewVoiceNote => 'Glasovna poruka';

  @override
  String get chatPreviewPoll => 'Anketa';

  @override
  String chatListDisappearingAfter(String duration) {
    return 'Nestajuće poruke: $duration';
  }

  @override
  String chatListUnreadSpoken(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString nepročitanih poruka',
      few: '$countString nepročitane poruke',
      one: '$countString nepročitana poruka',
    );
    return '$_temp0';
  }

  @override
  String get navUnreadMessages => 'Nepročitane poruke';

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
  String get conversationGroupChat => 'Grupno ćaskanje';

  @override
  String get conversationPrivateGroup => 'Privatna grupa';

  @override
  String get conversationEncrypted => 'Šifrovano';

  @override
  String conversationDisappearing(String duration) {
    return 'Nestajuće ($duration)';
  }

  @override
  String durationHours(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString sati',
      few: '$countString sata',
      one: '$countString sat',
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
      other: '$countString minuta',
      few: '$countString minuta',
      one: '$countString minut',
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
      other: '$countString sekundi',
      few: '$countString sekunde',
      one: '$countString sekunda',
    );
    return '$_temp0';
  }

  @override
  String durationChipDays(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '$countString d';
  }

  @override
  String durationChipHours(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '$countString č';
  }

  @override
  String durationChipMinutes(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '$countString min';
  }

  @override
  String get safetyMarkTitle => 'Označiti kao verifikovano?';

  @override
  String get safetyMarkMessage =>
      'Uradite ovo samo nakon što ste broj uporedili sa drugom osobom uživo ili u pozivu u koji imate poverenja. Oboje morate da vidite potpuno istih šezdeset cifara.';

  @override
  String get safetyTheyMatch => 'Podudaraju se';

  @override
  String get safetySaveFailed =>
      'Verifikacija nije mogla da se sačuva. Pokušajte ponovo.';

  @override
  String get safetyScanTitle => 'Skeniraj bezbednosni kod';

  @override
  String get safetyReadFailed =>
      'Bezbednosni broj nije mogao da se pročita. Pokušajte ponovo.';

  @override
  String get safetyMismatchTitle => 'Kodovi se ne podudaraju';

  @override
  String get safetyMismatchMessage =>
      'Ovo nije isti bezbednosni kod. Proverite da li ste skenirali kod za ovaj razgovor i da li su oba uređaja primila najnovije poruke, pa pokušajte ponovo. Ako se i dalje ne podudara, ne smatrajte ovaj razgovor verifikovanim.';

  @override
  String get commonOk => 'U redu';

  @override
  String get safetyCodesMatch => 'Kodovi se podudaraju.';

  @override
  String get safetyCodesMatchVerified =>
      'Kodovi se podudaraju. Označeno kao verifikovano.';

  @override
  String get safetyTitle => 'Bezbednosni broj';

  @override
  String get safetyGroupIntro =>
      'Uporedite ovaj broj sa ostalim članovima da biste bili sigurni da niko drugi ne može da čita ovaj razgovor.';

  @override
  String safetyPeerIntro(String peer) {
    return 'Uporedite ovaj broj sa korisnikom $peer da biste bili sigurni da niko drugi ne može da čita vaš razgovor.';
  }

  @override
  String get safetyUnavailable => 'Bezbednosni broj nije dostupan';

  @override
  String get safetyUnavailableDetail =>
      'Ovaj uređaj se još nije pridružio šifrovanoj grupi ili stanje njegove grupe nije moglo da se pročita.';

  @override
  String safetyDigitsSemantics(String groups) {
    return 'Bezbednosni broj, dvanaest grupa od po pet cifara: $groups';
  }

  @override
  String get safetyQrSemantics =>
      'QR kod ovog bezbednosnog broja. Druga osoba može da ga skenira radi poređenja.';

  @override
  String get safetyVerifiedDetail => 'Verifikovali ste ovaj broj.';

  @override
  String get safetyChangedDetail =>
      'Otkako ste verifikovali, u ovom razgovoru je neki uređaj dodat, uklonjen ili zamenjen. Ponovo uporedite novi broj.';

  @override
  String get safetyChangedWhileComparing =>
      'Bezbednosni broj se promenio dok ste ga upoređivali, pa ništa nije sačuvano. Ponovo uporedite novi broj.';

  @override
  String get safetyUnverifiedDetail => 'Još nije verifikovano.';

  @override
  String get safetyVerified => 'Verifikovano';

  @override
  String get safetyChanged => 'Promenjeno';

  @override
  String get safetyUnverified => 'Nije verifikovano';

  @override
  String get safetyScanTheirCode => 'Skeniraj kod druge osobe';

  @override
  String get safetyMarkVerified => 'Označi kao verifikovano';

  @override
  String get safetyHowTitle => 'Kako upoređujete?';

  @override
  String get safetyTogether => 'Zajedno smo';

  @override
  String get safetyTogetherDetail => 'Skenirajte kodove jedno drugom.';

  @override
  String get safetyOnCall => 'U pozivu smo';

  @override
  String get safetyOnCallDetail => 'Pročitajte broj naglas jedno drugom.';

  @override
  String get safetyTogetherSteps =>
      'Neka skeniraju ovaj kod svojim telefonom, a zatim vi skenirajte njihov.';

  @override
  String get safetyTogetherNoCamera =>
      'Neka skeniraju ovaj kod svojim telefonom ili uporedite brojeve ispod.';

  @override
  String get safetyCompareByEye =>
      'Ili uporedite brojeve grupa po grupa. Svaka grupa mora biti ista:';

  @override
  String get safetyCallSteps =>
      'Naizmenično čitajte grupe naglas, red po red. Svaka grupa mora biti ista. Tek tada označite broj kao verifikovan.';

  @override
  String get safetyOtherWay => 'Uporedi na drugi način';

  @override
  String get detailsNotFound => 'Razgovor nije pronađen.';

  @override
  String get detailsConversationIdLabel => 'ID RAZGOVORA';

  @override
  String get detailsCopyId => 'Kopiraj ID';

  @override
  String get detailsConversationId => 'ID razgovora';

  @override
  String get detailsCreatedLabel => 'NAPRAVLJEN';

  @override
  String get detailsMuteDetail =>
      'Zaustavlja push obaveštenja za ovaj razgovor. Poruke i dalje stižu i računaju se kao nepročitane.';

  @override
  String get detailsActionMute => 'Utišaj';

  @override
  String get detailsActionUnmute => 'Uključi';

  @override
  String get detailsActionCall => 'Pozovi';

  @override
  String get detailsSectionMembers => 'Članovi';

  @override
  String get communityTabInvites => 'Pozivnice';

  @override
  String get communityTabRequests => 'Zahtevi';

  @override
  String get detailsSectionAdvanced => 'Napredno';

  @override
  String get detailsLoadingMembers => 'Učitavanje članova…';

  @override
  String get detailsMembersUnavailable => 'Spisak članova nije dostupan';

  @override
  String get detailsMembersUnavailableDetail =>
      'Server nije vratio spisak članova za ovaj razgovor.';

  @override
  String get detailsAddMember => 'Dodaj člana';

  @override
  String get detailsAddMemberDetail => 'Pronađite nalog po korisničkom imenu';

  @override
  String get detailsAddMemberNoPermission => 'Potrebna je dozvola moderatora';

  @override
  String get detailsMembershipNote =>
      'Ovo je evidencija članstva na serveru. Šifrovana dostava prati zasebno ažuriranje grupe, pa promena ovde sama po sebi nije dokaz o tome ko može da dešifruje nove poruke.';

  @override
  String get detailsSafetyDetail =>
      'Uporedite ga sa drugim članovima da biste proverili da niko ne presreće ovaj razgovor.';

  @override
  String get detailsLeaveDm => 'Napusti ovaj razgovor';

  @override
  String get detailsLeave => 'Napusti razgovor';

  @override
  String get detailsLeaveDetail =>
      'Prestajete da primate nove poruke. Poruke koje su već na uređajima drugih članova se ne brišu.';

  @override
  String get detailsSectionDisappearing => 'Nestajuće poruke';

  @override
  String get detailsDisappearingNote =>
      'Kada je ovo podešeno, poruke poslate od tada brišu se sa servera nakon ovog vremenskog perioda. Postojeće poruke zadržavaju tajmer sa kojim su poslate.';

  @override
  String get detailsRetentionLocked =>
      'Ovo mogu da menjaju samo vlasnik, administrator ili moderator ovog ćaskanja.';

  @override
  String get detailsRetentionLockedDm =>
      'Ovo može da menja samo osoba koja je započela ovo ćaskanje.';

  @override
  String get detailsRetentionOff => 'Isključeno';

  @override
  String detailsRemoveTitle(String label) {
    return 'Ukloniti $label?';
  }

  @override
  String get detailsRemoveMessage =>
      'Taj nalog prestaje da prima nove poruke u ovom razgovoru. Poruke koje je već primio ostaju na njegovom uređaju, a šifrovana dostava se menja tek kada se ažuriranje grupe potvrdi.';

  @override
  String get detailsRemoveConfirm => 'Ukloni';

  @override
  String detailsRemoved(String label) {
    return 'Nalog $label je uklonjen iz razgovora.';
  }

  @override
  String detailsRemoveFailed(String label) {
    return 'Uklanjanje naloga $label nije uspelo.';
  }

  @override
  String get detailsLeaveTitle => 'Napustiti razgovor?';

  @override
  String get detailsLeaveMessage =>
      'Prestajete da primate nove poruke, a razgovor se uklanja sa ovog uređaja. Poruke koje su drugi članovi već primili se ne brišu.';

  @override
  String get detailsLeaveConfirm => 'Napusti';

  @override
  String get detailsRetentionOffMessage =>
      'Nove poruke više neće nestajati. Poruke koje već imaju tajmer zadržavaju ga.';

  @override
  String detailsRetentionOnMessage(String duration) {
    return 'Poruke poslate od sada biće obrisane sa servera $duration nakon slanja. Postojeće poruke se ne menjaju.';
  }

  @override
  String get detailsRetentionOffTitle => 'Isključiti nestajuće poruke?';

  @override
  String detailsRetentionOnTitle(String duration) {
    return 'Podesiti nestajanje na $duration?';
  }

  @override
  String get detailsApply => 'Primeni';

  @override
  String get detailsAdd => 'Dodaj';

  @override
  String detailsMemberAdded(String label) {
    return 'Nalog $label je dodat u razgovor. Šifrovana dostava počinje kada se ažuriranje grupe potvrdi.';
  }

  @override
  String get roleOwner => 'Vlasnik';

  @override
  String get roleAdmin => 'Administrator';

  @override
  String get roleModerator => 'Moderator';

  @override
  String get roleMember => 'Član';

  @override
  String get memberServiceLabel => 'Servis';

  @override
  String senderServiceLabel(String name) {
    return '$name (servis)';
  }

  @override
  String get detailsYou => 'Vi';

  @override
  String detailsJoined(String date) {
    return 'Član od $date';
  }

  @override
  String detailsRemoveMember(String label) {
    return 'Ukloni $label';
  }

  @override
  String get detailsBlockedDetail =>
      'Poruke tog naloga su skrivene za ovaj nalog dok ga ne deblokirate.';

  @override
  String get detailsBlockDetail =>
      'Server prestaje da dostavlja poruke tog naloga vašem nalogu. Taj nalog o tome neće biti obavešten, a poruke koje su već na vašim uređajima ostaju.';

  @override
  String get chatStatusMuted => 'Utišano';

  @override
  String get chatNoConversationMessage =>
      'Izaberite razgovor sa liste ćaskanja.';

  @override
  String get chatEmptyTitle => 'Još nema poruka';

  @override
  String get chatEmptyMessageDm => 'Samo vi dvoje možete ovo da čitate.';

  @override
  String get chatEmptyMessageGroup => 'Samo članovi mogu ovo da čitaju.';

  @override
  String get chatNoticeEncryptedDm =>
      'Poruke ovde su šifrovane s kraja na kraj. Samo vi dvoje možete da ih čitate.';

  @override
  String get chatNoticeEncryptedGroup =>
      'Poruke ovde su šifrovane s kraja na kraj. Samo članovi mogu da ih čitaju.';

  @override
  String get chatJumpToLatest => 'Idi na najnovije';

  @override
  String chatReact(String reaction) {
    return 'Reaguj: $reaction';
  }

  @override
  String get chatReply => 'Odgovori';

  @override
  String get chatCopyText => 'Kopiraj tekst';

  @override
  String get chatSelectText => 'Izaberi tekst';

  @override
  String get chatEdit => 'Izmeni';

  @override
  String get chatDeleteForEveryone => 'Izbriši za sve';

  @override
  String get chatDeleteTitle => 'Izbrisati za sve?';

  @override
  String get chatDeleteMessage =>
      'Uređaji članova uklanjaju tekst. Server ga nikada nije imao.';

  @override
  String get chatDelete => 'Izbriši';

  @override
  String get chatEditEmpty =>
      'Unesite novi tekst ili umesto toga izbrišite poruku.';

  @override
  String get chatEditTitle => 'Izmeni poruku';

  @override
  String get chatLoadFailed => 'Učitavanje poruka nije uspelo';

  @override
  String get chatReplyEarlier => 'Odgovor na raniju poruku';

  @override
  String get chatReplyDeleted => 'Odgovor na obrisanu poruku';

  @override
  String get chatLoadOlder => 'Učitaj starije poruke';

  @override
  String get chatPendingSendingSemantics => 'Šifrovana poruka se šalje';

  @override
  String get chatPendingTerminalSemantics =>
      'Slanje šifrovane poruke trajno nije uspelo. Možete je kopirati ili odbaciti.';

  @override
  String get chatPendingFailedSemantics =>
      'Slanje šifrovane poruke nije uspelo. Možete pokušati ponovo.';

  @override
  String get chatPendingSending => 'Šalje se šifrovana poruka';

  @override
  String get chatPendingTerminal => 'Poruka zahteva pažnju';

  @override
  String get chatPendingNotSentRetry => 'Nije poslato · Pokušaj ponovo';

  @override
  String get chatDiscard => 'Odbaci';

  @override
  String get chatSenderYou => 'vas';

  @override
  String get chatAttachmentUnopenable => 'Ovaj prilog ne može da se otvori.';

  @override
  String get chatMessageActions => 'Radnje za poruku';

  @override
  String chatDeletedSemantics(String sender) {
    return 'Obrisana poruka od $sender';
  }

  @override
  String chatUnverifiedSemantics(String time) {
    return 'Poruka od pošiljaoca koji nije verifikovan, $time';
  }

  @override
  String chatMessageSemantics(String sender, String time, String text) {
    return 'Poruka od $sender, $time: $text';
  }

  @override
  String chatAttachmentSemantics(String sender, String time) {
    return 'Prilog od $sender, $time';
  }

  @override
  String chatEncryptedSemantics(String sender, String time) {
    return 'Šifrovana poruka od $sender, $time';
  }

  @override
  String get chatMessageDeleted => 'Poruka je obrisana';

  @override
  String get chatSenderUnverified =>
      'Pošiljalac nije mogao da se verifikuje. Poruka je skrivena.';

  @override
  String get chatMessageUnsupported =>
      'Ova poruka zahteva noviju verziju aplikacije Veritra';

  @override
  String get chatMessageInvalid => 'Jedna poruka nije mogla da se pročita';

  @override
  String get chatMessageUndecryptable => 'Ova poruka nije mogla da se otključa';

  @override
  String get chatMessageUnapprovedDevice =>
      'Sakrivena je poruka sa uređaja koji nije odobren.';

  @override
  String get chatHiddenWhatHappened => 'Šta se dogodilo?';

  @override
  String get chatHiddenWhatHappenedDetail =>
      'Nismo mogli da potvrdimo da je ova poruka stigla sa jednog od odobrenih uređaja pošiljaoca, pa ostaje skrivena i ne može da se prikaže. Uporedite bezbednosne brojeve sa njim da proverite njegove uređaje.';

  @override
  String get chatKeyRenewalNoAdmin =>
      'Nijedan administrator ni moderator u ovom kanalu ne može da obnovi njegov ključ; zamolite nekog od njih da se pridruži.';

  @override
  String chatSentFromRemovedDevice(String name) {
    return 'Poslato sa uređaja koji je uklonjen sa naloga korisnika $name';
  }

  @override
  String get chatSentFromOwnRemovedDevice =>
      'Poslato sa uređaja koji ste uklonili';

  @override
  String chatReactionFromRemovedDevice(String reaction) {
    return '$reaction poslato sa uklonjenog uređaja';
  }

  @override
  String chatReactionFromFormerMember(String reaction) {
    return '$reaction od bivšeg člana';
  }

  @override
  String chatDevicesNotJoined(String name) {
    return 'Neki uređaji korisnika $name se još nisu pridružili.';
  }

  @override
  String get chatHoldNotSetUp =>
      'Ovo ćaskanje još nije spremno na ovom uređaju, pa ništa ne može da se pošalje.';

  @override
  String get chatHoldFinishSetUp => 'Završi podešavanje';

  @override
  String get chatHoldElsewhere =>
      'Ovo ćaskanje je podešeno na drugom uređaju i ovde još nije spremno. Dok ne bude, sa ovog uređaja ništa ne može da se pošalje.';

  @override
  String chatHoldChecking(String name) {
    return 'Proveravaju se uređaji korisnika $name. Slanje u ovom ćaskanju je pauzirano dok se ne provere.';
  }

  @override
  String chatHoldWaiting(String name) {
    return 'Čeka se da $name otvori aplikaciju i odobri svoje uređaje. Slanje u ovom ćaskanju je pauzirano.';
  }

  @override
  String chatHoldJoining(String name) {
    return 'Uređaji korisnika $name još nisu u ovom ćaskanju. Slanje u ovom ćaskanju je pauzirano dok se bar jedan ne pridruži.';
  }

  @override
  String chatHoldBehind(String name) {
    return 'Server ima stariji spisak uređaja korisnika $name nego što ga je ova aplikacija videla, obično posle vraćanja servera iz rezervne kopije. Slanje u ovom ćaskanju je pauzirano dok se spisak ne ažurira.';
  }

  @override
  String chatHoldRemoved(String name) {
    return 'Uređaj uklonjen sa naloga korisnika $name još je u ovom ćaskanju. Slanje je pauzirano dok ne izađe.';
  }

  @override
  String get chatHoldOwnRemoved =>
      'Uređaj koji ste uklonili još je u ovom ćaskanju. Slanje je pauzirano dok ne izađe.';

  @override
  String chatHoldUnapproved(String name) {
    return 'U ovom ćaskanju je uređaj koji nije na odobrenoj listi korisnika $name. Slanje je pauzirano dok ne bude odobren ili ne izađe.';
  }

  @override
  String get chatHoldOwnUnapproved =>
      'U ovo ćaskanje je dodat uređaj koji niste odobrili. Slanje je pauzirano. Proverite svoje uređaje u Podešavanjima.';

  @override
  String chatHoldConflict(String name) {
    return 'Lista uređaja korisnika $name promenjena je na način koji ne može da se proveri. Slanje u ovom ćaskanju je pauzirano.';
  }

  @override
  String get chatHoldOwnConflict =>
      'Vaša lista uređaja promenjena je na način koji ne može da se proveri. Slanje u ovom ćaskanju je pauzirano.';

  @override
  String chatHoldOutsider(String name) {
    return 'U ovom ćaskanju je i korisnik $name, a trebalo bi da budete samo vi i još jedna osoba. Slanje je pauzirano dok je taj korisnik u njemu.';
  }

  @override
  String get chatHoldCheckAgain => 'Proveri ponovo';

  @override
  String get chatHoldCompare => 'Uporedi bezbednosne brojeve';

  @override
  String get chatHoldTrust => 'Veruj trenutnoj listi';

  @override
  String chatHoldTrustTitle(String name) {
    return 'Želite li da verujete trenutnoj listi uređaja korisnika $name?';
  }

  @override
  String chatHoldTrustBody(String name) {
    return 'Uređaj ili ključ za oporavak korisnika $name potpisao je dve različite verzije liste uređaja. Zamolite korisnika $name da proveri svoje uređaje i ukloni one koje ne prepoznaje. Isti bezbednosni brojevi pokazuju da oboje vidite iste uređaje u ovom ćaskanju, ali ne i koja je verzija prava. Verujte listi tek kada $name potvrdi uređaje u ovom ćaskanju.';
  }

  @override
  String chatHoldTrustBodyAbsent(String name) {
    return 'Uređaj ili ključ za oporavak korisnika $name potpisao je dve različite verzije liste uređaja, a aplikacija ne može da zna koja je prava. Zamolite korisnika $name da proveri svoje uređaje i ukloni one koje ne prepoznaje. Verujte listi tek kada $name potvrdi uređaje na njoj.';
  }

  @override
  String chatHoldTrustNewDevices(String name, int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return 'Uređaji koji nisu bili na listi korisnika $name pre ove promene: $countString. Ako verujete listi, oni će biti odobreni i mogu biti dodati u Vaša ćaskanja.';
  }

  @override
  String chatHoldTrustRecoveryKey(String name) {
    return 'Ova verzija menja i ključ za oporavak korisnika $name. Ko god ima taj ključ može da zameni sve uređaje korisnika $name.';
  }

  @override
  String get chatHoldTrustConfirm => 'Veruj listi';

  @override
  String get chatHoldTrustRefused =>
      'Lista koju server sada prikazuje nije nijedna od dve potpisane verzije, pa ništa nije promenjeno. Pokušajte ponovo kasnije.';

  @override
  String chatHoldTrusted(String name) {
    return 'Trenutnoj listi uređaja korisnika $name sada se veruje.';
  }

  @override
  String get chatMessageWelcomeUnavailable =>
      'Pridruživanje ovom ćaskanju nije uspelo. Zamolite člana da vas ponovo doda.';

  @override
  String chatReactionCount(String reaction, int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '$reaction $countString';
  }

  @override
  String get chatEdited => 'izmenjeno';

  @override
  String get chatTickSent => 'Poslato';

  @override
  String get chatTickDelivered => 'Dostavljeno';

  @override
  String get chatTickRead => 'Pročitano';

  @override
  String chatTypingOne(String name) {
    return '$name kuca…';
  }

  @override
  String chatTypingTwo(String first, String second) {
    return '$first i $second kucaju…';
  }

  @override
  String get chatTypingMany => 'Nekoliko osoba kuca…';

  @override
  String chatReplyingTo(String preview) {
    return 'Odgovor na: $preview';
  }

  @override
  String get chatCancelReply => 'Otkaži odgovor';

  @override
  String get chatChannelChanged =>
      'Ovaj kanal se promenio. Proveri ga i pošalji ponovo.';

  @override
  String chatPostingIn(String channel, String community) {
    return 'Objava u #$channel · $community';
  }

  @override
  String chatUnsentDraft(String preview) {
    return 'Neposlat tekst od ranije: $preview';
  }

  @override
  String get chatUnsentDraftUse => 'Koristi ovde';

  @override
  String get chatSendingFile => 'Slanje datoteke';

  @override
  String get chatAttachFile => 'Priloži datoteku';

  @override
  String get chatAddTooltip => 'Dodaj datoteku ili anketu';

  @override
  String get chatComposerHint => 'Poruka';

  @override
  String get chatPostingRestricted => 'Samo administratori mogu da objavljuju';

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
      'Slanje je ovde pauzirano: ažuriranje šifrovanja za ovaj razgovor nije moglo da se pošalje. Pokušajte ponovo ili ga odbacite. Ostali razgovori i dalje rade.';

  @override
  String get chatPausedDiscard => 'Odbaci ažuriranje';

  @override
  String get chatPausedNoticeRetryOnly =>
      'Slanje je ovde pauzirano: ažuriranje šifrovanja za ovaj razgovor nije moglo da se pošalje. Pokušajte ponovo. Ostali razgovori i dalje rade.';

  @override
  String get chatPausedDiscardRefused =>
      'Ovo ažuriranje šifrovanja ne može da se odbaci. Pokušajte ponovo ili napustite razgovor.';

  @override
  String get chatPausedRoleChangeNotMade =>
      'Ažuriranje je odbačeno, pa promena uloge nije izvršena. Ponovite je ako je i dalje želite.';

  @override
  String get chatSyncPausedNotice =>
      'Poruke u ovom razgovoru su pauzirane: ažuriranje šifrovanja nije moglo da se primeni. Nijedna poruka nije preskočena, a ostali razgovori i dalje rade.';

  @override
  String get chatSyncHeldNotice =>
      'Poruke u ovom razgovoru čekaju: promena članstva ili uloge traži potvrdu koju ovaj uređaj još nema. Ponovo se proverava automatski. Nijedna poruka nije preskočena, a ostali razgovori i dalje rade.';

  @override
  String get chatRemovalHoldNotice =>
      'Vaša poruka čeka da se završi ažuriranje šifrovanja posle uklanjanja člana, a zatim se šalje.';

  @override
  String get chatNoPeerReadOnly =>
      'Niko drugi u ovom razgovoru ne može ponovo da doda ovaj uređaj, pa je istorija ovde samo za čitanje. Započnite novi razgovor da biste slali poruke.';

  @override
  String get chatWaitingForReadd =>
      'Ponovo ste dodati u ovaj razgovor, ali ovaj uređaj još nije u njegovoj grupi za šifrovanje. Ne može ovde da čita ni da šalje nove poruke dok ga ne doda aplikacija drugog člana. To se dešava samo od sebe čim neko od njih bude na mreži.';

  @override
  String get chatWaitingForReaddHeld =>
      'Vaša poruka čeka dotle, a zatim se šalje, ako aplikacija ostane pokrenuta; u suprotnom ostaje u polju za unos. Dobiće je svi koji tada budu u razgovoru, a članovi se dotle mogu promeniti.';

  @override
  String get chatNoPeerCheckFailed =>
      'Članovi ovog razgovora trenutno ne mogu da se provere. Pokušajte ponovo za trenutak.';

  @override
  String get chatAttachment => 'Prilog';

  @override
  String chatAttachmentOne(String name) {
    return 'Prilog: $name';
  }

  @override
  String chatAttachmentMany(String name, int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return 'Prilozi: $name i još $countString';
  }

  @override
  String get demoBannerLabel => 'Demo verzija · šifrovanje bez revizije';

  @override
  String demoBannerNotice(String label) {
    return '$label. Nije za stvarne razgovore.';
  }

  @override
  String dateTimeJoined(String date, String time) {
    return '$date · $time';
  }

  @override
  String get backupErrorNetwork =>
      'Server nije dostupan. Pokušajte ponovo; vraćanje se nastavlja tamo gde je stalo.';

  @override
  String get backupErrorNotFound =>
      'Ovaj kod za oporavak je nepoznat, istekao je ili je već iskorišćen.';

  @override
  String get backupErrorBusy =>
      'Ova rezervna kopija se upravo preuzima na drugom mestu. Pokušajte ponovo za nekoliko minuta.';

  @override
  String get backupErrorWrongKey =>
      'Ovaj kod za oporavak ne otvara rezervnu kopiju.';

  @override
  String get backupErrorCorrupt =>
      'Rezervna kopija je oštećena i ne može da se vrati.';

  @override
  String get backupErrorDeviceNotEmpty =>
      'Ovaj uređaj već ima nalog. Odjavite se i resetujte uređaj pre vraćanja rezervne kopije.';

  @override
  String get backupErrorTooLarge =>
      'Rezervna kopija je veća od onoga što ova aplikacija podržava.';

  @override
  String get backupErrorStorage =>
      'Ovaj uređaj nije mogao da sačuva rezervnu kopiju.';

  @override
  String get backupRestoredLinkToFinish =>
      'Vaše poruke i podešavanja su vraćeni na ovaj uređaj. Da biste završili, povežite ovaj uređaj sa drugog uređaja koji je prijavljen na vaš nalog. Ako ste izgubili sve uređaje, koristite „Izgubili ste sve uređaje?“ sa lozinkom i ključem za oporavak.';

  @override
  String get syncErrorCursorExpired =>
      'Ovaj uređaj je bio odsutan duže nego što server čuva ažuriranja. Vratite rezervnu kopiju ili ponovo povežite ovaj uređaj.';

  @override
  String get syncErrorControlMissing =>
      'Ažuriranje šifrovanja za neki razgovor nedostaje ili je oštećeno. Poruke su pauzirane da nijedna ne bi bila preskočena.';

  @override
  String get syncErrorMlsState =>
      'Ovaj uređaj nije mogao da ažurira svoje stanje šifrovanja. Poruke su pauzirane da nijedna ne bi bila preskočena.';

  @override
  String get syncErrorUndecryptable =>
      'Poruka nije mogla da se pročita na ovom uređaju. Poruke su pauzirane da nijedna ne bi bila preskočena.';

  @override
  String get syncErrorUnsupportedEvent =>
      'Server je poslao ažuriranje koje ova verzija aplikacije ne prepoznaje. Ažurirajte aplikaciju, pa pokušajte ponovo.';

  @override
  String get syncErrorCryptoUnavailable =>
      'Šifrovanje nije dostupno u ovoj verziji aplikacije, pa šifrovana ažuriranja ne mogu da se primene.';

  @override
  String get syncErrorStopped =>
      'Sinhronizacija je zaustavljena. Pokušajte ponovo.';

  @override
  String get syncErrorLocalStorage =>
      'Ovaj uređaj nije mogao da čita ili piše u svoje lokalno skladište. Poruke su pauzirane da nijedna ne bi bila preskočena. Oslobodite prostor ili ponovo pokrenite aplikaciju, pa pokušajte ponovo.';

  @override
  String get syncErrorRecordLimit =>
      'Jedan razgovor je postao prevelik da bi ovaj uređaj sačuvao njegove šifrovane podatke. Poruke su pauzirane da nijedna ne bi bila preskočena. Napustite taj razgovor da biste nastavili.';

  @override
  String get syncErrorRecordLimitDevice =>
      'Šifrovani podaci ovog uređaja postali su preveliki za čuvanje. Poruke su pauzirane da nijedna ne bi bila preskočena. Ponovo povežite ovaj uređaj da biste nastavili.';

  @override
  String syncErrorRecordLimitNamed(String title) {
    return 'Razgovor „$title“ je postao prevelik da bi ovaj uređaj sačuvao njegove šifrovane podatke. Poruke su pauzirane da nijedna ne bi bila preskočena. Napustite taj razgovor da biste nastavili.';
  }

  @override
  String bannerLeaveNamed(String title) {
    return 'Napusti „$title“';
  }

  @override
  String bannerLeaveNamedTitle(String title) {
    return 'Napustiti „$title“?';
  }

  @override
  String get syncErrorStorageBusy =>
      'Skladište ovog uređaja je zauzeto ili puno. Sinhronizacija će uskoro pokušati ponovo.';

  @override
  String get apiErrorSessionInvalid =>
      'Vaša sesija više nije važeća. Prijavite se ponovo.';

  @override
  String get apiErrorInvalidCredentials =>
      'Prijava nije uspela. Proverite korisničko ime i lozinku.';

  @override
  String get apiErrorRecentAuth =>
      'Potvrdite lozinku pre ove osetljive radnje.';

  @override
  String get apiErrorDeviceNotLinked =>
      'Ovaj uređaj mora biti povezan pre prijave lozinkom.';

  @override
  String get apiErrorForbidden => 'Nemate dozvolu za to.';

  @override
  String get apiErrorNotFound =>
      'Ta stavka nije pronađena. Možda je uklonjena.';

  @override
  String get apiErrorAlreadySetup =>
      'Ovaj server već ima vlasnika. Umesto toga se prijavite ili se pridružite uz pozivnicu.';

  @override
  String get apiErrorLastOwner =>
      'Prenesite vlasništvo pre nego što onemogućite poslednji nalog vlasnika.';

  @override
  String get apiErrorWeakPassword => 'Lozinka mora imati 12–72 znaka.';

  @override
  String get apiErrorInvalidInvite =>
      'Taj kod pozivnice nije važeći, istekao je ili je već iskorišćen do kraja.';

  @override
  String get apiErrorInvalidDeviceLink =>
      'Taj kod za povezivanje nije važeći ili je istekao. Generišite novi na povezanom uređaju.';

  @override
  String get apiErrorTranscriptMismatch =>
      'Lokalno verifikovani akreditivi uređaja su se promenili. Generišite novu vezu i ponovo uporedite oba uređaja.';

  @override
  String get apiErrorInvalidDeviceName => 'Taj naziv uređaja nije važeći.';

  @override
  String get apiErrorInvalidName => 'Taj naziv nije važeći.';

  @override
  String get apiErrorInvalidMaxUses =>
      'Ograničenje broja korišćenja pozivnice nije važeće.';

  @override
  String get apiErrorInvalidExpiry => 'To vreme isteka nije važeće.';

  @override
  String get apiErrorInvalidConversationKind =>
      'Server je odbio ovu vrstu razgovora.';

  @override
  String get apiErrorInvalidRetention =>
      'To trajanje nestajućih poruka nije podržano.';

  @override
  String get apiErrorInvalidRole => 'Ta uloga člana nije važeća.';

  @override
  String get apiErrorAccountRequired =>
      'Izaberite nalog koji želite da dodate.';

  @override
  String get apiErrorUploadTooLarge =>
      'Ta datoteka je prevelika za otpremanje.';

  @override
  String get apiErrorKeyPackageRefused =>
      'Server je odbio ključeve za šifrovanje ove verzije aplikacije. Potreban je klijent sa podrškom za produkciono šifrovanje.';

  @override
  String get apiErrorStorage =>
      'Server je imao problem sa skladištem. Pokušajte ponovo uskoro.';

  @override
  String get apiErrorStorageFull =>
      'Server nema više prostora za ovaj nalog. Izbrišite starije priloge ili zatražite od administratora više prostora.';

  @override
  String get apiErrorBlobIntegrity =>
      'Šifrovani prilog nije mogao da se verifikuje. Odbacite ga i pokušajte ponovo.';

  @override
  String get apiErrorSetupToken =>
      'Kod za podešavanje nedostaje ili je pogrešan. Koristite onaj koji je server ispisao pri pokretanju (demo ga čuva u data/demo/setup-token).';

  @override
  String get apiErrorDraining =>
      'Server se ponovo pokreće. Pokušajte ponovo uskoro.';

  @override
  String get apiErrorIdempotencyConflict =>
      'Ova poruka je već poslata sa drugačijim podacima. Odbacite je i napišite novu poruku.';

  @override
  String get apiErrorMessageExpired => 'Ta poruka je istekla.';

  @override
  String get apiErrorRecoveryInProgress =>
      'Drugo vraćanje već preuzima ovu rezervnu kopiju. Pokušajte ponovo uskoro.';

  @override
  String get apiErrorWriteRateLimited =>
      'Trenutno šaljete mnogo. Sačekajte minut i pokušajte ponovo.';

  @override
  String get apiErrorServerStorageLow =>
      'Serveru skoro ponestaje prostora, pa su nove poruke i otpremanja pauzirani. Zamolite administratora da oslobodi prostor.';

  @override
  String get apiErrorDeviceLimit =>
      'Ovaj nalog već ima najveći dozvoljeni broj uređaja. Prvo uklonite jedan u Podešavanjima.';

  @override
  String get apiErrorDeviceLinkLimit =>
      'Previše povezivanja uređaja je na čekanju. Prvo dovršite ili otkažite jedno.';

  @override
  String get apiErrorConversationLimit =>
      'Dostigli ste najveći dozvoljeni broj razgovora na ovom serveru. Prvo napustite ili izbrišite jedan.';

  @override
  String get apiErrorConversationMemberLimit => 'Ovaj razgovor je pun.';

  @override
  String get apiErrorChannelLimit =>
      'Ova zajednica već ima najviše kanala koje može da ima (128).';

  @override
  String get apiErrorConflict =>
      'Ovo se u međuvremenu promenilo na serveru. Osvežite i pokušajte ponovo.';

  @override
  String get apiErrorRateLimited =>
      'Previše pokušaja. Sačekajte trenutak i pokušajte ponovo.';

  @override
  String get apiErrorEncryption =>
      'Server je odbio šifrovane podatke iz ove verzije aplikacije.';

  @override
  String get apiErrorServer =>
      'Server je imao problem. Pokušajte ponovo uskoro.';

  @override
  String get apiErrorInvalidRequest =>
      'Server je odbio zahtev. Proverite unos i pokušajte ponovo.';

  @override
  String get errorUnexpectedResponse => 'Server je vratio neočekivan odgovor.';

  @override
  String get errorConversationPaused => 'Slanje je pauzirano u ovom razgovoru.';

  @override
  String get errorConversationApprovalHeld =>
      'Slanje u ovom ćaskanju je pauzirano zbog nečijih uređaja. Obaveštenje u ćaskanju kaže čijih i zašto.';

  @override
  String get errorDirectChatPerson =>
      'Aplikacija nije mogla da potvrdi da je ovo ćaskanje sa osobom pod čijim imenom je prikazano, pa ništa nije poslato. Vratite se na ćaskanja, proverite ime i otvorite ga ponovo.';

  @override
  String get errorDirectChatNotKnown =>
      'Ovaj uređaj još ne može da utvrdi s kim je ovo ćaskanje, pa ništa nije poslato. Pokušajte kasnije.';

  @override
  String errorDirectChatSomeoneElse(String name) {
    return 'Server je vratio ćaskanje koje nije sa korisnikom $name, pa nije otvoreno. Ništa nije promenjeno ni poslato.';
  }

  @override
  String errorDirectChatUnsure(String name) {
    return 'Ovaj uređaj još ne može da utvrdi da li je to ćaskanje sa korisnikom $name, pa nije otvoreno. Pokušajte kasnije.';
  }

  @override
  String get errorDeviceListNotApproved =>
      'Taj uređaj još nije na odobrenoj listi svog vlasnika. Biće dodat kada bude.';

  @override
  String errorDeviceListsUnchecked(String name) {
    return 'Nismo mogli da proverimo uređaje korisnika $name. Proverite vezu i pokušajte ponovo.';
  }

  @override
  String errorDeviceListBehind(String name) {
    return 'Još ne možete da dodate korisnika $name. Server ima stariji spisak uređaja tog korisnika nego što ga je ova aplikacija videla, obično posle vraćanja servera iz rezervne kopije. Pokušajte kasnije.';
  }

  @override
  String get errorOwnDeviceListBehind =>
      'Vaši uređaji trenutno ne mogu da se menjaju. Ovaj server ima njihov stariji spisak, obično posle vraćanja servera iz rezervne kopije. Proverite vezu i pokušajte ponovo kasnije. Ako ste izgubili uređaj, promenite lozinku i uklonite pristupne ključeve koje bi mogao da koristi. Tako se vaši drugi uređaji odjavljuju, a izgubljeni više ne može da se prijavi.';

  @override
  String get errorOwnDeviceListUnsettled =>
      'Spisak vaših uređaja se upravo proveravao. Pokušajte ponovo.';

  @override
  String get errorDeviceListConflict =>
      'Odobrena lista uređaja vašeg naloga promenjena je na način koji ne može da se proveri. Uporedite bezbednosne brojeve sa kontaktom pre nego što promenite uređaje.';

  @override
  String get errorOutboxFull =>
      'Vaš red šifrovanih poruka je pun. Pošaljite ili odbacite poruku na čekanju pre nego što napišete novu.';

  @override
  String get errorCryptoStateFormatUnsupported =>
      'Šifrovani podaci na ovom uređaju sačuvani su u formatu koji ova verzija aplikacije ne može da pročita. Ponovo povežite ovaj uređaj da biste nastavili da šaljete poruke.';

  @override
  String get errorConversationTooLarge =>
      'Ovaj razgovor je postao prevelik da bi ovaj uređaj sačuvao njegove šifrovane podatke. Ništa nije promenjeno. Možete da napustite ovaj razgovor da bi ostali razgovori radili.';

  @override
  String get errorCryptoRecordLimit =>
      'Šifrovani podaci ovog uređaja postali su preveliki za čuvanje. Ništa nije promenjeno. Ponovo povežite ovaj uređaj da biste nastavili da šaljete poruke.';

  @override
  String get errorConversationPausedDetail =>
      'Slanje je pauzirano u ovom razgovoru jer je server odbio ažuriranje šifrovanja. Ostali razgovori i dalje rade.';

  @override
  String get errorEncryptionUnavailable =>
      'Ova verzija aplikacije još ne sadrži produkcioni mehanizam za šifrovanje, pa ova radnja nije dostupna.';

  @override
  String get errorActionUnavailable =>
      'Ova radnja nije dostupna u ovoj verziji aplikacije.';

  @override
  String get errorGeneric => 'Došlo je do greške. Pokušajte ponovo.';

  @override
  String get errorTimeout =>
      'Serveru je trebalo predugo da odgovori. Pokušajte ponovo.';

  @override
  String get errorUnreachable =>
      'Server nije dostupan. Proverite adresu servera i vezu.';

  @override
  String get probeChecking => 'Provera servera…';

  @override
  String get probeReached => 'Veritra server je dostupan.';

  @override
  String probeConnectedTo(String name) {
    return 'Povezano sa serverom $name.';
  }

  @override
  String get probeInvalidOrigin =>
      'Unesite HTTPS adresu servera, na primer https://chat.example.org.';

  @override
  String get probeInsecure =>
      'Veritra zahteva HTTPS. Postavite server koji sami hostujete iza TLS-a sa pouzdanim sertifikatom ili iza Caddy-ja.';

  @override
  String get probeDnsFailure =>
      'Ta adresa nije pronađena. Proverite naziv hosta i pokušajte ponovo.';

  @override
  String get probeTlsFailure =>
      'Sertifikat servera nije prihvaćen. Koristite pouzdan sertifikat ili podesite Caddy TLS.';

  @override
  String get probeTimedOut =>
      'Serveru je trebalo predugo da odgovori. Proverite adresu i vezu.';

  @override
  String get probeNotVeritra => 'Ta adresa ne izgleda kao Veritra server.';

  @override
  String get probeUnavailable =>
      'Server nije dostupan. Proverite adresu i vezu.';

  @override
  String get outboxSendFailed =>
      'Ova šifrovana poruka nije mogla da se pošalje. Kopirajte je ili je odbacite.';

  @override
  String get outboxSealedRefused =>
      'Nije poslato skriveno: server nije hteo da primi ovu poruku bez vašeg imena. Pošaljite je normalno (server će videti da je od vas) ili je odbacite.';

  @override
  String get chatSendNormally => 'Pošalji normalno';

  @override
  String get outboxSealedResendHeld =>
      'Ovaj razgovor ažurira šifrovanje. Pokušajte ponovo za trenutak.';

  @override
  String get outboxSealedResendUnavailable =>
      'Ova poruka više ne može da se pošalje normalno. Kopirajte je ili je odbacite.';

  @override
  String get recoveryRestoreFailed =>
      'Ovaj uređaj nije mogao da vrati svoju šifrovanu sesiju. Pokušajte ponovo ili nastavite na prijavu bez brisanja lokalnih podataka.';

  @override
  String get recoveryProfileLocked =>
      'Ovaj profil je već otvoren u drugom Veritra prozoru. Zatvorite taj prozor, pa pokušajte ponovo.';

  @override
  String get recoveryKeyUnavailable =>
      'Ovaj uređaj nije mogao da pročita svoje bezbedno skladište. Otključajte uređaj i pokušajte ponovo. Vaše poruke su sačuvane.';

  @override
  String get recoveryKeyMissing =>
      'Ključ koji štiti poruke ovog uređaja nedostaje ili se ne podudara. Ništa nije obrisano. Možete pokušati ponovo ili resetovati ovaj uređaj i ponovo ga povezati.';

  @override
  String get recoveryResetFailed =>
      'Resetovanje nije završeno. Ništa nije obrisano. Pokušajte ponovo.';

  @override
  String get recoveryUpgradeFailed =>
      'Ovaj uređaj nije mogao da ažurira skladište poruka za ovu verziju aplikacije Veritra, na primer zato što je uređaj pun. Ništa nije promenjeno niti obrisano. Oslobodite malo prostora, pa pokušajte ponovo.';

  @override
  String get recoveryUpgradeStillFull =>
      'Ovaj uređaj ni sada nije mogao da ažurira skladište poruka. Ništa nije promenjeno niti obrisano. Oslobodite još prostora i pokušajte ponovo ili resetujte ovaj uređaj i ponovo ga povežite.';

  @override
  String get recoveryUpgradeError =>
      'Ovaj uređaj nije mogao da ažurira skladište poruka za ovu verziju aplikacije Veritra. Ništa nije promenjeno niti obrisano. Pokušajte ponovo. Ako i dalje ne uspeva, možete da resetujete ovaj uređaj i ponovo ga povežete.';

  @override
  String get recoveryStorageDamaged =>
      'Skladište poruka na ovom uređaju je oštećeno i ne može da se pročita, pa je sinhronizacija zaustavljena. Ništa nije obrisano. Pokušajte ponovo ili resetujte ovaj uređaj i ponovo ga povežite.';

  @override
  String get recoverySqliteFeatureMissing =>
      'Ova verzija aplikacije Veritra ne može da otvori svoje skladište poruka: u mašini baze podataka nedostaje podrška za šifrovanje ili pretragu. Vaši podaci nisu promenjeni niti obrisani. Instalirajte verziju aplikacije Veritra koja ih podržava.';

  @override
  String get errorPasswordLoginNeedsLink =>
      'Novi telefon? Dodajte ga pomoću uređaja koji već koristite.';

  @override
  String get attachmentSendFailedState => 'Prilog nije mogao da se pošalje.';

  @override
  String get errorRelinkRequired => 'Ovaj uređaj mora ponovo da se poveže.';

  @override
  String get recoveryKeyStepMovedBack =>
      'Vratili ste se na korak vraćanja, pa ovaj ključ za oporavak nije sačuvan. Završite ili preskočite vraćanje, pa postavite ključ.';

  @override
  String get pushTestSent =>
      'Proba je poslata. Obaveštenje bi trebalo da stigne u roku od jednog minuta.';

  @override
  String get pushTestGone =>
      'Usluga dostave više ne prihvata ovaj uređaj. Registracija se ponavlja.';

  @override
  String get pushTestRejected =>
      'Usluga dostave nije prihvatila probu. Pokušajte ponovo kasnije.';

  @override
  String get pushTestRateLimited => 'Sačekajte minut pre slanja nove probe.';

  @override
  String get pushTestNotRegistered =>
      'Ovaj uređaj još nije registrovan za push obaveštenja.';

  @override
  String get pushTestFailed => 'Proba nije mogla da se pošalje.';

  @override
  String errorServerNotAllowed(String url) {
    return 'Ova verzija aplikacije ne dozvoljava adresu servera $url. Koristite https:// adresu servera.';
  }

  @override
  String get muteEightHours => 'Na 8 sati';

  @override
  String get muteOneWeek => 'Na nedelju dana';

  @override
  String get muteAlways => 'Dok ponovo ne uključim';

  @override
  String get muteStatusAlways => 'Utišano dok ponovo ne uključite obaveštenja.';

  @override
  String muteStatusUntil(String time) {
    return 'Utišano do $time.';
  }

  @override
  String get chatMoreReactions => 'Više reakcija';

  @override
  String get emojiSearchHint =>
      'Pretražite po imenu ili unesite ili nalepite emodži';

  @override
  String emojiUseTyped(String emoji) {
    return 'Koristi $emoji';
  }

  @override
  String get emojiNoResults =>
      'Nema emodžija sa tim imenom. Unesite ili nalepite ga.';

  @override
  String get emojiGroupSmileys => 'Smajliji';

  @override
  String get emojiGroupPeople => 'Ljudi';

  @override
  String get emojiGroupAnimals => 'Životinje i priroda';

  @override
  String get emojiGroupFood => 'Hrana i piće';

  @override
  String get emojiGroupTravel => 'Putovanja i mesta';

  @override
  String get emojiGroupActivities => 'Aktivnosti';

  @override
  String get emojiGroupObjects => 'Predmeti';

  @override
  String get emojiGroupSymbols => 'Simboli';

  @override
  String get emojiGroupFlags => 'Zastave';

  @override
  String get searchModeMessages => 'Poruke';

  @override
  String get searchModePeople => 'Ljudi';

  @override
  String get searchMessagesHint => 'Pretražite poruke na ovom uređaju…';

  @override
  String get searchMessagesIntroTitle => 'Pretraga ovog uređaja';

  @override
  String get searchMessagesIntroMessage =>
      'Nalazi tekst u porukama koje ovaj uređaj čuva. Pretraga se odvija ovde i nikada se ne šalje serveru.';

  @override
  String get searchMessagesNoResultsTitle => 'Nema pronađenih poruka';

  @override
  String get searchMessagesNoResultsMessage =>
      'Ništa na ovom uređaju ne odgovara. Poruke koje su istekle ili su obrisane nestaju i iz pretrage.';

  @override
  String get searchMessagesFailed =>
      'Pretraga nije mogla da pročita lokalnu bazu podataka.';

  @override
  String attachmentTooLarge(String fileName, String limit) {
    return 'Datoteka $fileName je veća nego što ovaj server dozvoljava ($limit).';
  }

  @override
  String attachmentEmptyFile(String fileName) {
    return 'Datoteka $fileName je prazna i ne može da se pošalje.';
  }

  @override
  String attachmentTooMany(int count) {
    return 'Najviše $count datoteka može da čeka na zajedničko slanje.';
  }

  @override
  String attachmentRemove(String fileName) {
    return 'Ukloni $fileName';
  }

  @override
  String get attachmentOpenFailed =>
      'Datoteka nije mogla da se otvori. Ovaj uređaj možda nema aplikaciju za nju.';

  @override
  String get attachmentDropHint => 'Otpustite datoteke da biste ih priložili';

  @override
  String attachmentSentCount(int done, int total) {
    return 'Šalje se datoteka $done od $total';
  }

  @override
  String get settingsAdmin => 'Administracija';

  @override
  String get settingsAdminDetail => 'Nalozi i dnevnik revizije';

  @override
  String get settingsBots => 'Botovi';

  @override
  String get botsIntro =>
      'Bot objavljuje automatske poruke, na primer upozorenja servera, u grupama u koje je dodat.';

  @override
  String get botsOwnerKeyFirst =>
      'Prvo napravite vlasnički ključ bota (veritra-notify owner-key). Opoziv samo zaustavlja bota na ovom serveru; za trajno povlačenje bota potreban je taj ključ.';

  @override
  String get botsNew => 'Novi bot';

  @override
  String get botsName => 'Ime bota';

  @override
  String get botsCreate => 'Napravi bota';

  @override
  String get botsNameTaken =>
      'Ovo ime je zauzeto ili ga čuva neiskorišćen kod za podešavanje. Izaberite drugo ime ili otkažite kod ispod.';

  @override
  String botsCodeTitle(String name) {
    return 'Kod za podešavanje bota @$name';
  }

  @override
  String get botsCodeMessage =>
      'Unesite ovaj kod u program bota. Prikazuje se samo jednom, sada. Bot će se pojaviti na spisku kada njegov program iskoristi kod.';

  @override
  String botsCodeExpires(String time) {
    return 'Važi za jednu upotrebu, do $time';
  }

  @override
  String botsCreateUnsure(String name) {
    return 'Od servera nije stigao upotrebljiv odgovor. Ako je kod za podešavanje napravljen, izgubljen je i nalazi se na spisku ispod: tamo ga otkažite. Možete bezbedno ponovo da probate ime @$name.';
  }

  @override
  String get botsCodeKeepOpen =>
      'Kada kopirate kod, ne zatvarajte aplikaciju, kako bi mogla da ga obriše iz ostave.';

  @override
  String get botsCodeCopiedShort => 'Kopirano';

  @override
  String get botsCodeCopied => 'Kod za podešavanje je kopiran.';

  @override
  String get botsCodeDone => 'Sačuvao/la sam kod';

  @override
  String get botsList => 'Botovi na ovom serveru';

  @override
  String get botsEmptyTitle => 'Još nema botova';

  @override
  String get botsEmptyMessage =>
      'Bot se pojavljuje ovde kada njegov program iskoristi kod za podešavanje.';

  @override
  String get botsAddedByYou => 'Dodali ste ga vi';

  @override
  String get botsAddedByOther => 'Dodao ga je neko drugi';

  @override
  String get botsRevoke => 'Opozovi';

  @override
  String botsRevokeNamed(String name) {
    return 'Opozovi bota @$name';
  }

  @override
  String get botsRevokeTitle => 'Opozvati ovog bota?';

  @override
  String botsRevokeMessage(String name) {
    return 'Bot @$name će odmah prestati da radi i više neće moći da šalje ni prima poruke. Ovo se ne može poništiti. Za zamenu napravite novog bota sa drugim imenom.';
  }

  @override
  String get botsRevokedPill => 'Opozvan';

  @override
  String get botsStoppedPill => 'Suspendovan';

  @override
  String get botsOwnerStoppedPill => 'Vlasnik suspendovan';

  @override
  String get botsOpenCodes => 'Neiskorišćeni kodovi za podešavanje';

  @override
  String get botsCancelCode => 'Otkaži kod';

  @override
  String get botsKeepCode => 'Zadrži kod';

  @override
  String botsCancelCodeNamed(String name) {
    return 'Otkaži kod za podešavanje bota @$name';
  }

  @override
  String get botsCancelCodeTitle => 'Otkazati ovaj kod za podešavanje?';

  @override
  String botsCancelCodeMessage(String name) {
    return 'Kod za bota @$name će odmah prestati da važi, i za program koji ga upravo koristi. Ime je zatim ponovo slobodno.';
  }

  @override
  String get botsCodeGone =>
      'Ovaj kod je već iskorišćen, otkazan ili istekao. Ako je iskorišćen, njegov bot je na spisku: opozovite ga ako ga ne prepoznajete.';

  @override
  String get botsListCut =>
      'Na ovom serveru ima više botova ili kodova nego što ovaj spisak prikazuje. Prvo su botovi koji još mogu da se prijave.';

  @override
  String get adminAccountsTab => 'Nalozi';

  @override
  String get adminAuditTab => 'Dnevnik revizije';

  @override
  String get adminSuspend => 'Suspenduj';

  @override
  String get adminUnsuspend => 'Ponovo aktiviraj';

  @override
  String get adminSuspendTitle => 'Suspendovati ovaj nalog?';

  @override
  String adminSuspendMessage(String username) {
    return 'Nalog @$username biće odjavljen svuda i neće moći da se prijavi dok ga ponovo ne aktivirate.';
  }

  @override
  String get adminUnsuspendTitle => 'Ponovo aktivirati ovaj nalog?';

  @override
  String adminUnsuspendMessage(String username) {
    return '@$username će ponovo moći da se prijavi.';
  }

  @override
  String get adminSuspendedPill => 'Suspendovan';

  @override
  String adminAccountSummary(String role, int devices, String storage) {
    String _temp0 = intl.Intl.pluralLogic(
      devices,
      locale: localeName,
      other: '$devices uređaja',
      few: '$devices uređaja',
      one: '$devices uređaj',
    );
    return '$role · $_temp0 · $storage';
  }

  @override
  String adminEventBy(String actor) {
    return 'Izvršilac: $actor';
  }

  @override
  String get adminActorUnknown => 'Neko';

  @override
  String adminEventSuspended(String actor, String target) {
    return '$actor je suspendovao/la $target';
  }

  @override
  String adminEventReactivated(String actor, String target) {
    return '$actor je ponovo aktivirao/la $target';
  }

  @override
  String adminEventRegistered(String actor) {
    return '$actor se pridružio/la serveru';
  }

  @override
  String adminEventOwnerCreated(String actor) {
    return '$actor je napravio/la nalog vlasnika';
  }

  @override
  String adminEventSignedIn(String actor) {
    return '$actor se prijavio/la';
  }

  @override
  String adminEventSignedOut(String actor) {
    return '$actor se odjavio/la';
  }

  @override
  String adminEventSignedOutOthers(String actor) {
    return '$actor je odjavio/la ostale svoje uređaje';
  }

  @override
  String adminEventPasswordChanged(String actor) {
    return '$actor je promenio/la lozinku';
  }

  @override
  String adminEventDeviceSignedOut(String actor) {
    return '$actor je odjavio/la jedan uređaj';
  }

  @override
  String adminEventInviteCreated(String actor) {
    return '$actor je napravio/la pozivnicu';
  }

  @override
  String adminEventInviteRevoked(String actor) {
    return '$actor je isključio/la pozivnicu';
  }

  @override
  String adminEventOther(String actor, String event) {
    return '$actor: $event';
  }

  @override
  String get adminLoadMore => 'Učitaj još';

  @override
  String get adminNoAccounts => 'Nema naloga';

  @override
  String get adminNoEvents => 'Još nema događaja revizije';

  @override
  String requestsSection(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return 'Zahtevi ($countString)';
  }

  @override
  String get requestsTitle => 'Zahtev za poruku';

  @override
  String requestFrom(String name) {
    return '$name želi da vam piše';
  }

  @override
  String get requestUnknownSender => 'Neko koga ne poznajete';

  @override
  String get requestExplanation =>
      'Ništa od ove osobe se ne prikazuje niti preuzima, i ona ne može da vidi da ste nešto pročitali, dok ne prihvatite.';

  @override
  String get requestSharedTitle => 'Šta ta osoba vidi';

  @override
  String get requestSharedNow =>
      'Sada: ne zna da ste ovo otvorili i ne šalje se potvrda o čitanju.';

  @override
  String get requestSharedAccept =>
      'Ako prihvatite: videće kada kucate i, ako su potvrde o čitanju uključene u podešavanjima, kada pročitate njihove poruke.';

  @override
  String get requestSharedDelete => 'Ako izbrišete: ne dobija obaveštenje.';

  @override
  String get requestAccept => 'Prihvati';

  @override
  String get requestBlock => 'Blokiraj';

  @override
  String get requestDelete => 'Izbriši';

  @override
  String get requestBlockTitle => 'Blokirati ovu osobu?';

  @override
  String requestBlockMessage(String name) {
    return '$name više neće moći da vam piše, a ovaj razgovor će biti uklonjen.';
  }

  @override
  String get requestDeleteTitle => 'Izbrisati ovaj zahtev?';

  @override
  String get requestDeleteMessage =>
      'Razgovor se uklanja sa ovog uređaja. Pošiljalac nije obavešten.';

  @override
  String get w8PinnedMessage => 'Zakačena poruka';

  @override
  String get w8Pin => 'Zakači poruku';

  @override
  String get w8Unpin => 'Otkači poruku';

  @override
  String w8PinDays(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'Zakači na $days dana',
      few: 'Zakači na $days dana',
      one: 'Zakači na $days dan',
    );
    return '$_temp0';
  }

  @override
  String get w8Forward => 'Prosledi';

  @override
  String get w8Forwarded => 'Prosleđeno';

  @override
  String get w8ForwardedMany => 'Prosleđeno više puta';

  @override
  String get w8Star => 'Označi zvezdicom';

  @override
  String get w8Unstar => 'Ukloni zvezdicu';

  @override
  String get w8DeleteForMe => 'Izbriši za mene';

  @override
  String get w8DeletedForMe => 'Izbrisano na ovom uređaju';

  @override
  String get w8DeleteForMeUndoFailed => 'Ova poruka ne može da se vrati.';

  @override
  String get w8Archive => 'Arhiviraj';

  @override
  String get w8Unarchive => 'Vrati iz arhive';

  @override
  String get w8PinChat => 'Zakači ćaskanje';

  @override
  String get w8UnpinChat => 'Otkači ćaskanje';

  @override
  String get w8ArchivedChats => 'Arhivirana ćaskanja';

  @override
  String get w8Chats => 'Ćaskanja';

  @override
  String get w8MentionsMuted => 'Pominjanja u utišanim ćaskanjima';

  @override
  String get w8MentionsMutedDetail =>
      'Obaveštenje kada vas član pomene, čak i u utišanom ćaskanju.';

  @override
  String get chatPreviewsSetting => 'Prikaži poslednju poruku';

  @override
  String get chatPreviewsSettingDetail => 'Čita se samo sa ovog uređaja.';

  @override
  String get b2LinkPreviews => 'Pregledi linkova';

  @override
  String get b2LinkPreviewsDetail =>
      'Kada pošaljete link, ovaj uređaj može da preuzme stranicu i stavi pregled u šifrovanu poruku. Sajt vidi adresu ovog uređaja. Server i osobe kojima pišete nikada ne preuzimaju stranicu.';

  @override
  String get b2LinkPreviewsOff => 'Isključeno';

  @override
  String get b2LinkPreviewsKnown => 'Poznati sajtovi';

  @override
  String get b2LinkPreviewsAll => 'Svi sajtovi';

  @override
  String get w8HiddenSpoiler => 'Poruka sa skrivenim spojlerom';

  @override
  String get w8StarredMessages => 'Poruke sa zvezdicom';

  @override
  String get w8MessageActionsLocalNote =>
      'Zvezdice i brisanje za mene važe samo na ovom uređaju.';

  @override
  String get w8ChatActionsLocalNote =>
      'Arhiviranje i zakačivanje ćaskanja važe samo na ovom uređaju.';

  @override
  String get k2CopiedHistory => 'Kopirana istorija · snimak sa uređaja';

  @override
  String get k2HistoryOnlyTitle => 'Kopirana istorija';

  @override
  String get k2HistoryOnlyNotice =>
      'Kopirano sa vašeg drugog uređaja. Samo za čitanje: ovaj uređaj nije član ovog razgovora, pa se ovde ništa ne može poslati.';

  @override
  String get k2HistoryUntitled => 'Raniji razgovor';

  @override
  String get k2HistoryOtherMember => 'Drugi član';

  @override
  String get k2HistoryAttachment => 'Prilog, nije preuzet na ovom uređaju';

  @override
  String get k2HistoryEmpty =>
      'U ovom razgovoru nije ostala nijedna kopirana poruka.';

  @override
  String get settingsRecoveryKey => 'Ključ za oporavak';

  @override
  String get recoveryUnavailableHere =>
      'Oporavak naloga nije dostupan u ovoj verziji aplikacije.';

  @override
  String get recoveryKeyTitle => 'Ključ za oporavak';

  @override
  String get recoveryKeyIntro =>
      'Ako izgubite sve uređaje, lozinka i ovaj ključ za oporavak vraćaju vaš nalog na novi uređaj. Čuvajte ključ na papiru, na sigurnom mestu. On ne vraća istoriju poruka.';

  @override
  String recoveryKeyStatusSet(String date) {
    return 'Postavljen $date';
  }

  @override
  String get recoveryKeyStatusNotSet => 'Nije postavljen';

  @override
  String get recoveryKeyStatusUnknown => 'Stanje trenutno nije dostupno';

  @override
  String get recoveryKeyStatusOff =>
      'Ovaj server ima isključen oporavak naloga';

  @override
  String get recoveryKeyCreate => 'Napravi ključ za oporavak';

  @override
  String get recoveryKeyReplace => 'Zameni ključ za oporavak';

  @override
  String get recoveryKeyReplaceNote =>
      'Novi ključ odmah zamenjuje stari i otkazuje oporavak koji čeka.';

  @override
  String get recoveryKeyShowTitle => 'Zapišite ključ za oporavak';

  @override
  String get recoveryKeyShowDetail =>
      'Zapišite ova 52 znaka na papir ili ih sačuvajte u menadžeru lozinki. Svako ko ima ovaj ključ i vašu lozinku može da preuzme vaš nalog. Ne pravite snimak ekrana i ne čuvajte ga u razgovoru.';

  @override
  String get recoveryKeyWritten => 'Ključ je na sigurnom';

  @override
  String get recoveryKeyCopy => 'Kopiraj za menadžer lozinki';

  @override
  String get recoveryKeyCopied =>
      'Kopirano. Nalepite ga sada u menadžer lozinki. Aplikacija ga briše iz ostave kada nastavite ili posle otprilike minut i po.';

  @override
  String get recoveryKeyConfirmTitle => 'Unesite ključ za oporavak';

  @override
  String get recoveryKeyConfirmDetail =>
      'Unesite ceo ključ sa papira ili iz menadžera lozinki da biste ga proverili. Crtice i razmaci nisu bitni.';

  @override
  String get recoveryKeyField => 'Ključ za oporavak';

  @override
  String get recoveryKeyRequired => 'Unesite ključ za oporavak.';

  @override
  String get recoveryKeyMismatch =>
      'To nije prikazani ključ. Proverite papir i pokušajte ponovo.';

  @override
  String recoveryKeyGroupWrong(int group) {
    return 'Grupa $group se ne poklapa. Proverite je na svom zapisu.';
  }

  @override
  String recoveryKeyGroupsMatched(int count) {
    return 'Poklapa se $count od 13 grupa.';
  }

  @override
  String get recoveryKeyCheck => 'Proveri moj ključ';

  @override
  String get recoveryKeyCheckOk => 'Ovo je vaš ključ. Ništa još nije sačuvano.';

  @override
  String get recoveryKeyCheckSavedTitle => 'Proveri sačuvani ključ';

  @override
  String get recoveryKeyCheckSavedDetail =>
      'Unesite ključ za oporavak koji ste sačuvali, sa papira ili iz menadžera lozinki. Proverava se na ovom uređaju i nikad se ne šalje. Crtice i razmaci nisu bitni.';

  @override
  String get recoveryKeyCheckSavedCurrent =>
      'Ovo je trenutni ključ za oporavak vašeg naloga. Čuvajte ga na sigurnom, zajedno sa adresom servera.';

  @override
  String get recoveryKeyCheckSavedNotCurrent =>
      'Ovo jeste ključ za oporavak, ali nije trenutni ključ ovog naloga. Možda je to stariji ključ koji je zamenjen, ili ključ drugog naloga. Ako ne možete da nađete trenutni, napravite novi ključ.';

  @override
  String get recoveryKeyCheckSavedUnknown =>
      'Ključ trenutno ne može da se proveri. Pokušajte kasnije.';

  @override
  String get recoveryKeyTooLong =>
      'Ovo je duže od ključa. Proverite da li ima viška znakova.';

  @override
  String get recoveryKeyShowAgain => 'Prikaži ključ ponovo';

  @override
  String get recoveryKeySave => 'Sačuvaj ključ za oporavak';

  @override
  String get recoveryKeySaved => 'Ključ za oporavak je sačuvan.';

  @override
  String get recoveryFollowUpTitle => 'Završite oporavak naloga';

  @override
  String recoveryFollowUpStepOf(int step, int total) {
    return 'Korak $step od $total';
  }

  @override
  String get recoveryFollowUpKeyDetail =>
      'Vaš nalog je vraćen na ovaj uređaj, a vaši drugi uređaji su odjavljeni. Pre nego što se razgovori otvore, zamenite ključ za oporavak, a zatim lozinku: možda ih neko drugi zna.';

  @override
  String get recoveryFollowUpPasswordDetail =>
      'Poslednji korak: izaberite novu lozinku.';

  @override
  String get connectLostAllDevices => 'Izgubili ste sve uređaje?';

  @override
  String get recoveryStartTitle => 'Oporavak naloga';

  @override
  String get recoveryStartDetail =>
      'Koristite ovo samo ako ste izgubili svaki uređaj prijavljen na vaš nalog. Potrebni su vam lozinka i ključ za oporavak. Ako je neki vaš uređaj korišćen u poslednjih 7 dana, ovaj uređaj se pridružuje tek posle 7 dana, a ti uređaji mogu da otkažu oporavak. Istorija poruka se vraća samo iz rezervne kopije vraćene na ovaj uređaj.';

  @override
  String get recoveryStartPointLost =>
      'Koristite ovo samo ako ste izgubili svaki uređaj prijavljen na vaš nalog.';

  @override
  String get recoveryStartPointNeed =>
      'Potrebni su vam lozinka i ključ za oporavak.';

  @override
  String get recoveryStartPointWait =>
      'Ako je neki vaš uređaj korišćen u poslednjih 7 dana, čekate 7 dana, a vaši uređaji mogu da otkažu oporavak.';

  @override
  String get recoveryStartHowItWorks => 'Kako oporavak radi';

  @override
  String get recoveryStartSubmit => 'Započni oporavak';

  @override
  String get recoveryKeyUnreadable =>
      'Taj ključ za oporavak nije ispravan. Proverite da li ima grešaka u kucanju.';

  @override
  String get recoveryKeyNotThisAccount =>
      'To nije ključ za oporavak ovog naloga. Proverite papir i pokušajte ponovo.';

  @override
  String get recoveryKeyConfirmedForList => 'Ključ za oporavak je potvrđen.';

  @override
  String get recoveryRetypeDone => 'Oporavak je dovršen na ovom uređaju.';

  @override
  String get recoveryClaimRefused =>
      'Lozinka ili ključ za oporavak nije ispravan, adresa servera se razlikuje od zapisane, ili ovaj nalog ne može da se oporavi.';

  @override
  String get recoveryBackupOtherAccount =>
      'Rezervna kopija vraćena na ovaj uređaj pripada drugom nalogu ili serveru. Ovde oporavite taj nalog ili prvo resetujte ovaj uređaj.';

  @override
  String get recoverySignedInAlready => 'Ovaj uređaj je već prijavljen.';

  @override
  String get recoveryAlreadyPending => 'Oporavak već čeka na ovom uređaju.';

  @override
  String get recoveryDeviceLinkInProgress =>
      'Na ovom uređaju je u toku povezivanje uređaja, pa oporavak naloga ne može da počne ovde.';

  @override
  String get recoveryWaitingTitle => 'Oporavak čeka';

  @override
  String recoveryWaitingDetail(String date) {
    return 'Ovaj uređaj se pridružuje vašem nalogu posle $date. Aplikacija sama proverava dok je otvorena. Vaši drugi uređaji mogu da otkažu ovaj oporavak.';
  }

  @override
  String recoveryTimeLeft(String time) {
    return 'Preostalo: $time';
  }

  @override
  String get recoveryReadyDetail =>
      'Čekanje je završeno. Proverite sada da biste završili.';

  @override
  String get recoveryCheckNow => 'Proveri sada';

  @override
  String get recoveryAbandon => 'Prekini oporavak';

  @override
  String get recoveryAbandonTitle => 'Prekinuti oporavak na ovom uređaju?';

  @override
  String get recoveryAbandonMessage =>
      'Ovaj uređaj zaboravlja zahtev. Da biste pokušali ponovo, ponovo su vam potrebni lozinka i ključ za oporavak.';

  @override
  String get recoveryRequestEnded =>
      'Ovaj oporavak je otkazan ili je istekao. Otkazuje ga promena lozinke ili ključa za oporavak, ili neki vaš uređaj. Možete da počnete ponovo.';

  @override
  String get recoveryLoginTitle => 'Prijavite se da biste završili';

  @override
  String get recoveryLoginDetail =>
      'Vaš nalog je oporavljen na ovom uređaju, ali odgovor nije stigao. Unesite lozinku da biste završili.';

  @override
  String get recoveryLoginSubmit => 'Prijavi se';

  @override
  String recoveryAccountLabel(String username) {
    return 'Nalog: $username';
  }

  @override
  String recoveryPendingNotice(String device, String date) {
    return 'Neko oporavlja vaš nalog na uređaju „$device“, do $date. Niste vi? Otkažite ili promenite lozinku ili ključ za oporavak.';
  }

  @override
  String get recoveryPendingTitle => 'Pokušaj oporavka naloga';

  @override
  String get recoveryPendingNotMe => 'To nisam ja';

  @override
  String get recoveryPendingCancel => 'Otkaži oporavak';

  @override
  String get recoveryCancelTitle => 'Otkazati ovaj oporavak?';

  @override
  String get recoveryCancelMessage =>
      'Novi uređaj se neće pridružiti vašem nalogu. Ako to niste bili vi, promenite i lozinku.';

  @override
  String get recoveryCancelled => 'Oporavak je otkazan.';

  @override
  String get passwordLeakNotice =>
      'Vaša lozinka je mnogo puta upotrebljena sa pogrešnim ključem za oporavak. Promenite lozinku.';

  @override
  String get passwordLeakDismiss => 'Zatvori';

  @override
  String get apiErrorRecoveryNotConfigured =>
      'Ovaj server nije uključio oporavak naloga.';

  @override
  String get apiErrorRecoveryBackoff =>
      'Previše pokušaja. Sačekajte malo, pa pokušajte ponovo.';

  @override
  String get apiErrorInvalidRecoveryKey =>
      'Server je odbio ovaj ključ za oporavak. Napravite novi.';

  @override
  String get recoveryAlreadyEnded =>
      'Ovaj oporavak je već završen ili ga je zamenio noviji.';

  @override
  String get apiErrorPasswordUnchanged =>
      'Izaberite lozinku koja se razlikuje od trenutne.';

  @override
  String get recoveryKeyServerAddress => 'Uz njega zapišite i adresu servera:';

  @override
  String recoveryKeyOriginMismatch(String current, String origin) {
    return 'Ovaj uređaj koristi $current, ali adresa servera za oporavak je $origin. Oporavak radi samo preko adrese $origin.';
  }

  @override
  String get joinTitle => 'Pridruži se linkom';

  @override
  String get joinLinkLabel => 'Pozivni link';

  @override
  String get joinLinkHint => 'Nalepite link koji ste dobili';

  @override
  String get joinCheck => 'Proveri link';

  @override
  String get joinLinkInvalid => 'Ovo nije pozivni link za ovaj server.';

  @override
  String get joinLinkUnusable => 'Ovaj link više ne radi. Zatražite novi.';

  @override
  String get joinKindGroup => 'Grupa';

  @override
  String get joinKindCommunity => 'Zajednica';

  @override
  String joinInvitedBy(String username) {
    return 'Poziva vas $username';
  }

  @override
  String get joinRequestButton => 'Zatraži pridruživanje';

  @override
  String get joinRequestNote =>
      'Vlasnik ili administrator mora da odobri vaš zahtev. Do tada nemate pristup.';

  @override
  String get joinAlreadyMember => 'Već ste član.';

  @override
  String get joinRequestSent =>
      'Zahtev je poslat. Ostaje u „Vašim zahtevima“ dok neko ne odluči.';

  @override
  String get joinYourRequests => 'Vaši zahtevi';

  @override
  String get joinNoRequests => 'Još nema zahteva.';

  @override
  String get joinStatusPending => 'Čeka odobrenje';

  @override
  String get joinStatusApproved =>
      'Odobreno. Šifrovani pristup sledi kada uređaj nekog člana ažurira grupu.';

  @override
  String get joinStatusRejected => 'Odbijeno';

  @override
  String get joinStatusCancelled => 'Otkazano';

  @override
  String get joinCancelRequest => 'Otkaži zahtev';

  @override
  String get membInviteSection => 'Pozivni linkovi';

  @override
  String get membInviteManage => 'Pozivnice i zahtevi za pridruživanje';

  @override
  String get membInviteCreate => 'Napravi pozivni link';

  @override
  String get membInviteCreateDetail =>
      'Važi 7 dana i za najviše 10 ljudi, a svaku osobu i dalje morate da odobrite.';

  @override
  String get membInviteCreatedNote =>
      'Kopirajte ovaj link sada. Nije sačuvan na serveru i ne može se ponovo prikazati.';

  @override
  String get membInviteCopy => 'Kopiraj link';

  @override
  String get membInviteCopied => 'Link je kopiran.';

  @override
  String get membInviteNone => 'Nema aktivnih linkova.';

  @override
  String membInviteUses(int used, int max, String date) {
    return '$used od $max iskorišćeno · ističe $date';
  }

  @override
  String get membInviteRevoke => 'Opozovi link';

  @override
  String get membInviteTurnOff => 'Isključi';

  @override
  String get membInviteTurnOffTitle => 'Isključiti ovaj link?';

  @override
  String get membInviteTurnOffMessage =>
      'Niko više ne može da se pridruži pomoću njega. Osobe koje su već zatražile zadržavaju svoje zahteve.';

  @override
  String get joinReqSection => 'Zahtevi za pridruživanje';

  @override
  String get joinReqNone => 'Niko ne čeka.';

  @override
  String get settingsInvitesSection => 'Pozivnice u zajednice';

  @override
  String get settingsInvitesSharedOnlyTitle =>
      'Pozivnice u zajednice samo od ljudi sa kojima ste u grupi';

  @override
  String get settingsInvitesSharedOnlyNote =>
      'Pozivnice od svih ostalih biće odbijene.';

  @override
  String get joinInviteFromStranger =>
      'Prihvatate pozivnice u zajednice samo od ljudi sa kojima ste u grupi. Da biste se pridružili, isključite to u Podešavanja › Privatnost i bezbednost › Blokirani nalozi.';

  @override
  String get joinRequestNoticeText => 'Novi zahtev za pridruživanje';

  @override
  String get joinRequestNoticeDismiss => 'Odbaci';

  @override
  String get joinReqPausedNote =>
      'Pozivnice su pauzirane. Zahteve sada možete odbiti, a odobriti ih kada pauza istekne.';

  @override
  String get moderationSectionDepartedTimeouts => 'Utišani nakon odlaska';

  @override
  String get moderationDepartedTimeoutsNote =>
      'Ovo utišavanje se vraća ako se osoba ponovo pridruži.';

  @override
  String get moderationNoDepartedTimeouts => 'Niko ko je otišao nije utišan.';

  @override
  String moderationDepartedTimeoutUntil(String time) {
    return 'Do $time';
  }

  @override
  String moderationLiftTimeout(String username) {
    return 'Ukini utišavanje za $username';
  }

  @override
  String joinReqAskedAt(String date) {
    return 'Zatraženo $date';
  }

  @override
  String joinReqApprove(String username) {
    return 'Odobri $username';
  }

  @override
  String joinReqReject(String username) {
    return 'Odbij $username';
  }

  @override
  String get joinReqDeclineButton => 'Odbij';

  @override
  String get joinReqApproveButton => 'Odobri';

  @override
  String get joinReqRejectedSnack => 'Zahtev je odbijen.';

  @override
  String communityRemoveTitle(String username) {
    return 'Ukloniti $username iz zajednice?';
  }

  @override
  String get communityRemoveMessage =>
      'Član odmah gubi pristup svim kanalima. Poruke koje su već na njegovim uređajima se ne brišu.';

  @override
  String get communityRemoveConfirm => 'Ukloni';

  @override
  String get communityLeaveTitle => 'Napustiti ovu zajednicu?';

  @override
  String get communityLeave => 'Napusti zajednicu';

  @override
  String get communityLeaveDetail =>
      'Napuštate sve kanale odjednom. Ponovo se možete pridružiti novim linkom.';

  @override
  String get communityLeaveConfirm => 'Napusti';

  @override
  String get pollComposerTitle => 'Nova anketa';

  @override
  String get pollQuestionLabel => 'Pitanje';

  @override
  String pollOptionLabel(String number) {
    return 'Opcija $number';
  }

  @override
  String get pollAddOption => 'Dodaj opciju';

  @override
  String get pollRemoveOption => 'Ukloni opciju';

  @override
  String get pollMultipleChoice => 'Dozvoli više odgovora';

  @override
  String get pollSend => 'Pošalji anketu';

  @override
  String get pollInvalidHint => 'Dodajte pitanje i bar dve različite opcije.';

  @override
  String get pollVisibleNotice =>
      'Svi u ovom razgovoru vide ko je za šta glasao.';

  @override
  String pollVoteTotal(String count) {
    return 'Glasova: $count';
  }

  @override
  String get pollChooseOne => 'Izaberite jednu opciju';

  @override
  String get pollChooseSeveral => 'Izaberite jednu ili više opcija';

  @override
  String get pollClose => 'Zatvori anketu';

  @override
  String get pollClosedNotice => 'Ova anketa je zatvorena.';

  @override
  String get voiceNoteRecord => 'Snimi glasovnu poruku';

  @override
  String get voiceNoteStop => 'Zaustavi i priloži';

  @override
  String get voiceNoteDiscard => 'Odbaci snimak';

  @override
  String voiceNoteRecording(String time) {
    return 'Snimanje $time';
  }

  @override
  String get voiceNotePermissionDenied =>
      'Pristup mikrofonu je isključen. Dozvolite ga u podešavanjima sistema da biste snimali.';

  @override
  String get voiceNoteRecordFailed => 'Snimanje nije moglo da počne.';

  @override
  String get voiceNotePlay => 'Pusti';

  @override
  String get voiceNotePause => 'Pauziraj';

  @override
  String voiceNoteSemantics(String size) {
    return 'Glasovna poruka, $size';
  }

  @override
  String get voiceNotePlayFailed => 'Glasovna poruka nije mogla da se pusti.';

  @override
  String get callStartVoice => 'Glasovni poziv';

  @override
  String get callStartVideo => 'Video poziv';

  @override
  String get callUnknownContact => 'Nepoznat kontakt';

  @override
  String get callIncoming => 'Dolazni poziv';

  @override
  String get callIncomingVideo => 'Dolazni video poziv';

  @override
  String get callRinging => 'Pozivam…';

  @override
  String get callConnecting => 'Povezujem…';

  @override
  String get callInProgress => 'Poziv u toku';

  @override
  String get callAccept => 'Prihvati';

  @override
  String get callDecline => 'Odbij';

  @override
  String get callHangUp => 'Prekini';

  @override
  String get callMute => 'Isključi zvuk';

  @override
  String get callUnmute => 'Uključi zvuk';

  @override
  String get callSpeaker => 'Zvučnik';

  @override
  String get callCameraOff => 'Isključi kameru';

  @override
  String get callCameraOn => 'Uključi kameru';

  @override
  String get callDismiss => 'Zatvori';

  @override
  String get callBack => 'Uzvrati poziv';

  @override
  String callNoticeMissed(String name) {
    return 'Propušten poziv: $name';
  }

  @override
  String callNoticeDeclined(String name) {
    return '$name je odbio/la poziv';
  }

  @override
  String callNoticeNoAnswer(String name) {
    return '$name se nije javio/la';
  }

  @override
  String callNoticeBusy(String name) {
    return '$name je zvao/la dok ste bili u drugom pozivu';
  }

  @override
  String get callNoticeFailed =>
      'Poziv nije uspeo da se poveže. Za pozive je potrebna podešena relejna (TURN) usluga servera.';

  @override
  String get roomStart => 'Grupni poziv';

  @override
  String get roomTitle => 'Grupni poziv';

  @override
  String get roomJoining => 'Pridružujem se…';

  @override
  String get roomConnected => 'U pozivu';

  @override
  String get roomEncryptedNote =>
      'Glas i video su šifrovani s kraja na kraj. Server ih prenosi, ali ne može da ih čuje.';

  @override
  String get roomLeave => 'Napusti';

  @override
  String get roomYou => 'Vi';

  @override
  String get roomMute => 'Isključi zvuk';

  @override
  String get roomUnmute => 'Uključi zvuk';

  @override
  String get roomShareScreen => 'Podeli ekran';

  @override
  String get roomStopSharing => 'Zaustavi deljenje';

  @override
  String get roomFailedFull => 'Ovaj poziv je pun.';

  @override
  String get roomFailedUnavailable =>
      'Grupni pozivi nisu podešeni na ovom serveru.';

  @override
  String get roomFailedWelcome =>
      'Bezbedno pridruživanje nije uspelo. Pokušajte ponovo.';

  @override
  String get roomFailedOther => 'Poziv nije mogao da se nastavi.';

  @override
  String get roomFailedCryptor =>
      'Ovaj uređaj ne može da zaštiti medije poziva, pa se nije pridružio.';

  @override
  String roomPeople(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count osoba',
      few: '$count osobe',
      one: '$count osoba',
    );
    return '$_temp0';
  }

  @override
  String get roomCameraOn => 'Uključi kameru';

  @override
  String get roomCameraOff => 'Isključi kameru';

  @override
  String get roomPickSourceTitle => 'Izaberite šta želite da podelite';

  @override
  String get roomSourceScreen => 'Ekran';

  @override
  String get roomSourceWindow => 'Prozor';

  @override
  String get roomSharingYou => 'Delite svoj ekran';

  @override
  String get roomNoticeCamera => 'Kamera nije mogla da se pokrene.';

  @override
  String get roomNoticeScreen => 'Ekran nije mogao da se podeli.';

  @override
  String get roomNoticeNoSource => 'Nema ekrana ni prozora za deljenje.';

  @override
  String get roomNoticeVideoFull =>
      'U ovom pozivu ima previše ljudi za video. Samo glas.';

  @override
  String roomTileScreen(String name) {
    return 'Ekran: $name';
  }

  @override
  String get moderationTitle => 'Moderacija';

  @override
  String get moderationDetail =>
      'Zabrane, utišavanje članova, spori režim, pauziranje pozivnica i dnevnik aktivnosti';

  @override
  String get moderationLoadFailed => 'Nije moguće učitati';

  @override
  String memberModerateTooltip(String username) {
    return 'Moderiraj $username';
  }

  @override
  String get memberBanAction => 'Zabrani…';

  @override
  String get memberTimeoutAction => 'Privremeno utišaj…';

  @override
  String get memberTimeoutLift => 'Ukini utišavanje';

  @override
  String memberTimedOutUntil(String time) {
    return 'Utišan/a do $time';
  }

  @override
  String memberServerTimeoutUntil(String time) {
    return 'Utišan/a do $time (samo na serveru)';
  }

  @override
  String get memberTimeoutApplyToRecord => 'Primenite na zapis';

  @override
  String get memberTimeoutAppliedToRecord => 'Utišavanje je dodato u zapis.';

  @override
  String banTitle(String username) {
    return 'Zabraniti nalog $username?';
  }

  @override
  String get banMessage =>
      'Nalog se uklanja iz zajednice i ne može da se vrati dok se zabrana ne ukine.';

  @override
  String get banConfirm => 'Zabrani';

  @override
  String timeoutTitle(String username) {
    return 'Koliko dugo utišati $username?';
  }

  @override
  String get timeoutDone => 'Utišavanje je postavljeno.';

  @override
  String get moderationSectionInvites => 'Pozivnice';

  @override
  String get moderationInvitesOpen => 'Pozivni linkovi rade normalno.';

  @override
  String moderationInvitesPaused(String time) {
    return 'Pauzirano do $time.';
  }

  @override
  String get moderationPauseInvites => 'Pauziraj pozivnice';

  @override
  String get moderationResumeInvites => 'Ponovo uključi pozivnice';

  @override
  String get moderationSectionSlow => 'Spori režim';

  @override
  String get moderationSlowOff => 'Isključeno';

  @override
  String moderationSlowEvery(String interval) {
    return 'Jedna poruka na svakih $interval';
  }

  @override
  String moderationSlowTitle(String channel) {
    return 'Spori režim u kanalu $channel';
  }

  @override
  String get moderationSectionBans => 'Zabranjeni nalozi';

  @override
  String get moderationNoBans => 'Nema zabranjenih naloga.';

  @override
  String moderationUnban(String username) {
    return 'Ukini zabranu za $username';
  }

  @override
  String get moderationBanEnforced =>
      'Aplikacije članova takođe odbijaju da ponovo dodaju ovaj nalog.';

  @override
  String get moderationBanNotInRecord =>
      'Ovu zabranu sprovodi samo server. Aplikacije članova je još ne proveravaju.';

  @override
  String get moderationBanRecordOnly =>
      'Aplikacije članova odbijaju da ponovo dodaju ovaj nalog. Server ga više ne zabranjuje.';

  @override
  String moderationBanApply(String username) {
    return 'Neka aplikacije članova sprovode zabranu za $username';
  }

  @override
  String get moderationSectionLog => 'Dnevnik aktivnosti';

  @override
  String get moderationNoEvents => 'Još ništa.';

  @override
  String moderationLogKick(String actor, String target) {
    return '$actor je uklonio/la $target';
  }

  @override
  String moderationLogBan(String actor, String target) {
    return '$actor je zabranio/la nalog $target';
  }

  @override
  String moderationLogUnban(String actor, String target) {
    return '$actor je ukinuo/la zabranu za $target';
  }

  @override
  String moderationLogTimeout(String actor, String target) {
    return '$actor je utišao/la $target';
  }

  @override
  String moderationLogTimeoutCleared(String actor, String target) {
    return '$actor je ukinuo/la utišavanje za $target';
  }

  @override
  String moderationLogSlowMode(String actor) {
    return '$actor je promenio/la spori režim';
  }

  @override
  String moderationLogInvitesPaused(String actor) {
    return '$actor je pauzirao/la pozivnice';
  }

  @override
  String moderationLogInvitesResumed(String actor) {
    return '$actor je ponovo uključio/la pozivnice';
  }

  @override
  String get c6ReportMessage => 'Prijavi poruku';

  @override
  String get c6ReportTitle => 'Prijavi ovu poruku';

  @override
  String get c6ReportIntro =>
      'Ovim se šalje ova jedna poruka i razlog koji izaberete, sa onim što je potrebno da se proveri, ljudima koji ovde obrađuju prijave. Zapečaćena je, pa je sam server ne može pročitati. Ništa drugo iz ćaskanja se ne šalje.';

  @override
  String get c6ReportPreviewLabel => 'Ova poruka će biti poslata';

  @override
  String get c6ReportPreviewNoText =>
      'Poruka bez teksta, na primer prilog. Šalju se njeni podaci, uključujući ključ kojim se datoteka otvara, ali ne i sama datoteka.';

  @override
  String get c6ReportReasonLabel => 'Zašto prijavljujete ovu poruku?';

  @override
  String get c6ReportReasonNote =>
      'Razlog vide samo oni koji dobiju prijavu. Zapečaćen je zajedno sa porukom.';

  @override
  String get c6ReportReasonSpam => 'Neželjene poruke ili prevara';

  @override
  String get c6ReportReasonHarassment => 'Uznemiravanje ili maltretiranje';

  @override
  String get c6ReportReasonHate => 'Govor mržnje';

  @override
  String get c6ReportReasonViolence => 'Pretnje ili nasilje';

  @override
  String get c6ReportReasonSexual => 'Seksualni sadržaj';

  @override
  String get c6ReportReasonChildSafety => 'Ugrožava dete';

  @override
  String get c6ReportReasonSelfHarm => 'Samopovređivanje ili samoubistvo';

  @override
  String get c6ReportReasonPrivateInfo => 'Deli nečije privatne podatke';

  @override
  String get c6ReportReasonOther => 'Nešto drugo';

  @override
  String get c6ReportSend => 'Pošalji prijavu';

  @override
  String get c6ReportSent => 'Prijava je poslata.';

  @override
  String c6ReportRecipientCount(int count) {
    return 'Vlasnika servera koji dobijaju kopiju: $count';
  }

  @override
  String get c6ReportPinTitle => 'Proverite ključeve vlasnika';

  @override
  String get c6ReportPinBody =>
      'Zamolite svakog vlasnika da vam pročita kod iz Podešavanja, Prijave, na svom uređaju. Ako se poklapa, verujte mu. Ako se ne poklapa, ne šaljite prijavu.';

  @override
  String c6ReportOwnerKey(String owner, String fingerprint) {
    return 'Vlasnik $owner: $fingerprint';
  }

  @override
  String get c6ReportKeyChanged =>
      'Ključ ovog vlasnika se promenio otkad ste mu poslednji put verovali. Pitajte ga da li ga je promenio.';

  @override
  String get c6ReportKeyMissing =>
      'Vlasnik kome ste ranije verovali sada ne dobija kopiju. Moguće je da je server zadržava.';

  @override
  String get c6ReportTrust => 'Verujem, nastavi';

  @override
  String get c6ReportCommunityUnavailable =>
      'Ova zajednica nema proverene uloge, pa aplikacija ne zna ko su njeni moderatori.';

  @override
  String get c6ReportModeratorKeysPending =>
      'Ključ nijednog moderatora još nije stigao na ovaj uređaj. Ključevi stižu preko zajednice. Pokušajte ponovo kasnije.';

  @override
  String c6ReportModeratorCount(int count) {
    return 'Moderatora koji dobijaju kopiju: $count';
  }

  @override
  String c6ReportModeratorsUnconfirmed(int count) {
    return 'Moderatora čiji ključ još nije stigao na ovaj uređaj i koji ne dobijaju kopiju: $count';
  }

  @override
  String get c6ReportNoOwnerKey =>
      'Nijedan vlasnik servera još ne može da prima prijave. Zamolite vlasnika da podesi ključ za prijave.';

  @override
  String get c6ReportNotReportable =>
      'Ova poruka se ne može prijaviti. Primljena je pre uvođenja prijava, poslata je bez dokaza ili je obrisana.';

  @override
  String get c6ReportKeysNotPinned =>
      'Jedan ključ vlasnika još nije proveren. Ponovo otvorite prijavu i proverite ga.';

  @override
  String get c6ReportAlready => 'Već ste prijavili ovu poruku.';

  @override
  String get c6ReportUnavailable =>
      'Prijavljivanje nije dostupno u ovoj verziji.';

  @override
  String get c6ReportsTitle => 'Prijave';

  @override
  String get c6ReportsSettingsDetail =>
      'Poruke koje su vam ljudi prijavili kao vlasniku servera';

  @override
  String get c6ReportsKeySection => 'Ključ za prijave';

  @override
  String get c6ReportsKeyNone =>
      'Ovaj uređaj nema ključ za prijave. Bez njega vam niko ne može slati prijave.';

  @override
  String get c6ReportsKeyActive =>
      'Ovaj uređaj drži vaš ključ za prijave. Pročitajte njegov kod ljudima koji traže da ga provere.';

  @override
  String c6ReportsKeyCode(String fingerprint) {
    return 'Kod: $fingerprint';
  }

  @override
  String get c6ReportsKeyCreate => 'Napravi ključ za prijave';

  @override
  String get c6ReportsKeyCreateTitle => 'Napraviti novi ključ za prijave ovde?';

  @override
  String get c6ReportsKeyCreateBody =>
      'Ako već imate ključ za prijave na drugom uređaju, ovaj ga zamenjuje. Prijave već poslate na stari ključ otvaraju se samo na uređaju koji još drži taj ključ, a na ovom su izgubljene. Ljudi moraju da veruju vašem novom ključu pre sledeće prijave.';

  @override
  String get c6ReportsKeyReplace => 'Zameni ključ';

  @override
  String get c6ReportsKeyPublish => 'Objavi ključ ponovo';

  @override
  String get c6ReportsKeyReady => 'Ključ za prijave je objavljen.';

  @override
  String get c6ReportsKeyChangedMeanwhile =>
      'Drugi uređaj je promenio vaš ključ za prijave dok ste odlučivali. Ovde ništa nije promenjeno. Proverite ključ ispod i izaberite ponovo.';

  @override
  String get c6ReportsEmpty => 'Nema prijava';

  @override
  String get c6ReportsEmptyDetail =>
      'Prijave se čuvaju dok ih ne odbacite, a najduže 90 dana.';

  @override
  String get c6ReportsCommunity => 'Prijave zajednice';

  @override
  String get c6ReportsCommunityUnavailable =>
      'Prijave u zajednici idu njenim moderatorima. Moderator ih otvara iz zajednice.';

  @override
  String c6ReportsFiled(String when) {
    return 'Prijavljeno $when';
  }

  @override
  String c6ReportsFiledBy(String reporter, String when) {
    return 'Prijavilac: $reporter, $when';
  }

  @override
  String c6ReportsWhere(String place) {
    return 'U: $place';
  }

  @override
  String get c6ReportsLocked => 'Ne može da se otvori';

  @override
  String get c6ReportsLockedNoSeed =>
      'Ovaj uređaj nema ključ za prijave, pa ne može da otvori ovu prijavu. Otvorite je na uređaju koji je napravio vaš ključ.';

  @override
  String get c6ReportsLockedOtherKey =>
      'Poslato na stariji ključ za prijave koji ovaj uređaj ne drži.';

  @override
  String get c6ReportsLockedDamaged =>
      'Ova prijava je oštećena ili nije bila namenjena vama.';

  @override
  String get c6ReportsMessageLabel => 'Prijavljena poruka';

  @override
  String get c6ReportsNoText =>
      'Nije tekstualna poruka. Njeni podaci, uključujući ključ kojim se datoteka otvara, nalaze se u prijavi, ali ne i sama datoteka.';

  @override
  String c6ReportsReporter(String account) {
    return 'Prijavilac: $account';
  }

  @override
  String c6ReportsReason(String reason) {
    return 'Razlog koji je naveo prijavilac: $reason';
  }

  @override
  String c6ReportsRowReason(String reason) {
    return 'Razlog prijavioca: $reason';
  }

  @override
  String get c6ReportsReasonNone =>
      'Razlog nije naveden. Prijave iz starijih verzija aplikacije ga nemaju.';

  @override
  String get c6ReportsReasonNotChecked =>
      'Provera obuhvata samo poruku, ne i razlog.';

  @override
  String c6ReportsSender(String account) {
    return 'Pošiljalac: $account';
  }

  @override
  String get c6ReportsCheck => 'Proveri prema zapisima servera';

  @override
  String get c6ReportsChecking => 'Proveravam…';

  @override
  String get c6ReportsCheckNote =>
      'Proverom server saznaje o kojoj se poruci radi u ovoj prijavi.';

  @override
  String get c6ReportsWhyNotCertain => 'Zašto nije sigurno?';

  @override
  String get c6ReportsWhyNotCertainCommon =>
      'Čak i poklapanje pokazuje samo da se zapis servera slaže da je ovaj nalog poslao tačno ovu poruku u ovom razgovoru. Ne pokazuje šta je bilo pre ili posle nje, ni šta je njome mišljeno, i pouzdano je samo koliko i taj zapis.';

  @override
  String get c6ReportsCopyText => 'Kopiraj tekst poruke';

  @override
  String get c6ReportsCopied => 'Tekst poruke je kopiran.';

  @override
  String get c6ReportsNothingBacksUp =>
      'Ovde ništa ne potvrđuje ovu prijavu. Možete da je odbacite.';

  @override
  String get c6VerdictVerified => 'Poklapa se sa zapisom servera';

  @override
  String get c6VerdictVerifiedDetail =>
      'Server je zabeležio baš ovu poruku ovog pošiljaoca u ovom razgovoru. To je pouzdano samo koliko i sopstveni zapis servera.';

  @override
  String get c6VerdictMismatch => 'Ne poklapa se';

  @override
  String get c6VerdictMismatchDetail =>
      'Zapis servera se ne slaže sa ovom prijavom. Smatrajte je nedokazanom ili lažnom.';

  @override
  String get c6VerdictGone => 'Ne može da se proveri';

  @override
  String get c6VerdictGoneDetail =>
      'Server više nema ovu poruku, pa nema šta da se uporedi.';

  @override
  String get c6VerdictUnfranked => 'Ne može da se dokaže';

  @override
  String get c6VerdictUnfrankedDetail =>
      'Ovu poruku je poslala aplikacija koja ne dodaje dokaz.';

  @override
  String get c6ReportsDismiss => 'Odbaci prijavu';

  @override
  String get c6ReportsDismissTitle => 'Odbaciti ovu prijavu?';

  @override
  String get c6ReportsDismissBody =>
      'Ovo zauvek uklanja vašu kopiju. Ostali vlasnici zadržavaju svoje.';

  @override
  String get c6ReportsDismissed => 'Prijava je odbačena.';

  @override
  String get c6ReportsKeyElsewhere =>
      'Vaš ključ za prijave je na drugom uređaju. Prijave za njega se otvaraju tamo, ne ovde.';

  @override
  String get c6ReportsKeyReplacedElsewhere =>
      'Drugi uređaj je zamenio vaš ključ za prijave. Nove prijave idu na ključ ispod; ovaj uređaj otvara samo prijave poslate na njegov stariji ključ.';

  @override
  String get c6ReportsKeyUnpublished =>
      'Ovaj uređaj drži ključ za prijave koji još nije objavljen. Objavite ga da bi vam ljudi mogli slati prijave.';

  @override
  String get c6SignOutSeedWarning =>
      'Ovaj uređaj drži vaš ključ za prijave. Odjavom se on briše, a prijave već poslate na njega više se ne mogu otvoriti. Prvo obradite svoje prijave.';

  @override
  String get autoBackupTitle => 'Automatske rezervne kopije';

  @override
  String get autoBackupIntro =>
      'Svakog dana ovaj uređaj pravi rezervnu kopiju vaših razgovora, zaključanu vašim ključem za oporavak. Samo taj ključ je otvara; server ne može. Nova kopija zamenjuje staru. Nestajuće poruke se nikada ne kopiraju.';

  @override
  String get autoBackupIntroPhone =>
      'Ovaj telefon pravi rezervnu kopiju vaših razgovora kada otvorite aplikaciju, najviše jednom dnevno, zaključanu vašim ključem za oporavak. Samo taj ključ je otvara; server ne može. Nova kopija zamenjuje staru. Nestajuće poruke se nikada ne kopiraju.';

  @override
  String autoBackupLast(String date) {
    return 'Poslednja kopija $date';
  }

  @override
  String get autoBackupPending => 'Prva kopija još nije napravljena';

  @override
  String get autoBackupServerOff =>
      'Ovaj server ima isključene rezervne kopije';

  @override
  String get autoBackupNoKey =>
      'Sačuvajte ključ za oporavak da biste uključili rezervne kopije';

  @override
  String get autoBackupNeedsKeyHere =>
      'Unesite ključ za oporavak da biste uključili rezervne kopije ovde';

  @override
  String get autoBackupKeyChanged =>
      'Vaš ključ za oporavak je promenjen. Unesite novi ključ da bi se kopije nastavile ovde.';

  @override
  String get autoBackupErrorNetwork =>
      'Poslednja kopija nije stigla do servera. Pokušaće ponovo.';

  @override
  String get autoBackupErrorSpace =>
      'Prostor za kopije je pun. Poslednja dobra kopija se čuva.';

  @override
  String get autoBackupErrorTooLarge =>
      'Vaša istorija je prevelika za kopiju. Poslednja dobra kopija se čuva.';

  @override
  String get autoBackupErrorFailed =>
      'Poslednja kopija nije uspela. Pokušaće ponovo.';

  @override
  String get autoBackupStale => 'Nema kopije više od nedelju dana.';

  @override
  String get autoBackupPhoneNote =>
      'Ovaj telefon pravi kopiju kada otvorite aplikaciju.';

  @override
  String get autoBackupNow => 'Napravi kopiju sada';

  @override
  String get autoBackupRunning => 'Pravi se kopija…';

  @override
  String get autoBackupTypeKey => 'Unesite ključ za oporavak';

  @override
  String get autoBackupKeySubmit => 'Uključi rezervne kopije';

  @override
  String get autoBackupKeyWrong => 'To nije ključ za oporavak ovog naloga.';

  @override
  String get autoBackupKeyOn => 'Rezervne kopije su uključene na ovom uređaju.';

  @override
  String get autoBackupPromptMessage =>
      'Sačuvajte ključ za oporavak. Uključuje automatske rezervne kopije i vraća vaš nalog ako izgubite sve uređaje.';

  @override
  String get autoBackupPromptSave => 'Sačuvaj ključ';

  @override
  String get autoBackupPromptLater => 'Ne sada';

  @override
  String get channelPrivate => 'Privatni kanal';

  @override
  String get channelPrivateDisclosure =>
      'Samo izabrani članovi vide ovaj kanal. Server vidi ko je u njemu.';

  @override
  String get channelOpenDisclosure => 'Svaki član zajednice vidi ovaj kanal.';

  @override
  String get channelCreateFailed => 'Kanal nije napravljen. Pokušajte ponovo.';

  @override
  String get channelMembersFailed =>
      'Kanal je napravljen. Neki članovi nisu dodati. Pokušajte ponovo da dodate samo te članove.';

  @override
  String channelMembersSkipped(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$countString članova nije dodato jer su u previše razgovora. Dodajte ih kasnije sa spiska članova kanala.',
      few:
          '$countString člana nisu dodata jer su u previše razgovora. Dodajte ih kasnije sa spiska članova kanala.',
      one:
          '$countString član nije dodat jer je u previše razgovora. Dodajte ga kasnije sa spiska članova kanala.',
    );
    return '$_temp0';
  }

  @override
  String get channelAdminOnly =>
      'Samo vlasnici i administratori mogu da prave kanale.';

  @override
  String get k1ConfirmTitle => 'Proverite ključ za oporavak';

  @override
  String get k1ConfirmDetail =>
      'Unesite ga još jednom da budete sigurni da ga imate. Nikad ne napušta ovaj uređaj.';

  @override
  String get k1ConfirmOk => 'To je vaš ključ za oporavak.';

  @override
  String get k1ConfirmMismatch =>
      'Ne poklapa se. Ako ste izgubili ključ, napravite novi u podešavanjima ključa za oporavak.';

  @override
  String get k1SecondCopyChoose => 'Čuvaj drugu kopiju u fascikli';

  @override
  String k1SecondCopyFolder(String folder) {
    return 'Druga kopija: $folder';
  }

  @override
  String get k1SecondCopyDetail =>
      'Ista zaključana kopija, sačuvana gde izaberete. Otvara je samo ključ za oporavak.';

  @override
  String get k1SecondCopyFailed =>
      'Poslednje kopiranje u ovu fasciklu nije uspelo. Proverite fasciklu.';

  @override
  String get k1SecondCopyOff => 'Zaustavi drugu kopiju';

  @override
  String get k1SecondCopyUnavailable =>
      'Ovaj uređaj ne može da čuva drugu kopiju. Kopija ostaje na serveru.';

  @override
  String get k1SecondCopyChosenFolder =>
      'Druga kopija: fascikla koju ste izabrali';

  @override
  String get k1SecondCopyPickFailed =>
      'Ta fascikla ne može da se koristi. Izaberite drugu.';

  @override
  String get k1SecondCopySave => 'Sačuvaj kopiju';

  @override
  String get k1SecondCopySaveDetail =>
      'Čuva najnoviju kopiju sa ovog telefona gde izaberete. Otvara je samo ključ za oporavak. Sačuvajte je ponovo s vremena na vreme: ova kopija se ne ažurira sama.';

  @override
  String k1SecondCopySavedAt(String date) {
    return 'Kopija sačuvana $date';
  }

  @override
  String get k1SecondCopyNoneYet =>
      'Sa ovog telefona još nema kopije. Napravite kopiju sada, pa je onda sačuvajte.';

  @override
  String get k1SecondCopySaveFailed =>
      'Kopija nije sačuvana. Pokušajte ponovo.';

  @override
  String get recoveryFollowUpRestoreDetail =>
      'Pre nego što zamenite ključ za oporavak, možete vratiti istoriju iz kopija koje su napravili vaši izgubljeni uređaji. One se otvaraju vašim starim ključem, koji za njih prestaje da važi kad ga zamenite.';

  @override
  String get recoveryFollowUpRestoreSkip => 'Preskoči';

  @override
  String get recoveryFollowUpRestoreSkipWarning =>
      'Ako preskočite, starije kopije postaju neupotrebljive čim zamenite ključ za oporavak. Preskočiti ipak?';

  @override
  String get k1RestoreOpen => 'Vrati iz rezervne kopije';

  @override
  String get k1RestoreTitle => 'Vraćanje iz rezervne kopije';

  @override
  String get k1RestoreIntro =>
      'Izaberite kopiju koju je napravio neki drugi vaš uređaj i unesite ključ za oporavak. Istorija se spaja sa ovom; poruke koje već postoje ostaju.';

  @override
  String get k1RestoreLoading => 'Traženje rezervnih kopija…';

  @override
  String get k1RestoreEmpty => 'Nije pronađena kopija sa drugog uređaja.';

  @override
  String get k1RestoreLegacyRefused =>
      'Kopije u starom formatu (napravljene pre automatskih kopija) više se ne mogu vratiti. Nisu menjane, ali ih aplikacija ne otvara.';

  @override
  String get k1RestoreLoadFailed => 'Spisak rezervnih kopija nije učitan.';

  @override
  String k1RestoreEntry(String device, String date) {
    return '$device · $date';
  }

  @override
  String k1RestoreEntryPrevious(String device, String date) {
    return '$device · $date (prethodna kopija)';
  }

  @override
  String get k1RestoreOlderCopy => 'Starija kopija';

  @override
  String get k1RestoreDeviceUnnamed => 'Uređaj';

  @override
  String get k1RestoreDeviceRevoked =>
      'Ovaj uređaj je uklonjen sa vašeg naloga.';

  @override
  String get k1RestoreDone => 'Istorija je vraćena.';

  @override
  String get k1RestoreWrongKey =>
      'To nije ispravan ključ za oporavak ovog naloga.';

  @override
  String get k1RestoreOtherKey =>
      'Ova kopija je zaključana drugim ključem za oporavak.';

  @override
  String get k1RestoreCorrupt =>
      'Kopija se ne može otvoriti. Možda je oštećena.';

  @override
  String get k1RestoreNetwork => 'Server nije dostupan. Ništa nije promenjeno.';

  @override
  String get k1RestoreUnavailable => 'Ovaj uređaj ne može da vrati kopiju.';

  @override
  String get connectSignInPasskey => 'Prijava pristupnim ključem';

  @override
  String get passkeySignInFailed =>
      'Prijava pristupnim ključem nije uspela. Pokušajte ponovo ili koristite lozinku.';

  @override
  String get passkeyUnavailable =>
      'Pristupni ključevi nisu dostupni na ovom uređaju ili nisu podešeni za ovaj server.';

  @override
  String get passkeyPinRefused =>
      'Server je zatražio pristupni ključ za drugu adresu, pa ga je aplikacija odbila.';

  @override
  String get apiErrorPasskeyLimit =>
      'Dostigli ste granicu broja pristupnih ključeva. Prvo uklonite jedan.';

  @override
  String get apiErrorPasskeyExists => 'Ovaj pristupni ključ je već dodat.';

  @override
  String get apiErrorInvalidPasskey =>
      'Server nije mogao da proveri taj pristupni ključ.';

  @override
  String get apiErrorPasskeysOff => 'Ovaj server ne nudi pristupne ključeve.';

  @override
  String get settingsPasskeys => 'Pristupni ključevi';

  @override
  String get settingsPasskeysDetail =>
      'Prijava zaključavanjem ekrana umesto lozinke';

  @override
  String get passkeysIntro =>
      'Pristupni ključ vas prijavljuje na ovom uređaju umesto lozinke. Za promene podešavanja i dalje se traži lozinka. Usluga koja čuva vaš pristupni ključ, na primer Google ili Apple, saznaje adresu ovog servera.';

  @override
  String get passkeysNotOffered =>
      'Pristupni ključevi nisu dostupni za ovaj server na ovom uređaju.';

  @override
  String get passkeysEmpty => 'Još nema pristupnih ključeva.';

  @override
  String get passkeysAdd => 'Dodaj pristupni ključ';

  @override
  String get passkeysAdded => 'Pristupni ključ je dodat.';

  @override
  String passkeyCreated(String date) {
    return 'Dodat $date';
  }

  @override
  String passkeyLastUsed(String date) {
    return 'Poslednja upotreba $date';
  }

  @override
  String get passkeyBackedUp => 'Rezervna kopija postoji';

  @override
  String get passkeyRename => 'Preimenuj';

  @override
  String get passkeyRemove => 'Ukloni';

  @override
  String get passkeyNameLabel => 'Naziv';

  @override
  String get passkeyRemoveTitle => 'Ukloniti ovaj pristupni ključ?';

  @override
  String passkeyRemoveBody(String name) {
    return '„$name“ se više neće prijavljivati na ovaj nalog. Možete ga ponovo dodati kasnije.';
  }

  @override
  String get passkeyRemoved => 'Pristupni ključ je uklonjen.';

  @override
  String get passkeyNoticeAdded =>
      'Pristupni ključ je dodat vašem nalogu. Niste vi? Promenite lozinku.';

  @override
  String get passkeyNoticeRemoved =>
      'Pristupni ključ je uklonjen sa vašeg naloga.';

  @override
  String get passkeyNoticeDismiss => 'Odbaci';

  @override
  String get passkeyNamePrefix => 'Pristupni ključ';

  @override
  String get settingsAccounts => 'Nalozi';

  @override
  String get settingsAccountsDetail =>
      'Prebacivanje između naloga na ovom uređaju';

  @override
  String get accountsTitle => 'Nalozi';

  @override
  String get accountsIntro =>
      'U jednom trenutku otvoren je samo jedan nalog. Ostali su pauzirani: za njih ne stižu poruke ni obaveštenja dok se na njih ne prebacite.';

  @override
  String get accountsOpenNow => 'Otvoren';

  @override
  String get accountsPending => 'Još nije prijavljen';

  @override
  String get accountsRemoving => 'Uklanjanje…';

  @override
  String get accountsNewAccount => 'Novi nalog';

  @override
  String get accountsAdd => 'Dodaj nalog';

  @override
  String accountsFull(String count) {
    return 'Ovaj uređaj drži $count naloga, najviše što može. Uklonite jedan da biste dodali drugi.';
  }

  @override
  String get accountsSameServer =>
      'Ovaj server može da zaključi da su ovi nalozi na istom uređaju.';

  @override
  String get accountsSwitching => 'Prebacivanje…';

  @override
  String accountsSwitchTo(String name) {
    return 'Prebaci na $name';
  }

  @override
  String get accountsRemove => 'Ukloni sa ovog uređaja';

  @override
  String accountsRemoveTitle(String name) {
    return 'Ukloniti $name sa ovog uređaja?';
  }

  @override
  String get accountsRemoveBody =>
      'Nalog se odjavljuje, a njegove poruke i ključevi brišu sa ovog uređaja. Nalog ostaje na svom serveru. Ako više nećete koristiti ovaj uređaj, uklonite ga sa liste uređaja naloga na drugom uređaju.';

  @override
  String get accountsPushFailTitle => 'Ipak prebaciti?';

  @override
  String accountsPushFailBody(String name) {
    return 'Obaveštenja za $name nisu mogla da se isključe. Možda ćete dobijati obaveštenja za ovaj nalog dok ga ponovo ne otvorite.';
  }

  @override
  String get accountsSwitchAnyway => 'Ipak prebaci';

  @override
  String get accountsErrorOpen =>
      'Taj nalog nije mogao da se otvori. Prethodni nalog je ponovo otvoren.';

  @override
  String get accountsErrorRegistry => 'Spisak naloga nije mogao da se sačuva.';

  @override
  String get accountsErrorRemove =>
      'Nalog nije mogao da se ukloni. Pokušajte ponovo.';

  @override
  String get accountsDuplicate =>
      'Ovaj uređaj već ima taj nalog, pa je dodatna prijava uklonjena. Uklonite suvišni unos ovog uređaja sa liste uređaja naloga.';

  @override
  String get accountsBack => 'Nazad na moje naloge';

  @override
  String get settingsSectionUpdates => 'Ažuriranja';

  @override
  String get settingsAutoUpdateCheck => 'Automatski proveravaj ažuriranja';

  @override
  String get settingsAutoUpdateCheckDetail =>
      'Proveravaj nove verzije pri pokretanju';

  @override
  String get settingsCheckForUpdates => 'Proveri ažuriranja';

  @override
  String get settingsCheckingForUpdates => 'Provera ažuriranja…';

  @override
  String get settingsUpdateUpToDate => 'Veritra je ažurirana';

  @override
  String settingsUpdateAvailable(String version) {
    return 'Verzija $version je dostupna';
  }

  @override
  String get settingsUpdateError => 'Provera ažuriranja nije uspela';

  @override
  String get settingsUpdateDisabled =>
      'Automatska provera ažuriranja je isključena';

  @override
  String get settingsUpdateUnavailable =>
      'Provera ažuriranja nije dostupna u ovoj verziji';

  @override
  String get settingsUpdateDownload => 'Preuzmite ažuriranje';

  @override
  String get settingsUpdateDownloading => 'Preuzimanje ažuriranja…';

  @override
  String get settingsUpdateDownloadFailed =>
      'Ažuriranje nije moglo da se preuzme ili proveri';

  @override
  String get settingsUpdateRestart => 'Ponovo pokrenite radi ažuriranja';

  @override
  String settingsUpdateReady(String version) {
    return 'Verzija $version je spremna';
  }

  @override
  String get settingsScreenGuard => 'Zaštita ekrana';

  @override
  String get settingsScreenGuardDetail =>
      'Blokira snimke ekrana i čitanje ekrana od strane AI asistenata u ćaskanjima.';

  @override
  String get communityInfoTitle => 'Kategorije i ikonica';

  @override
  String get communityIconChoose => 'Izaberi ikonicu';

  @override
  String get communityIconRemove => 'Ukloni ikonicu';

  @override
  String get communityCategories => 'Kategorije';

  @override
  String get communityCategoryNew => 'Nova kategorija';

  @override
  String get communityCategoryName => 'Naziv kategorije';

  @override
  String get communityCategoryRename => 'Preimenuj kategoriju';

  @override
  String get communityCategoryDelete => 'Izbriši kategoriju';

  @override
  String get communityCategoryDeleteConfirm =>
      'Izbrisati ovu kategoriju? Njeni kanali ostaju i prikazuju se bez kategorije.';

  @override
  String get communityCategoryPlaceholder => 'Kategorija';

  @override
  String get communityCategoryNone => 'Bez kategorije';

  @override
  String get communityChannelPlaces => 'Gde su kanali';

  @override
  String get communityInfoSaveFailed =>
      'Čuvanje nije uspelo. Pokušajte ponovo.';

  @override
  String get communityInfoOpen => 'Kategorije i ikonica';

  @override
  String get rolesTitle => 'Uloge';

  @override
  String get rolesDetail => 'Proverava aplikacija svakog člana, a ne server.';

  @override
  String get rolesNoRecord =>
      'Ova grupa je napravljena pre proverenih uloga, pa su prikazane uloge one koje kaže server.';

  @override
  String get rolesUnavailable =>
      'Uloge trenutno ne mogu da se pročitaju na ovom uređaju.';

  @override
  String rolesYou(String name) {
    return '$name (vi)';
  }

  @override
  String get rolesElector => 'Glasa za novog vlasnika';

  @override
  String get rolesMakeAdmin => 'Postavi za administratora';

  @override
  String get rolesMakeModerator => 'Postavi za moderatora';

  @override
  String get rolesMakeMember => 'Postavi za člana';

  @override
  String get rolesStepDown => 'Odstupi';

  @override
  String rolesChangeTitle(String name) {
    return 'Promeniti ulogu: $name?';
  }

  @override
  String rolesChangeMessage(String name, String role) {
    return '$name postaje $role. Svi u grupi vide promenu.';
  }

  @override
  String get rolesChangeConfirm => 'Promeni ulogu';

  @override
  String get rolesStepDownTitle => 'Odustati od uloge?';

  @override
  String get rolesStepDownMessage =>
      'Postajete član. Samo neko sa višom ulogom može da vam vrati ulogu.';

  @override
  String get rolesElectorOn => 'Dozvoli glasanje za novog vlasnika';

  @override
  String get rolesElectorOff => 'Zabrani glasanje za novog vlasnika';

  @override
  String get rolesTransfer => 'Predaj vlasništvo';

  @override
  String rolesTransferConfirm(String name) {
    return 'Predati ovu grupu korisniku $name? Postajete administrator.';
  }

  @override
  String get rolesOwnership => 'Vlasništvo';

  @override
  String rolesElectionOpen(String votes, String total) {
    return 'Izbor vlasnika je u toku. Glasova: $votes od $total.';
  }

  @override
  String get rolesElectionNone =>
      'Ako vlasnik nije tu duže od 30 dana, administratori mogu da izaberu novog.';

  @override
  String get rolesStartElection => 'Pokreni izbor vlasnika';

  @override
  String rolesVoteFor(String name) {
    return 'Glasaj za: $name';
  }

  @override
  String get rolesCloseElection => 'Završi izbor';

  @override
  String get rolesOwnerCancelNote =>
      'Vi ste vlasnik: vaša aplikacija sama završava ovaj izbor.';

  @override
  String get rolesEarlyWin =>
      'Ova predaja je došla ranije nego što ovaj uređaj dozvoljava: 30 dana bez vlasnika i 7 dana otvorenog izbora, oba po njegovom satu. Pitajte ostale članove da li je to bilo očekivano.';

  @override
  String get rolesElectorHint =>
      'Administratori bez oznake za glasanje ne mogu da izaberu novog vlasnika ako vas nema. Dajte je administratorima kojima verujete.';

  @override
  String get rolesOnlyAdminsPost => 'Samo administratori objavljuju';

  @override
  String get rolesRulesSection => 'Pravila grupe';

  @override
  String get rolesPinsAdminsOnly => 'Samo administratori mogu da zakače poruke';

  @override
  String get rolesPinsAdminsOnlyDetail =>
      'Kada je uključeno, samo vlasnik i administratori mogu da zakače ili otkače poruku. Aplikacija svakog člana zanemaruje kačenja svih ostalih.';

  @override
  String get rolesChannelInfoRestricted =>
      'Samo moderatori i administratori mogu da menjaju nazive kanala';

  @override
  String get rolesChannelInfoRestrictedDetail =>
      'Kada je uključeno, samo vlasnik, administratori i moderatori mogu da menjaju nazive i teme kanala. Aplikacija svakog člana zanemaruje izmene svih ostalih.';

  @override
  String get rolesRulesAdminsOnly =>
      'Samo vlasnik i administratori mogu da menjaju ova pravila.';

  @override
  String get channelHistoryTitle => 'Istorija za nove članove';

  @override
  String get channelHistoryFullLabel =>
      'Ljudi koji se pridruže kasnije mogu da čitaju ranije objave';

  @override
  String get channelHistoryOnConfirm =>
      'Nove objave će moći da čitaju i ljudi koji se pridruže kasnije.';

  @override
  String get channelHistoryOnEarlier =>
      'Objave napravljene pre nego što ovo uključite ostaju skrivene od njih.';

  @override
  String get channelHistoryOffConfirm =>
      'Ljudi koji se pridruže kasnije neće videti ranije objave.';

  @override
  String get channelHistoryOffKept =>
      'Članovi koji već imaju ranije objave zadržavaju ih.';

  @override
  String get channelHistoryOffAgain =>
      'Ako ga kasnije ponovo uključite, novi članovi će videti samo objave napravljene posle toga.';

  @override
  String get channelHistoryProofConfirm =>
      'Objave su potpisane, pa se može dokazati ko je napisao objavu. Svako ko dobije istoriju ovog kanala, na primer kopiju sa servera zajedno sa ključem sa uređaja jednog člana, može da pokaže ko je napisao svaku objavu. Autori ne mogu da poreknu svoje objave.';

  @override
  String get channelHistoryProofLine =>
      'Može se dokazati ko je napisao svaku objavu';

  @override
  String get channelHistoryProofAccept => 'Uključi';

  @override
  String get channelHistoryLineFull =>
      'Nove objave mogu da čitaju i ljudi koji se pridruže kasnije';

  @override
  String get channelHistoryLineFromJoin =>
      'Nove objave mogu da čitaju samo ljudi koji su članovi kada su poslate';

  @override
  String get channelHistoryPending => 'Čeka se da promena prođe';

  @override
  String get channelHistoryTimeout => 'Promena nije prošla. Pokušajte ponovo.';

  @override
  String get channelHistoryLost =>
      'Drugi administrator je istovremeno promenio ovo podešavanje. Proverite ga i pokušajte ponovo.';

  @override
  String get channelHistoryPaused =>
      'Istorija za nove članove je pauzirana do sledeće promene članstva.';

  @override
  String get channelHistoryEarlier => 'Učitaj ranije objave';

  @override
  String get channelHistoryAttachmentHidden =>
      'Prilog od pre vašeg pridruživanja';

  @override
  String get channelHistoryFormerMember => 'Od bivšeg člana';

  @override
  String get channelHistoryFormerMemberUnnamed => 'Bivši član';

  @override
  String get channelConvertToPrivate => 'Učini ovaj kanal privatnim';

  @override
  String get channelConvertToOpen => 'Učini ovaj kanal otvorenim';

  @override
  String get channelConvertOpenTitle => 'Učiniti ovaj kanal otvorenim?';

  @override
  String get channelConvertOpenConfirm =>
      'Ranije objave u ovom kanalu postaće vidljive svima koji mogu da čitaju otvoreni kanal, uključujući članove zajednice koji nikada nisu bili u ovom privatnom kanalu.';

  @override
  String get channelConvertOpenConfirmKept =>
      'Ranije objave u ovom kanalu ostaju kod onih koji su ih već imali. Članovi zajednice koji nikada nisu bili u ovom privatnom kanalu videće samo objave nastale nakon što kanal postane otvoren.';

  @override
  String get channelConvertOpenAccept => 'Učini otvorenim';

  @override
  String get channelConvertPrivateTitle => 'Učiniti ovaj kanal privatnim?';

  @override
  String get channelConvertPrivatePick =>
      'Svi označeni biće dodati u privatni kanal i zadržaće njegove ranije objave. Svako kome uklonite oznaku gubi pristup kanalu i njegovim ranijim objavama.';

  @override
  String get channelConvertPrivateNoReaders =>
      'Još niko drugi ne čita ovaj kanal.';

  @override
  String get channelConvertReadersFailed =>
      'Nije moguće učitati ko čita ovaj kanal. Pokušajte ponovo.';

  @override
  String get channelConvertPrivateAccept => 'Učini privatnim';

  @override
  String channelConvertNotAdded(String names) {
    return 'Kanal je sada privatan, ali ovi označeni čitaoci nisu mogli da budu dodati: $names. Dodajte ih sa spiska članova kanala.';
  }

  @override
  String get c6VerdictSenderUnverified => 'Pošiljalac nije potvrđen';

  @override
  String get c6VerdictSenderUnverifiedDetail =>
      'Poruka se poklapa, ali ključ pošiljaoca nije mogao da se proveri u njegovoj potpisanoj listi uređaja.';

  @override
  String get c6VerdictServerTrusted => 'Poklapa se, ako je server pošten';

  @override
  String get c6VerdictServerTrustedDetail =>
      'Dokaz se slaže, ali je ovaj uređaj prvi put dobio potpisanu listu uređaja pošiljaoca od servera tek pošto je ova prijava stigla. Nepošten server je mogao da izmisli tu listu i ovaj dokaz. Smatrajte pošiljaoca nepotvrđenim osim ako verujete serveru.';

  @override
  String get c6VerdictNotDesignated => 'Nije dokazivo vama';

  @override
  String get c6VerdictNotDesignatedDetail =>
      'Poruka se poklapa, ali je poslata bez imena i nije učinjena dokazivom vašem trenutnom ključu za prijave. Aplikacija pošiljaoca nije zapamtila vaš ključ, ili ste od tada zamenili ključ. Ovde ne može da se dokaže.';

  @override
  String get c6VerdictProofFailed => 'Dokaz se ne slaže';

  @override
  String get c6VerdictProofFailedDetail =>
      'Poruka se poklapa, ali njen dokaz za vas se ne slaže sa pošiljaocem kojeg navodi. Ne oslanjajte se na to ko ju je poslao.';

  @override
  String get l2SealedProvableNone =>
      'Na ovom uređaju još nije zapamćen ključ za prijave nijednog vlasnika. Poruka koju pošaljete bez imena tada ne može nikome da se dokaže ako bude prijavljena. Aplikacija pamti ključeve vlasnika kada ih server prvi put navede.';

  @override
  String l2SealedProvableOwners(int count) {
    return 'Poruka koju pošaljete bez imena može, ako bude prijavljena, da se dokaže samo vlasnicima čije je ključeve za prijave ova aplikacija zapamtila: $count. Samo oni mogu da provere dokaz; on nikog drugog ne ubeđuje.';
  }

  @override
  String get l2SealedKeyTitle => 'Slanje bez vašeg imena';

  @override
  String get l2SealedKeyTile => 'Poruke bez vašeg imena';

  @override
  String get l2SealedOn => 'Uključeno';

  @override
  String get l2SealedOff => 'Isključeno';

  @override
  String get l2SealedSummaryOn =>
      'Server dostavlja vaše poruke a da ne sazna ko ih je poslao.';

  @override
  String get l2SealedSummaryChanged =>
      'Pauzirano: ključ servera se promenio. Vaše poruke nose vaše ime.';

  @override
  String get l2SealedSummaryNotOffered =>
      'Ovaj server to trenutno ne nudi, pa vaše poruke nose vaše ime.';

  @override
  String get l2SealedTechnicalDetails => 'Tehnički detalji';

  @override
  String get l2SealedKeyIntro =>
      'Ovaj server potpisuje tokene koji omogućavaju da vaše poruke stignu do njega bez vašeg imena. Aplikacija je zapamtila njegov ključ kada ga je prvi put videla.';

  @override
  String get l2SealedKeyOff =>
      'Ovaj server to ne nudi, pa vaše poruke nose vaše ime.';

  @override
  String get l2SealedKeyNone =>
      'Uključuje se posle sledeće sinhronizacije sa ovim serverom.';

  @override
  String get l2SealedKeyPinned => 'Zapamćeni ključ';

  @override
  String get l2SealedKeyChanged =>
      'Dok ne odgovorite, vaše poruke nose vaše ime, kao ranije. Recite da samo ako vam je operater servera to rekao: ključ napravljen samo za vas omogućio bi serveru da izdvoji vaše poruke.';

  @override
  String get l2SealedKeyNew => 'Novi ključ';

  @override
  String get l2SealedKeyAccept => 'Prihvati novi ključ';

  @override
  String get l2SealedKeyQuestion =>
      'Da li vam je operater servera rekao da se njegov ključ promenio?';

  @override
  String get l2SealedKeyKeep => 'Ne, ili ne znam sigurno';

  @override
  String get l2SealedKeyAcceptAnswer => 'Da, koristi novi ključ';

  @override
  String get l2SealedKeyKept =>
      'Ništa se nije promenilo. Vaše poruke nose vaše ime dok ne prihvatite novi ključ.';

  @override
  String get l2SealedKeyChangeAnswer => 'Promeni odgovor';

  @override
  String get l2SealedKeyAcceptWarning =>
      'Prihvatite samo ako vam je operater servera rekao da se ključ promenio. Ključ napravljen samo za vas omogućio bi serveru da vaše poruke razlikuje od tuđih.';

  @override
  String get l2OwnerKeysReviewTile =>
      'Ključevi vlasnika za prijave su se promenili. Pregledajte ih.';

  @override
  String get l2OwnerKeysReviewIntro =>
      'Spisak ključeva vlasnika za prijave na serveru razlikuje se od ključeva koje je ova aplikacija zapamtila. Dok ne prihvatite promenu, poruka koju pošaljete bez imena može da se dokaže samo vlasnicima zapamćenim ranije.';

  @override
  String l2OwnerKeyChanged(String account) {
    return 'Vlasnik $account ima drugi ključ za prijave.';
  }

  @override
  String l2OwnerKeyAdded(String account) {
    return 'Vlasnik $account je nov.';
  }

  @override
  String l2OwnerKeyMissing(String account) {
    return 'Vlasnik $account više nije na spisku.';
  }

  @override
  String get l2OwnerKeyAccept => 'Prihvati';

  @override
  String get l2OwnerKeyReject => 'Ne, zadrži kako je bilo';

  @override
  String get l2OwnerKeyQuestion => 'Da li ste očekivali ovu promenu?';

  @override
  String get l2OwnerKeyAcceptAnswer => 'Da, prihvati';

  @override
  String get l2OwnerKeyAcceptWarning =>
      'Prihvatite samo ako znate da su se vlasnici ili njihovi ključevi promenili. Ko ima ovaj ključ može da proveri ko je poslao poruku bez vašeg imena ako mu je pokažu. Prijave se nikad ne šalju ključu prihvaćenom ovde; prijava traži da uporedite kodove.';

  @override
  String get l2OwnerKeyStale =>
      'Spisak se u međuvremenu promenio. Pogledajte ga ponovo.';

  @override
  String chatPinnedCount(int current, int total) {
    return '$current od $total';
  }

  @override
  String get chatPinnedMessagesTitle => 'Zakačene poruke';

  @override
  String get chatNewMessagesDivider => 'Nove poruke';

  @override
  String chatListDraftPrefix(String text) {
    return 'Nacrt: $text';
  }

  @override
  String get chatListPinned => 'Zakačeno';

  @override
  String get chatInsertEmoji => 'Umetni emodži';

  @override
  String get chatQuickReact => 'Brza reakcija';

  @override
  String get chatMoreActions => 'Još radnji';

  @override
  String get chatSearchThisChat => 'Ovaj razgovor';

  @override
  String get chatSearchAllChats => 'Svi razgovori';

  @override
  String get quickSwitcherTitle => 'Pređi na…';

  @override
  String get quickSwitcherHint => 'Pređi na razgovor ili kanal…';

  @override
  String get quickSwitcherEmpty => 'Nema odgovarajućih razgovora ili kanala.';

  @override
  String get settingsLinkedDevices => 'Povezani uređaji';

  @override
  String settingsLinkedDevicesCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count aktivnih uređaja',
      few: '$count aktivna uređaja',
      one: '$count aktivan uređaj',
      zero: 'Nema aktivnih uređaja',
    );
    return '$_temp0';
  }

  @override
  String get communitySelectPromptTitle => 'Izaberite kanal';

  @override
  String get communitySelectPromptMessage =>
      'Izaberite zajednicu i kanal sa leve strane za čitanje i objavljivanje.';

  @override
  String get communityToggleDetails => 'Detalji zajednice';

  @override
  String get communityToggleCategory => 'Prikaži ili sakrij kategoriju';
}
