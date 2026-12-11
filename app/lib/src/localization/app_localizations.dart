import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_ru.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'localization/app_localizations.dart';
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
  static const List<Locale> supportedLocales = <Locale>[Locale('ru')];

  /// The title of the application (brand name, a registered trademark: stays in Latin letters)
  ///
  /// In ru, this message translates to:
  /// **'DramaRU'**
  String get appTitle;

  /// No description provided for @cancel.
  ///
  /// In ru, this message translates to:
  /// **'Отмена'**
  String get cancel;

  /// No description provided for @close.
  ///
  /// In ru, this message translates to:
  /// **'Закрыть'**
  String get close;

  /// No description provided for @delete.
  ///
  /// In ru, this message translates to:
  /// **'Удалить'**
  String get delete;

  /// No description provided for @retry.
  ///
  /// In ru, this message translates to:
  /// **'Повторить'**
  String get retry;

  /// No description provided for @loading.
  ///
  /// In ru, this message translates to:
  /// **'Загрузка…'**
  String get loading;

  /// No description provided for @loadFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить'**
  String get loadFailed;

  /// No description provided for @loadFailedTryLater.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить. Попробуйте позже.'**
  String get loadFailedTryLater;

  /// No description provided for @somethingWentWrong.
  ///
  /// In ru, this message translates to:
  /// **'Что-то пошло не так. Попробуйте позже.'**
  String get somethingWentWrong;

  /// No description provided for @signIn.
  ///
  /// In ru, this message translates to:
  /// **'Войти'**
  String get signIn;

  /// Link to the terms of service (public offer); same title as the document on the website
  ///
  /// In ru, this message translates to:
  /// **'Пользовательское соглашение'**
  String get termsOfUse;

  /// No description provided for @privacyPolicy.
  ///
  /// In ru, this message translates to:
  /// **'Политика конфиденциальности'**
  String get privacyPolicy;

  /// Link to the public offer (contract) shown under ruble prices
  ///
  /// In ru, this message translates to:
  /// **'Оферта'**
  String get offer;

  /// A date such as 23.10.2026
  ///
  /// In ru, this message translates to:
  /// **'{date}'**
  String shortDate(DateTime date);

  /// An amount of coins (the app currency)
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{{count} монета} few{{count} монеты} many{{count} монет} other{{count} монеты}}'**
  String coins(int count);

  /// Only the word for coins, after a big number shown separately
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{монета} few{монеты} many{монет} other{монеты}}'**
  String coinsWord(int count);

  /// No description provided for @episodeNumber.
  ///
  /// In ru, this message translates to:
  /// **'Серия {number}'**
  String episodeNumber(int number);

  /// Continue watching: episode reached / episodes in the drama
  ///
  /// In ru, this message translates to:
  /// **'Серия {number}/{total}'**
  String episodeProgress(int number, String total);

  /// Feed caption: episode number and the drama description
  ///
  /// In ru, this message translates to:
  /// **'Серия {number} · {text}'**
  String episodeWithText(int number, String text);

  /// No description provided for @episodesCount.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{{count} серия} few{{count} серии} many{{count} серий} other{{count} серии}}'**
  String episodesCount(int count);

  /// No description provided for @tabHome.
  ///
  /// In ru, this message translates to:
  /// **'Главная'**
  String get tabHome;

  /// No description provided for @tabFeed.
  ///
  /// In ru, this message translates to:
  /// **'Рекомендации'**
  String get tabFeed;

  /// No description provided for @tabMyList.
  ///
  /// In ru, this message translates to:
  /// **'Мой список'**
  String get tabMyList;

  /// No description provided for @tabProfile.
  ///
  /// In ru, this message translates to:
  /// **'Профиль'**
  String get tabProfile;

  /// No description provided for @searchTooltip.
  ///
  /// In ru, this message translates to:
  /// **'Поиск'**
  String get searchTooltip;

  /// No description provided for @homeTabPopular.
  ///
  /// In ru, this message translates to:
  /// **'Выбор редакции'**
  String get homeTabPopular;

  /// No description provided for @homeTabNew.
  ///
  /// In ru, this message translates to:
  /// **'Новинки'**
  String get homeTabNew;

  /// No description provided for @homeTabTop.
  ///
  /// In ru, this message translates to:
  /// **'Топ'**
  String get homeTabTop;

  /// No description provided for @homeTabEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Здесь пока ничего нет'**
  String get homeTabEmpty;

  /// No description provided for @homeContinue.
  ///
  /// In ru, this message translates to:
  /// **'Продолжить'**
  String get homeContinue;

  /// No description provided for @homeContinueHide.
  ///
  /// In ru, this message translates to:
  /// **'Скрыть'**
  String get homeContinueHide;

  /// No description provided for @homeFilter.
  ///
  /// In ru, this message translates to:
  /// **'Жанры'**
  String get homeFilter;

  /// No description provided for @homeGenresTitle.
  ///
  /// In ru, this message translates to:
  /// **'Жанры'**
  String get homeGenresTitle;

  /// No description provided for @homeGenresAll.
  ///
  /// In ru, this message translates to:
  /// **'Все сериалы'**
  String get homeGenresAll;

  /// No description provided for @showAdultTitle.
  ///
  /// In ru, this message translates to:
  /// **'Показывать сериалы 18+'**
  String get showAdultTitle;

  /// No description provided for @showAdultSubtitle.
  ///
  /// In ru, this message translates to:
  /// **'Только для зрителей старше 18 лет'**
  String get showAdultSubtitle;

  /// No description provided for @homeLoadFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить подборки'**
  String get homeLoadFailed;

  /// Home tab error when the request got no answer (offline, server unreachable, timeout)
  ///
  /// In ru, this message translates to:
  /// **'Нет связи с сервером. Проверьте интернет'**
  String get homeOffline;

  /// Under the home tab error: the tab reloads by itself on a timer, when the network returns or the app comes back
  ///
  /// In ru, this message translates to:
  /// **'Повторим загрузку автоматически'**
  String get homeAutoRetry;

  /// Badge on the three most watched dramas
  ///
  /// In ru, this message translates to:
  /// **'ТОП-{rank}'**
  String badgeTop(int rank);

  /// No description provided for @badgeNew.
  ///
  /// In ru, this message translates to:
  /// **'Новинка'**
  String get badgeNew;

  /// No description provided for @watchNow.
  ///
  /// In ru, this message translates to:
  /// **'Смотреть'**
  String get watchNow;

  /// Tag in front of the drama title in the feed
  ///
  /// In ru, this message translates to:
  /// **'Сериал'**
  String get shortDramaTag;

  /// No description provided for @searchHint.
  ///
  /// In ru, this message translates to:
  /// **'Название сериала или жанр…'**
  String get searchHint;

  /// No description provided for @searchPrompt.
  ///
  /// In ru, this message translates to:
  /// **'Введите название сериала или жанр'**
  String get searchPrompt;

  /// No description provided for @searchNoResults.
  ///
  /// In ru, this message translates to:
  /// **'Ничего не найдено'**
  String get searchNoResults;

  /// No description provided for @myListTitle.
  ///
  /// In ru, this message translates to:
  /// **'Мой список'**
  String get myListTitle;

  /// No description provided for @myListReload.
  ///
  /// In ru, this message translates to:
  /// **'Обновить список'**
  String get myListReload;

  /// No description provided for @myListWatching.
  ///
  /// In ru, this message translates to:
  /// **'Продолжить просмотр'**
  String get myListWatching;

  /// No description provided for @myListWatchingEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Здесь появятся сериалы, которые вы начали смотреть'**
  String get myListWatchingEmpty;

  /// No description provided for @myListSaved.
  ///
  /// In ru, this message translates to:
  /// **'Сохранённые'**
  String get myListSaved;

  /// No description provided for @myListSavedEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Нажмите ♡ «В список» во время просмотра, чтобы сохранить сериал здесь'**
  String get myListSavedEmpty;

  /// Button on the player: add the drama to My list
  ///
  /// In ru, this message translates to:
  /// **'В список'**
  String get favoriteAdd;

  /// The same button when the drama is already in My list
  ///
  /// In ru, this message translates to:
  /// **'В списке'**
  String get favoriteAdded;

  /// No description provided for @favoriteAddedToast.
  ///
  /// In ru, this message translates to:
  /// **'Добавлено в «Мой список»'**
  String get favoriteAddedToast;

  /// No description provided for @favoriteRemovedToast.
  ///
  /// In ru, this message translates to:
  /// **'Удалено из «Моего списка»'**
  String get favoriteRemovedToast;

  /// No description provided for @networkLost.
  ///
  /// In ru, this message translates to:
  /// **'Нет подключения к интернету'**
  String get networkLost;

  /// No description provided for @networkRestored.
  ///
  /// In ru, this message translates to:
  /// **'Подключение восстановлено'**
  String get networkRestored;

  /// No description provided for @episodeList.
  ///
  /// In ru, this message translates to:
  /// **'Список серий'**
  String get episodeList;

  /// No description provided for @episodeListWithTotal.
  ///
  /// In ru, this message translates to:
  /// **'Список серий · всего {count}'**
  String episodeListWithTotal(int count);

  /// Bar under a feed video that opens the episode list
  ///
  /// In ru, this message translates to:
  /// **'Весь сериал · {count, plural, one{{count} серия} few{{count} серии} many{{count} серий} other{{count} серии}}'**
  String wholeSeries(int count);

  /// No description provided for @seriesTotal.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{Всего {count} серия} few{Всего {count} серии} many{Всего {count} серий} other{Всего {count} серии}}'**
  String seriesTotal(int count);

  /// No description provided for @fullScreen.
  ///
  /// In ru, this message translates to:
  /// **'Во весь экран'**
  String get fullScreen;

  /// No description provided for @videoPlaybackFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось воспроизвести видео'**
  String get videoPlaybackFailed;

  /// No description provided for @playbackSpeed.
  ///
  /// In ru, this message translates to:
  /// **'Скорость воспроизведения'**
  String get playbackSpeed;

  /// No description provided for @mediaLanguageShort.
  ///
  /// In ru, this message translates to:
  /// **'Язык'**
  String get mediaLanguageShort;

  /// No description provided for @mediaLanguageTitle.
  ///
  /// In ru, this message translates to:
  /// **'Озвучка и субтитры'**
  String get mediaLanguageTitle;

  /// No description provided for @mediaAudio.
  ///
  /// In ru, this message translates to:
  /// **'Озвучка'**
  String get mediaAudio;

  /// No description provided for @mediaSubtitles.
  ///
  /// In ru, this message translates to:
  /// **'Субтитры'**
  String get mediaSubtitles;

  /// Playback speed: 0,5×, 1×, 1,5×
  ///
  /// In ru, this message translates to:
  /// **'{speed}×'**
  String playbackSpeedValue(double speed);

  /// No description provided for @videoQuality.
  ///
  /// In ru, this message translates to:
  /// **'Качество'**
  String get videoQuality;

  /// No description provided for @videoQualityAuto.
  ///
  /// In ru, this message translates to:
  /// **'Авто'**
  String get videoQualityAuto;

  /// No description provided for @unlockAllSeries.
  ///
  /// In ru, this message translates to:
  /// **'Открыть все'**
  String get unlockAllSeries;

  /// No description provided for @unlockWithCoins.
  ///
  /// In ru, this message translates to:
  /// **'Открыть за монеты'**
  String get unlockWithCoins;

  /// No description provided for @watchWithVip.
  ///
  /// In ru, this message translates to:
  /// **'Смотреть с ВИП'**
  String get watchWithVip;

  /// No description provided for @vipCheckoutUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Оплата сейчас недоступна.'**
  String get vipCheckoutUnavailable;

  /// No description provided for @vipSignInHint.
  ///
  /// In ru, this message translates to:
  /// **'Если ВИП-доступ уже подключён, войдите в тот же аккаунт.'**
  String get vipSignInHint;

  /// No description provided for @unlockQuoteFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить стоимость серий'**
  String get unlockQuoteFailed;

  /// No description provided for @unlockSuccess.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{Открыта {count} серия} few{Открыты {count} серии} many{Открыто {count} серий} other{Открыто {count} серии}}'**
  String unlockSuccess(int count);

  /// No description provided for @unlockNotEnoughCoins.
  ///
  /// In ru, this message translates to:
  /// **'Недостаточно монет — пополните баланс'**
  String get unlockNotEnoughCoins;

  /// No description provided for @unlockFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось открыть серию'**
  String get unlockFailed;

  /// No description provided for @unlockEpisodeTitle.
  ///
  /// In ru, this message translates to:
  /// **'Открыть серию {number}'**
  String unlockEpisodeTitle(int number);

  /// No description provided for @unlockBalance.
  ///
  /// In ru, this message translates to:
  /// **'Баланс: {count, plural, one{{count} монета} few{{count} монеты} many{{count} монет} other{{count} монеты}}'**
  String unlockBalance(int count);

  /// No description provided for @unlockThisEpisode.
  ///
  /// In ru, this message translates to:
  /// **'Открыть серию · {price, plural, one{{price} монета} few{{price} монеты} many{{price} монет} other{{price} монеты}}'**
  String unlockThisEpisode(int price);

  /// No description provided for @unlockTopUp.
  ///
  /// In ru, this message translates to:
  /// **'Пополнить и открыть'**
  String get unlockTopUp;

  /// No description provided for @unlockSeveralCheaper.
  ///
  /// In ru, this message translates to:
  /// **'Несколько серий — дешевле'**
  String get unlockSeveralCheaper;

  /// No description provided for @unlockVipHint.
  ///
  /// In ru, this message translates to:
  /// **'ВИП‑доступ: все серии без монет'**
  String get unlockVipHint;

  /// No description provided for @unlockSeveralTitle.
  ///
  /// In ru, this message translates to:
  /// **'Открыть несколько серий'**
  String get unlockSeveralTitle;

  /// No description provided for @unlockForever.
  ///
  /// In ru, this message translates to:
  /// **'Доступ навсегда'**
  String get unlockForever;

  /// No description provided for @unlockNoRefund.
  ///
  /// In ru, this message translates to:
  /// **'Без возврата монет'**
  String get unlockNoRefund;

  /// No description provided for @unlockNextEpisodes.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{Следующая {count} серия} few{Следующие {count} серии} many{Следующие {count} серий} other{Следующие {count} серии}}'**
  String unlockNextEpisodes(int count);

  /// No description provided for @unlockWholeSeries.
  ///
  /// In ru, this message translates to:
  /// **'Весь сериал'**
  String get unlockWholeSeries;

  /// Pay button of the bulk unlock sheet; balance is a plain number
  ///
  /// In ru, this message translates to:
  /// **'Открыть за {price, plural, one{{price} монету} few{{price} монеты} many{{price} монет} other{{price} монеты}} (у вас {balance})'**
  String unlockPay(int price, int balance);

  /// No description provided for @unlockNeedTopUp.
  ///
  /// In ru, this message translates to:
  /// **'Пополнить: нужно {price}, у вас {balance}'**
  String unlockNeedTopUp(int price, int balance);

  /// No description provided for @discountPercent.
  ///
  /// In ru, this message translates to:
  /// **'−{percent}%'**
  String discountPercent(int percent);

  /// No description provided for @vipOnlyEpisode.
  ///
  /// In ru, this message translates to:
  /// **'Для просмотра этой серии требуется доступ'**
  String get vipOnlyEpisode;

  /// No description provided for @vipOnlySignInHint.
  ///
  /// In ru, this message translates to:
  /// **'Уже открыли эту серию или подключили ВИП? Войдите в свой аккаунт.'**
  String get vipOnlySignInHint;

  /// No description provided for @profileGuest.
  ///
  /// In ru, this message translates to:
  /// **'Гость'**
  String get profileGuest;

  /// No description provided for @profileNotSaved.
  ///
  /// In ru, this message translates to:
  /// **'Гостевой просмотр без сохранения данных'**
  String get profileNotSaved;

  /// No description provided for @profileNotSavedCoins.
  ///
  /// In ru, this message translates to:
  /// **'Войдите, чтобы получать монеты и сохранять данные'**
  String get profileNotSavedCoins;

  /// No description provided for @profileId.
  ///
  /// In ru, this message translates to:
  /// **'ID {id}'**
  String profileId(String id);

  /// No description provided for @profileSave.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить'**
  String get profileSave;

  /// No description provided for @vipActive.
  ///
  /// In ru, this message translates to:
  /// **'ВИП‑доступ активен'**
  String get vipActive;

  /// No description provided for @vipInactive.
  ///
  /// In ru, this message translates to:
  /// **'ВИП‑доступ не активен'**
  String get vipInactive;

  /// No description provided for @vipUntil.
  ///
  /// In ru, this message translates to:
  /// **'до {date}'**
  String vipUntil(DateTime date);

  /// No description provided for @vipFreeEpisodesHint.
  ///
  /// In ru, this message translates to:
  /// **'Бесплатные серии доступны без ВИП'**
  String get vipFreeEpisodesHint;

  /// No description provided for @walletTopUp.
  ///
  /// In ru, this message translates to:
  /// **'Пополнить'**
  String get walletTopUp;

  /// No description provided for @walletVip.
  ///
  /// In ru, this message translates to:
  /// **'ВИП'**
  String get walletVip;

  /// No description provided for @walletNoVip.
  ///
  /// In ru, this message translates to:
  /// **'Нет ВИП'**
  String get walletNoVip;

  /// No description provided for @walletVipHint.
  ///
  /// In ru, this message translates to:
  /// **'Все серии сразу'**
  String get walletVipHint;

  /// No description provided for @menuCoinHistory.
  ///
  /// In ru, this message translates to:
  /// **'История монет'**
  String get menuCoinHistory;

  /// No description provided for @menuRestorePurchases.
  ///
  /// In ru, this message translates to:
  /// **'Восстановить покупки'**
  String get menuRestorePurchases;

  /// No description provided for @purchasesRestored.
  ///
  /// In ru, this message translates to:
  /// **'Покупки восстановлены'**
  String get purchasesRestored;

  /// No description provided for @purchasesRestoreFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось восстановить покупки'**
  String get purchasesRestoreFailed;

  /// No description provided for @menuSignOut.
  ///
  /// In ru, this message translates to:
  /// **'Выйти'**
  String get menuSignOut;

  /// No description provided for @menuAccountManage.
  ///
  /// In ru, this message translates to:
  /// **'Управление аккаунтом'**
  String get menuAccountManage;

  /// No description provided for @menuSupport.
  ///
  /// In ru, this message translates to:
  /// **'Написать в поддержку'**
  String get menuSupport;

  /// No description provided for @menuDeleteAccount.
  ///
  /// In ru, this message translates to:
  /// **'Удалить аккаунт'**
  String get menuDeleteAccount;

  /// No description provided for @signOutTitle.
  ///
  /// In ru, this message translates to:
  /// **'Выйти из аккаунта?'**
  String get signOutTitle;

  /// No description provided for @signOutBody.
  ///
  /// In ru, this message translates to:
  /// **'Вы сможете снова войти, указав почту {email}.'**
  String signOutBody(String email);

  /// No description provided for @signedOut.
  ///
  /// In ru, this message translates to:
  /// **'Вы вышли из аккаунта'**
  String get signedOut;

  /// No description provided for @deleteAccountTitle.
  ///
  /// In ru, this message translates to:
  /// **'Удалить аккаунт?'**
  String get deleteAccountTitle;

  /// No description provided for @deleteAccountDataReader.
  ///
  /// In ru, this message translates to:
  /// **'ВИП‑доступ, «Мой список» и история просмотра'**
  String get deleteAccountDataReader;

  /// No description provided for @deleteAccountData.
  ///
  /// In ru, this message translates to:
  /// **'монеты, ВИП‑доступ, «Мой список» и история просмотра'**
  String get deleteAccountData;

  /// No description provided for @deleteAccountGuestWarning.
  ///
  /// In ru, this message translates to:
  /// **'Все данные гостевого аккаунта на этом устройстве ({data}) будут удалены безвозвратно.'**
  String deleteAccountGuestWarning(String data);

  /// No description provided for @deleteAccountWarning.
  ///
  /// In ru, this message translates to:
  /// **'Аккаунт {email} и все его данные ({data}) будут удалены безвозвратно.'**
  String deleteAccountWarning(String email, String data);

  /// No description provided for @deleteAccountStoreNote.
  ///
  /// In ru, this message translates to:
  /// **'Подписку ВИП в App Store / Google Play нужно отменить отдельно в настройках магазина.'**
  String get deleteAccountStoreNote;

  /// No description provided for @deleteForever.
  ///
  /// In ru, this message translates to:
  /// **'Удалить навсегда'**
  String get deleteForever;

  /// No description provided for @accountDeleted.
  ///
  /// In ru, this message translates to:
  /// **'Аккаунт удалён'**
  String get accountDeleted;

  /// No description provided for @deleteAccountRequestBody.
  ///
  /// In ru, this message translates to:
  /// **'Мы удалим аккаунт {email} и его данные ({data}) в течение 30 дней. Вернуть их будет нельзя. Сведения об оплатах хранятся отдельно столько, сколько требует закон. Пока аккаунт не удалён, запрос можно отменить в профиле.'**
  String deleteAccountRequestBody(String email, String data);

  /// No description provided for @deletionRequested.
  ///
  /// In ru, this message translates to:
  /// **'Запрос на удаление отправлен'**
  String get deletionRequested;

  /// No description provided for @deletionPendingTitle.
  ///
  /// In ru, this message translates to:
  /// **'Аккаунт будет удалён'**
  String get deletionPendingTitle;

  /// No description provided for @deletionPendingBody.
  ///
  /// In ru, this message translates to:
  /// **'Мы удалим аккаунт и его данные до {date}. Если передумали, отмените запрос.'**
  String deletionPendingBody(DateTime date);

  /// No description provided for @deletionCancel.
  ///
  /// In ru, this message translates to:
  /// **'Отменить удаление'**
  String get deletionCancel;

  /// No description provided for @adultUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Этот сериал недоступен в приложении'**
  String get adultUnavailable;

  /// No description provided for @updateRequiredTitle.
  ///
  /// In ru, this message translates to:
  /// **'Обновите приложение'**
  String get updateRequiredTitle;

  /// No description provided for @updateRequiredBody.
  ///
  /// In ru, this message translates to:
  /// **'Эта версия приложения больше не поддерживается. Установите обновление, чтобы продолжить.'**
  String get updateRequiredBody;

  /// No description provided for @updateAction.
  ///
  /// In ru, this message translates to:
  /// **'Обновить'**
  String get updateAction;

  /// No description provided for @updateAvailable.
  ///
  /// In ru, this message translates to:
  /// **'Доступна новая версия приложения'**
  String get updateAvailable;

  /// No description provided for @maintenanceTitle.
  ///
  /// In ru, this message translates to:
  /// **'Идут технические работы'**
  String get maintenanceTitle;

  /// No description provided for @maintenanceBody.
  ///
  /// In ru, this message translates to:
  /// **'Сервис временно недоступен. Пожалуйста, зайдите позже.'**
  String get maintenanceBody;

  /// No description provided for @openSourceLicenses.
  ///
  /// In ru, this message translates to:
  /// **'Лицензии открытого ПО'**
  String get openSourceLicenses;

  /// No description provided for @startupFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось запустить приложение. Проверьте подключение к интернету и попробуйте ещё раз.'**
  String get startupFailed;

  /// No description provided for @deletionCanceled.
  ///
  /// In ru, this message translates to:
  /// **'Запрос на удаление отменён'**
  String get deletionCanceled;

  /// No description provided for @checkinTitle.
  ///
  /// In ru, this message translates to:
  /// **'Ежедневный бонус'**
  String get checkinTitle;

  /// No description provided for @checkinStreak.
  ///
  /// In ru, this message translates to:
  /// **'{days, plural, one{{days} день подряд} few{{days} дня подряд} many{{days} дней подряд} other{{days} дня подряд}}'**
  String checkinStreak(int days);

  /// No description provided for @checkinDay.
  ///
  /// In ru, this message translates to:
  /// **'День {day}'**
  String checkinDay(int day);

  /// No description provided for @checkinClaim.
  ///
  /// In ru, this message translates to:
  /// **'Забрать +{count, plural, one{{count} монету} few{{count} монеты} many{{count} монет} other{{count} монеты}}'**
  String checkinClaim(int count);

  /// No description provided for @checkinDone.
  ///
  /// In ru, this message translates to:
  /// **'Бонус получен, возвращайтесь завтра'**
  String get checkinDone;

  /// No description provided for @checkinClaimed.
  ///
  /// In ru, this message translates to:
  /// **'Бонус получен: +{count, plural, one{{count} монета} few{{count} монеты} many{{count} монет} other{{count} монеты}}'**
  String checkinClaimed(int count);

  /// No description provided for @checkinAlreadyClaimed.
  ///
  /// In ru, this message translates to:
  /// **'Сегодня бонус уже получен'**
  String get checkinAlreadyClaimed;

  /// No description provided for @transactionsTitle.
  ///
  /// In ru, this message translates to:
  /// **'История монет'**
  String get transactionsTitle;

  /// No description provided for @transactionsLoadFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить историю'**
  String get transactionsLoadFailed;

  /// No description provided for @transactionsEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Операций пока нет'**
  String get transactionsEmpty;

  /// No description provided for @transactionSignupBonus.
  ///
  /// In ru, this message translates to:
  /// **'Приветственный бонус'**
  String get transactionSignupBonus;

  /// No description provided for @transactionCheckin.
  ///
  /// In ru, this message translates to:
  /// **'Ежедневный бонус'**
  String get transactionCheckin;

  /// No description provided for @transactionPurchase.
  ///
  /// In ru, this message translates to:
  /// **'Покупка монет'**
  String get transactionPurchase;

  /// No description provided for @transactionUnlock.
  ///
  /// In ru, this message translates to:
  /// **'Открытие серий'**
  String get transactionUnlock;

  /// Coins added (+) or spent (−)
  ///
  /// In ru, this message translates to:
  /// **'{sign}{count, plural, one{{count} монета} few{{count} монеты} many{{count} монет} other{{count} монеты}}'**
  String transactionAmount(String sign, int count);

  /// No description provided for @transactionTime.
  ///
  /// In ru, this message translates to:
  /// **'{date}'**
  String transactionTime(DateTime date);

  /// No description provided for @storeTitle.
  ///
  /// In ru, this message translates to:
  /// **'Монеты и ВИП'**
  String get storeTitle;

  /// No description provided for @storeBalance.
  ///
  /// In ru, this message translates to:
  /// **'Баланс'**
  String get storeBalance;

  /// No description provided for @storeVipUntil.
  ///
  /// In ru, this message translates to:
  /// **'ВИП до {date}'**
  String storeVipUntil(DateTime date);

  /// No description provided for @storeNoVip.
  ///
  /// In ru, this message translates to:
  /// **'Нет ВИП'**
  String get storeNoVip;

  /// No description provided for @storeDevNotice.
  ///
  /// In ru, this message translates to:
  /// **'Тестовый режим: покупка начисляется сразу, деньги не списываются.'**
  String get storeDevNotice;

  /// No description provided for @storeUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось подключиться к App Store / Google Play. Попробуйте позже.'**
  String get storeUnavailable;

  /// No description provided for @storeVipSection.
  ///
  /// In ru, this message translates to:
  /// **'ВИП‑доступ'**
  String get storeVipSection;

  /// No description provided for @storeVipSectionHint.
  ///
  /// In ru, this message translates to:
  /// **'Все серии без открытия за монеты'**
  String get storeVipSectionHint;

  /// No description provided for @storeCoinsSection.
  ///
  /// In ru, this message translates to:
  /// **'Монеты'**
  String get storeCoinsSection;

  /// No description provided for @storeCoinsSectionHint.
  ///
  /// In ru, this message translates to:
  /// **'Открывайте серии по одной'**
  String get storeCoinsSectionHint;

  /// No description provided for @storeBonusCoins.
  ///
  /// In ru, this message translates to:
  /// **'+{count, plural, one{{count} монета} few{{count} монеты} many{{count} монет} other{{count} монеты}} в подарок'**
  String storeBonusCoins(int count);

  /// No description provided for @storeSaveAccountReason.
  ///
  /// In ru, this message translates to:
  /// **'Войдите или зарегистрируйтесь, чтобы оформить покупку и сохранить доступ в аккаунте.'**
  String get storeSaveAccountReason;

  /// No description provided for @storeProductUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Этот пакет сейчас недоступен'**
  String get storeProductUnavailable;

  /// No description provided for @purchaseVipActivated.
  ///
  /// In ru, this message translates to:
  /// **'ВИП‑доступ активирован: {plan}'**
  String purchaseVipActivated(String plan);

  /// No description provided for @purchaseCoinsCredited.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{Начислена {count} монета} few{Начислено {count} монеты} many{Начислено {count} монет} other{Начислено {count} монеты}}'**
  String purchaseCoinsCredited(int count);

  /// No description provided for @purchasePending.
  ///
  /// In ru, this message translates to:
  /// **'Ожидаем подтверждение оплаты. Монеты или ВИП‑доступ начислятся автоматически, как только платёж подтвердится.'**
  String get purchasePending;

  /// No description provided for @purchaseFailed.
  ///
  /// In ru, this message translates to:
  /// **'Оплата не прошла. Попробуйте ещё раз.'**
  String get purchaseFailed;

  /// No description provided for @purchaseTooManyOrders.
  ///
  /// In ru, this message translates to:
  /// **'Слишком много попыток оплаты. Попробуйте через несколько минут.'**
  String get purchaseTooManyOrders;

  /// No description provided for @purchaseUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Платёжный сервис временно недоступен. Попробуйте позже.'**
  String get purchaseUnavailable;

  /// Subscription disclosure for App Store / Google Play billing
  ///
  /// In ru, this message translates to:
  /// **'Подписка ВИП продлевается автоматически в конце каждого периода, если не отключить автопродление не позднее чем за 24 часа до его окончания. Оплата списывается с аккаунта App Store / Google Play. Управлять подпиской и отменить её можно в настройках аккаунта магазина. Купленные монеты не возвращаются.'**
  String get storeIapLegal;

  /// Payment terms under ruble prices (T-Kassa, 54-FZ receipt)
  ///
  /// In ru, this message translates to:
  /// **'Оплата картой, через СБП или T-Pay на защищённой странице Т-Банка. Электронный чек придёт на почту аккаунта. ВИП‑доступ действует указанное число дней и не продлевается автоматически. Выбирая пакет, вы принимаете условия оферты.'**
  String get storeRubLegal;

  /// No description provided for @paymentWaitingTitle.
  ///
  /// In ru, this message translates to:
  /// **'Ожидаем оплату'**
  String get paymentWaitingTitle;

  /// No description provided for @paymentWaitingBody.
  ///
  /// In ru, this message translates to:
  /// **'Завершите оплату на странице Т-Банка. Монеты или ВИП‑доступ начислятся сразу после подтверждения банка.'**
  String get paymentWaitingBody;

  /// No description provided for @paymentCheck.
  ///
  /// In ru, this message translates to:
  /// **'Проверить оплату'**
  String get paymentCheck;

  /// No description provided for @accountSheetTitleSave.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить аккаунт'**
  String get accountSheetTitleSave;

  /// No description provided for @accountSheetTitleLogin.
  ///
  /// In ru, this message translates to:
  /// **'Вход / Регистрация'**
  String get accountSheetTitleLogin;

  /// No description provided for @accountSheetTitlePassword.
  ///
  /// In ru, this message translates to:
  /// **'Вход с паролем'**
  String get accountSheetTitlePassword;

  /// No description provided for @accountSheetSubtitleSave.
  ///
  /// In ru, this message translates to:
  /// **'Привяжите электронную почту, чтобы монеты, ВИП‑доступ и «Мой список» сохранились при смене телефона.'**
  String get accountSheetSubtitleSave;

  /// No description provided for @accountSheetSubtitleSaveReader.
  ///
  /// In ru, this message translates to:
  /// **'Привяжите электронную почту, чтобы ВИП‑доступ и «Мой список» были доступны на любом устройстве.'**
  String get accountSheetSubtitleSaveReader;

  /// No description provided for @accountSheetSubtitleLogin.
  ///
  /// In ru, this message translates to:
  /// **'Введите электронную почту — мы отправим код из 6 цифр. Если аккаунта ещё нет, он будет создан после подтверждения почты.'**
  String get accountSheetSubtitleLogin;

  /// No description provided for @accountSheetSubtitlePassword.
  ///
  /// In ru, this message translates to:
  /// **'Введите электронную почту и пароль аккаунта.'**
  String get accountSheetSubtitlePassword;

  /// No description provided for @accountEmailLabel.
  ///
  /// In ru, this message translates to:
  /// **'Электронная почта'**
  String get accountEmailLabel;

  /// No description provided for @accountPasswordLabel.
  ///
  /// In ru, this message translates to:
  /// **'Пароль'**
  String get accountPasswordLabel;

  /// No description provided for @accountCodeLabel.
  ///
  /// In ru, this message translates to:
  /// **'Код из письма'**
  String get accountCodeLabel;

  /// No description provided for @accountCodeSentTo.
  ///
  /// In ru, this message translates to:
  /// **'Отправили на {email}'**
  String accountCodeSentTo(String email);

  /// No description provided for @accountSendCode.
  ///
  /// In ru, this message translates to:
  /// **'Отправить код'**
  String get accountSendCode;

  /// No description provided for @accountConfirm.
  ///
  /// In ru, this message translates to:
  /// **'Подтвердить'**
  String get accountConfirm;

  /// No description provided for @accountResendIn.
  ///
  /// In ru, this message translates to:
  /// **'Отправить ещё раз через {seconds} с'**
  String accountResendIn(int seconds);

  /// No description provided for @accountResend.
  ///
  /// In ru, this message translates to:
  /// **'Отправить код ещё раз'**
  String get accountResend;

  /// No description provided for @accountChangeEmail.
  ///
  /// In ru, this message translates to:
  /// **'Изменить почту'**
  String get accountChangeEmail;

  /// No description provided for @accountUseCode.
  ///
  /// In ru, this message translates to:
  /// **'Войти по коду из письма'**
  String get accountUseCode;

  /// No description provided for @accountUsePassword.
  ///
  /// In ru, this message translates to:
  /// **'Войти с паролем'**
  String get accountUsePassword;

  /// No description provided for @accountSaved.
  ///
  /// In ru, this message translates to:
  /// **'Аккаунт сохранён'**
  String get accountSaved;

  /// No description provided for @accountSignedIn.
  ///
  /// In ru, this message translates to:
  /// **'Вы вошли в аккаунт'**
  String get accountSignedIn;

  /// No description provided for @accountEmailTaken.
  ///
  /// In ru, this message translates to:
  /// **'Эта почта уже привязана к другому аккаунту. Нажмите «Отправить код», чтобы войти в него. Монеты и покупки гостевого аккаунта на этом устройстве не перенесутся.'**
  String get accountEmailTaken;

  /// No description provided for @accountEmailTakenReader.
  ///
  /// In ru, this message translates to:
  /// **'Эта почта уже привязана к другому аккаунту. Нажмите «Отправить код», чтобы войти в него. Данные гостевого аккаунта на этом устройстве не перенесутся.'**
  String get accountEmailTakenReader;

  /// No description provided for @accountEnterCode.
  ///
  /// In ru, this message translates to:
  /// **'Введите 6 цифр из письма'**
  String get accountEnterCode;

  /// No description provided for @accountEnterPassword.
  ///
  /// In ru, this message translates to:
  /// **'Введите пароль'**
  String get accountEnterPassword;

  /// Age statement on the consent screen and the account sheet (the service is rated 16+)
  ///
  /// In ru, this message translates to:
  /// **'Продолжая, вы подтверждаете, что вам исполнилось 16 лет'**
  String get ageConfirm16;

  /// No description provided for @authErrorNetwork.
  ///
  /// In ru, this message translates to:
  /// **'Нет связи с сервером. Проверьте интернет и попробуйте снова.'**
  String get authErrorNetwork;

  /// No description provided for @authErrorNoAccount.
  ///
  /// In ru, this message translates to:
  /// **'Аккаунт с этой почтой не найден'**
  String get authErrorNoAccount;

  /// No description provided for @authErrorBadCode.
  ///
  /// In ru, this message translates to:
  /// **'Неверный или устаревший код'**
  String get authErrorBadCode;

  /// No description provided for @authErrorBadCredentials.
  ///
  /// In ru, this message translates to:
  /// **'Неверная почта или пароль'**
  String get authErrorBadCredentials;

  /// No description provided for @authErrorEmailNotConfirmed.
  ///
  /// In ru, this message translates to:
  /// **'Почта ещё не подтверждена. Войдите по коду из письма.'**
  String get authErrorEmailNotConfirmed;

  /// No description provided for @authErrorBadEmail.
  ///
  /// In ru, this message translates to:
  /// **'Проверьте адрес электронной почты'**
  String get authErrorBadEmail;

  /// No description provided for @authErrorRateLimit.
  ///
  /// In ru, this message translates to:
  /// **'Слишком много запросов. Подождите минуту и попробуйте снова.'**
  String get authErrorRateLimit;

  /// No description provided for @authErrorSendFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось отправить код. Попробуйте позже.'**
  String get authErrorSendFailed;

  /// No description provided for @authErrorSignInFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось войти. Попробуйте позже.'**
  String get authErrorSignInFailed;

  /// No description provided for @consentReaderIntro.
  ///
  /// In ru, this message translates to:
  /// **'Вы можете смотреть бесплатные серии как гость. Чтобы сохранять историю и избранное и пользоваться доступом своего аккаунта, войдите по электронной почте.'**
  String get consentReaderIntro;

  /// No description provided for @consentWelcome.
  ///
  /// In ru, this message translates to:
  /// **'Добро пожаловать!'**
  String get consentWelcome;

  /// No description provided for @consentIntro.
  ///
  /// In ru, this message translates to:
  /// **'Вы можете смотреть бесплатные серии как гость. Чтобы получать монеты, сохранять историю и избранное, пользоваться ВИП, войдите или зарегистрируйтесь по электронной почте.'**
  String get consentIntro;

  /// Required checkbox on the consent screen (152-FZ art. 9)
  ///
  /// In ru, this message translates to:
  /// **'Я даю согласие на обработку персональных данных'**
  String get consentPd;

  /// The part of consentPd that opens the consent text; must appear in consentPd exactly
  ///
  /// In ru, this message translates to:
  /// **'обработку персональных данных'**
  String get consentPdLink;

  /// Optional checkbox on the consent screen (newsletters, 38-FZ art. 18)
  ///
  /// In ru, this message translates to:
  /// **'Я согласен(на) получать новости и специальные предложения'**
  String get consentMarketing;

  /// No description provided for @consentRequiredHint.
  ///
  /// In ru, this message translates to:
  /// **'Чтобы продолжить, отметьте согласие на обработку персональных данных'**
  String get consentRequiredHint;

  /// Button of the consent screen; the consent text and the terms name this exact wording
  ///
  /// In ru, this message translates to:
  /// **'Принять и продолжить'**
  String get consentContinue;

  /// Consent screen shown again for an existing account after the website published a new version of the consent text
  ///
  /// In ru, this message translates to:
  /// **'Мы обновили текст согласия на обработку персональных данных. Чтобы продолжить просмотр, ознакомьтесь с ним и подтвердите согласие ещё раз. Ваш аккаунт, «Мой список» и история просмотра сохранятся.'**
  String get consentUpdatedIntro;

  /// No description provided for @menuMarketing.
  ///
  /// In ru, this message translates to:
  /// **'Получать новости и специальные предложения'**
  String get menuMarketing;

  /// No description provided for @marketingSavedLater.
  ///
  /// In ru, this message translates to:
  /// **'Нет связи с сервером: изменение сохранится при следующем запуске'**
  String get marketingSavedLater;

  /// No description provided for @menuWithdrawConsent.
  ///
  /// In ru, this message translates to:
  /// **'Отозвать согласие на обработку данных'**
  String get menuWithdrawConsent;

  /// No description provided for @withdrawConsentTitle.
  ///
  /// In ru, this message translates to:
  /// **'Отозвать согласие?'**
  String get withdrawConsentTitle;

  /// No description provided for @withdrawConsentBody.
  ///
  /// In ru, this message translates to:
  /// **'Без согласия на обработку персональных данных сервис не может работать. Мы удалим аккаунт {email} и его данные ({data}) в течение 30 дней, а приложение вернётся к экрану согласия. Если передумаете до удаления, дайте согласие снова, войдите и отмените удаление в профиле.'**
  String withdrawConsentBody(String email, String data);

  /// No description provided for @withdrawConsentAction.
  ///
  /// In ru, this message translates to:
  /// **'Отозвать и удалить'**
  String get withdrawConsentAction;

  /// No description provided for @withdrawConsentGuestBody.
  ///
  /// In ru, this message translates to:
  /// **'Без согласия на обработку персональных данных сервис не может работать. Приложение вернётся к экрану согласия.'**
  String get withdrawConsentGuestBody;

  /// No description provided for @withdrawConsentGuestAction.
  ///
  /// In ru, this message translates to:
  /// **'Отозвать'**
  String get withdrawConsentGuestAction;

  /// No description provided for @consentWithdrawn.
  ///
  /// In ru, this message translates to:
  /// **'Согласие отозвано'**
  String get consentWithdrawn;

  /// No description provided for @consentWithdrawnAccount.
  ///
  /// In ru, this message translates to:
  /// **'Согласие отозвано. Аккаунт будет удалён в течение 30 дней'**
  String get consentWithdrawnAccount;

  /// Season badge on drama covers and the season switcher in the player
  ///
  /// In ru, this message translates to:
  /// **'Сезон {number}'**
  String seasonNumber(int number);

  /// Shown when the last episode of a season has finished
  ///
  /// In ru, this message translates to:
  /// **'Сезон {number} просмотрен'**
  String seasonFinished(int number);

  /// No description provided for @nextSeason.
  ///
  /// In ru, this message translates to:
  /// **'Следующий сезон'**
  String get nextSeason;

  /// Paused player info: the episode on screen and the episode count
  ///
  /// In ru, this message translates to:
  /// **'Серия {number} из {total}'**
  String episodeOfTotal(int number, int total);

  /// No description provided for @relatedDramas.
  ///
  /// In ru, this message translates to:
  /// **'Похожие сериалы'**
  String get relatedDramas;

  /// No description provided for @dramaDetails.
  ///
  /// In ru, this message translates to:
  /// **'Подробнее'**
  String get dramaDetails;

  /// Age mark of 436-FZ on drama covers and in the player corner
  ///
  /// In ru, this message translates to:
  /// **'{age}+'**
  String ageRatingMark(int age);

  /// No description provided for @adultGateTitle.
  ///
  /// In ru, this message translates to:
  /// **'Сериал для взрослых'**
  String get adultGateTitle;

  /// No description provided for @adultGateBody.
  ///
  /// In ru, this message translates to:
  /// **'Этот сериал предназначен только для зрителей старше 18 лет. Подтвердите, что вам исполнилось 18 лет.'**
  String get adultGateBody;

  /// No description provided for @adultGateConfirm.
  ///
  /// In ru, this message translates to:
  /// **'Мне исполнилось 18 лет'**
  String get adultGateConfirm;

  /// No description provided for @adultGateBack.
  ///
  /// In ru, this message translates to:
  /// **'Назад'**
  String get adultGateBack;

  /// No description provided for @settingsTitle.
  ///
  /// In ru, this message translates to:
  /// **'Настройки'**
  String get settingsTitle;

  /// No description provided for @themeSystem.
  ///
  /// In ru, this message translates to:
  /// **'Как в системе'**
  String get themeSystem;

  /// No description provided for @themeLight.
  ///
  /// In ru, this message translates to:
  /// **'Светлая тема'**
  String get themeLight;

  /// No description provided for @themeDark.
  ///
  /// In ru, this message translates to:
  /// **'Тёмная тема'**
  String get themeDark;

  /// No description provided for @walletFreeEpisodes.
  ///
  /// In ru, this message translates to:
  /// **'Бесплатные серии'**
  String get walletFreeEpisodes;

  /// No description provided for @insufficientCoins.
  ///
  /// In ru, this message translates to:
  /// **'Недостаточно монет'**
  String get insufficientCoins;

  /// No description provided for @earnDailyCoinsHint.
  ///
  /// In ru, this message translates to:
  /// **'Получайте монеты за ежедневные бонусы в профиле.'**
  String get earnDailyCoinsHint;

  /// No description provided for @reportEpisode.
  ///
  /// In ru, this message translates to:
  /// **'Сообщить о проблеме'**
  String get reportEpisode;

  /// No description provided for @reportKind.
  ///
  /// In ru, this message translates to:
  /// **'Что случилось?'**
  String get reportKind;

  /// No description provided for @reportPlayback.
  ///
  /// In ru, this message translates to:
  /// **'Видео не воспроизводится'**
  String get reportPlayback;

  /// No description provided for @reportAudio.
  ///
  /// In ru, this message translates to:
  /// **'Проблема со звуком'**
  String get reportAudio;

  /// No description provided for @reportSubtitles.
  ///
  /// In ru, this message translates to:
  /// **'Проблема с субтитрами'**
  String get reportSubtitles;

  /// No description provided for @reportWrongEpisode.
  ///
  /// In ru, this message translates to:
  /// **'Не та серия'**
  String get reportWrongEpisode;

  /// No description provided for @reportOther.
  ///
  /// In ru, this message translates to:
  /// **'Другая проблема'**
  String get reportOther;

  /// No description provided for @reportDetails.
  ///
  /// In ru, this message translates to:
  /// **'Описание'**
  String get reportDetails;

  /// No description provided for @reportDetailsHint.
  ///
  /// In ru, this message translates to:
  /// **'Что произошло? Для других проблем описание обязательно.'**
  String get reportDetailsHint;

  /// No description provided for @reportPrivacyHint.
  ///
  /// In ru, this message translates to:
  /// **'Сообщение увидит только поддержка. Не указывайте пароли и личные данные.'**
  String get reportPrivacyHint;

  /// No description provided for @reportOtherRequired.
  ///
  /// In ru, this message translates to:
  /// **'Кратко опишите проблему (до 1000 символов).'**
  String get reportOtherRequired;

  /// No description provided for @reportSend.
  ///
  /// In ru, this message translates to:
  /// **'Отправить'**
  String get reportSend;

  /// No description provided for @reportSending.
  ///
  /// In ru, this message translates to:
  /// **'Отправляем…'**
  String get reportSending;

  /// No description provided for @reportSentTitle.
  ///
  /// In ru, this message translates to:
  /// **'Сообщение отправлено'**
  String get reportSentTitle;

  /// No description provided for @reportSentBody.
  ///
  /// In ru, this message translates to:
  /// **'Спасибо! Мы проверим эту серию.'**
  String get reportSentBody;

  /// No description provided for @reportFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось отправить сообщение. Проверьте интернет и попробуйте ещё раз.'**
  String get reportFailed;

  /// No description provided for @reportRateLimited.
  ///
  /// In ru, this message translates to:
  /// **'Вы уже отправили несколько сообщений. Попробуйте позже.'**
  String get reportRateLimited;

  /// No description provided for @reportEpisodeGone.
  ///
  /// In ru, this message translates to:
  /// **'Эта серия больше недоступна.'**
  String get reportEpisodeGone;

  /// No description provided for @reportPosition.
  ///
  /// In ru, this message translates to:
  /// **'Момент в серии: {position}'**
  String reportPosition(String position);

  /// No description provided for @notificationsTitle.
  ///
  /// In ru, this message translates to:
  /// **'Уведомления'**
  String get notificationsTitle;

  /// No description provided for @notificationsHeading.
  ///
  /// In ru, this message translates to:
  /// **'Возвращайтесь за хорошим'**
  String get notificationsHeading;

  /// No description provided for @notificationsIntro.
  ///
  /// In ru, this message translates to:
  /// **'Новые сериалы, продолжение просмотра и подарки — всё в одном месте. Вы можете отключить любой тип в любой момент.'**
  String get notificationsIntro;

  /// No description provided for @notificationsEnableAll.
  ///
  /// In ru, this message translates to:
  /// **'Включить все уведомления'**
  String get notificationsEnableAll;

  /// No description provided for @notificationsRewards.
  ///
  /// In ru, this message translates to:
  /// **'Ежедневные подарки'**
  String get notificationsRewards;

  /// No description provided for @notificationsRewardsHint.
  ///
  /// In ru, this message translates to:
  /// **'Напомним забрать бонус. Если вы уже получили его в приложении, в этот день напоминания не будет.'**
  String get notificationsRewardsHint;

  /// No description provided for @notificationsRewardsGuestHint.
  ///
  /// In ru, this message translates to:
  /// **'Войдите в аккаунт, чтобы получать ежедневные бонусы и напоминания о них.'**
  String get notificationsRewardsGuestHint;

  /// No description provided for @notificationsRewardTime.
  ///
  /// In ru, this message translates to:
  /// **'Время напоминания'**
  String get notificationsRewardTime;

  /// No description provided for @notificationsLocalTime.
  ///
  /// In ru, this message translates to:
  /// **'По времени вашего телефона'**
  String get notificationsLocalTime;

  /// No description provided for @notificationsContinue.
  ///
  /// In ru, this message translates to:
  /// **'Продолжить просмотр'**
  String get notificationsContinue;

  /// No description provided for @notificationsContinueHint.
  ///
  /// In ru, this message translates to:
  /// **'Напомним о незаконченном сериале уже в этот же день, а затем через 1, 3 и 7 дней (с названием и серией, кроме 18+). Ночью не беспокоим: с 22:45 до 09:30.'**
  String get notificationsContinueHint;

  /// No description provided for @notificationsRecommendations.
  ///
  /// In ru, this message translates to:
  /// **'Новинки и рекомендации'**
  String get notificationsRecommendations;

  /// No description provided for @notificationsRecommendationsHint.
  ///
  /// In ru, this message translates to:
  /// **'Утренние премьеры, подборки на обед, вечерние хиты и сериалы перед сном.'**
  String get notificationsRecommendationsHint;

  /// No description provided for @notificationsPermissionHint.
  ///
  /// In ru, this message translates to:
  /// **'Разрешите уведомления, чтобы не пропускать новые серии и подарки. Если доступ уже запрещён, откройте настройки телефона.'**
  String get notificationsPermissionHint;

  /// No description provided for @notificationsSystemSettings.
  ///
  /// In ru, this message translates to:
  /// **'Настройки телефона'**
  String get notificationsSystemSettings;

  /// No description provided for @notificationsPrivacy.
  ///
  /// In ru, this message translates to:
  /// **'Напоминания планируются на устройстве и могут приходить как push-уведомления через службы Apple/Google. Названия сериалов 18+ на экране блокировки скрыты. Любой тип можно отключить в любое время.'**
  String get notificationsPrivacy;

  /// No description provided for @notificationsPreview.
  ///
  /// In ru, this message translates to:
  /// **'Проверить уведомления'**
  String get notificationsPreview;

  /// No description provided for @notificationsPreviewSent.
  ///
  /// In ru, this message translates to:
  /// **'Тестовое уведомление придёт примерно через 10 секунд (можно свернуть приложение).'**
  String get notificationsPreviewSent;

  /// No description provided for @notificationsError.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось настроить напоминания. Попробуйте ещё раз или перезапустите приложение.'**
  String get notificationsError;

  /// No description provided for @notificationsRewardAction.
  ///
  /// In ru, this message translates to:
  /// **'Напоминать о подарках'**
  String get notificationsRewardAction;

  /// No description provided for @notificationsOpenFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось открыть сериал. Проверьте интернет или найдите его на главной странице.'**
  String get notificationsOpenFailed;

  /// No description provided for @notificationsPromptTitle.
  ///
  /// In ru, this message translates to:
  /// **'Включить уведомления?'**
  String get notificationsPromptTitle;

  /// No description provided for @notificationsPromptBody.
  ///
  /// In ru, this message translates to:
  /// **'Будем напоминать, где вы остановились, присылать подборки на обед и вечер, а также сообщать о премьерах и подарках. Ночью с 22:45 до 09:30 не беспокоим.'**
  String get notificationsPromptBody;

  /// No description provided for @notificationsPromptAllow.
  ///
  /// In ru, this message translates to:
  /// **'Включить'**
  String get notificationsPromptAllow;

  /// No description provided for @notificationsPromptLater.
  ///
  /// In ru, this message translates to:
  /// **'Не сейчас'**
  String get notificationsPromptLater;

  /// No description provided for @notificationRewardTitle.
  ///
  /// In ru, this message translates to:
  /// **'Ваш ежедневный подарок 🎁'**
  String get notificationRewardTitle;

  /// No description provided for @notificationRewardBody.
  ///
  /// In ru, this message translates to:
  /// **'Загляните в DramaRU и заберите бонус, если ещё не получили его сегодня.'**
  String get notificationRewardBody;

  /// No description provided for @notificationContinueTitle.
  ///
  /// In ru, this message translates to:
  /// **'Продолжим историю? ▶'**
  String get notificationContinueTitle;

  /// No description provided for @notificationContinueBody.
  ///
  /// In ru, this message translates to:
  /// **'Вернитесь к сериалу — мы сохранили место, где вы остановились.'**
  String get notificationContinueBody;

  /// No description provided for @notificationContinueNamedTitle.
  ///
  /// In ru, this message translates to:
  /// **'Продолжить: «{title}» ▶'**
  String notificationContinueNamedTitle(String title);

  /// No description provided for @notificationContinueNamedBody.
  ///
  /// In ru, this message translates to:
  /// **'Мы сохранили место в {episode}-й серии — возвращайтесь к просмотру.'**
  String notificationContinueNamedBody(int episode);

  /// No description provided for @notificationContinueFollowupBody.
  ///
  /// In ru, this message translates to:
  /// **'Вы остановились на {episode}-й серии. Узнайте, что будет дальше!'**
  String notificationContinueFollowupBody(int episode);

  /// No description provided for @notificationRecoTitle.
  ///
  /// In ru, this message translates to:
  /// **'Подборка для вас ✨'**
  String get notificationRecoTitle;

  /// No description provided for @notificationRecoBody.
  ///
  /// In ru, this message translates to:
  /// **'Откройте DramaRU — подобрали для вас новый сериал.'**
  String get notificationRecoBody;

  /// No description provided for @notificationRecoNamedTitle.
  ///
  /// In ru, this message translates to:
  /// **'Советуем: «{title}» ✨'**
  String notificationRecoNamedTitle(String title);

  /// No description provided for @notificationRecoNamedBody.
  ///
  /// In ru, this message translates to:
  /// **'Захватывающая история уже ждёт вас в DramaRU — начните с 1-й серии.'**
  String get notificationRecoNamedBody;

  /// No description provided for @notificationRecoMorningTitle.
  ///
  /// In ru, this message translates to:
  /// **'Премьера дня: «{title}» 🔥'**
  String notificationRecoMorningTitle(String title);

  /// No description provided for @notificationRecoMorningBody.
  ///
  /// In ru, this message translates to:
  /// **'Короткие серии по 1–2 минуты — начните день с яркой истории!'**
  String get notificationRecoMorningBody;

  /// No description provided for @notificationRecoLunchTitle.
  ///
  /// In ru, this message translates to:
  /// **'На перерыв: «{title}» ✨'**
  String notificationRecoLunchTitle(String title);

  /// No description provided for @notificationRecoLunchBody.
  ///
  /// In ru, this message translates to:
  /// **'Идеально для обеда — включите 1-ю серию и отвлекитесь от дел!'**
  String get notificationRecoLunchBody;

  /// No description provided for @notificationRecoDinnerTitle.
  ///
  /// In ru, this message translates to:
  /// **'Хит вечера: «{title}» 🔥'**
  String notificationRecoDinnerTitle(String title);

  /// No description provided for @notificationRecoDinnerBody.
  ///
  /// In ru, this message translates to:
  /// **'Эту драму сейчас смотрят все — начните с 1-й серии за ужином!'**
  String get notificationRecoDinnerBody;

  /// No description provided for @notificationRecoBedtimeTitle.
  ///
  /// In ru, this message translates to:
  /// **'Перед сном: «{title}» 🌙'**
  String notificationRecoBedtimeTitle(String title);

  /// No description provided for @notificationRecoBedtimeBody.
  ///
  /// In ru, this message translates to:
  /// **'Осторожно, затягивает с первой минуты! Посмотрите 1-ю серию перед сном.'**
  String get notificationRecoBedtimeBody;

  /// No description provided for @notificationContinueSameDayBody.
  ///
  /// In ru, this message translates to:
  /// **'Интрига на самом интересном месте! Ждём вас в {episode}-й серии.'**
  String notificationContinueSameDayBody(int episode);

  /// No description provided for @notificationPreviewTitle.
  ///
  /// In ru, this message translates to:
  /// **'Уведомления работают 🔔'**
  String get notificationPreviewTitle;

  /// No description provided for @notificationPreviewBody.
  ///
  /// In ru, this message translates to:
  /// **'Здесь будут появляться выбранные вами напоминания DramaRU.'**
  String get notificationPreviewBody;

  /// No description provided for @captureBlockedTitle.
  ///
  /// In ru, this message translates to:
  /// **'Просмотр приостановлен'**
  String get captureBlockedTitle;

  /// No description provided for @captureBlockedBody.
  ///
  /// In ru, this message translates to:
  /// **'Остановите запись или трансляцию экрана, чтобы продолжить.'**
  String get captureBlockedBody;

  /// No description provided for @captureCheckingTitle.
  ///
  /// In ru, this message translates to:
  /// **'Защита экрана'**
  String get captureCheckingTitle;

  /// No description provided for @captureUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось включить защиту экрана. Повторите попытку.'**
  String get captureUnavailable;

  /// No description provided for @dramaFinished.
  ///
  /// In ru, this message translates to:
  /// **'Вы посмотрели все серии!'**
  String get dramaFinished;

  /// No description provided for @dramaReplay.
  ///
  /// In ru, this message translates to:
  /// **'Смотреть сначала'**
  String get dramaReplay;

  /// No description provided for @relatedDramasEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Других доступных сериалов пока нет.'**
  String get relatedDramasEmpty;

  /// No description provided for @relatedDramasFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить рекомендации.'**
  String get relatedDramasFailed;

  /// No description provided for @accountManageOnWebsite.
  ///
  /// In ru, this message translates to:
  /// **'Управление аккаунтом на {domain}'**
  String accountManageOnWebsite(String domain);

  /// No description provided for @accountLinkUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Ссылка управления аккаунтом сейчас недоступна. Повторите попытку позже.'**
  String get accountLinkUnavailable;

  /// No description provided for @vipRefreshStatus.
  ///
  /// In ru, this message translates to:
  /// **'Обновить статус доступа'**
  String get vipRefreshStatus;

  /// No description provided for @recoGenresTitle.
  ///
  /// In ru, this message translates to:
  /// **'Что вам нравится?'**
  String get recoGenresTitle;

  /// No description provided for @recoGenresHint.
  ///
  /// In ru, this message translates to:
  /// **'Выберите до 5 жанров. Вы сможете изменить выбор в профиле.'**
  String get recoGenresHint;

  /// No description provided for @recoSave.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить'**
  String get recoSave;

  /// No description provided for @recoSkip.
  ///
  /// In ru, this message translates to:
  /// **'Пропустить'**
  String get recoSkip;

  /// No description provided for @recoForYou.
  ///
  /// In ru, this message translates to:
  /// **'Для вас'**
  String get recoForYou;

  /// No description provided for @recoSettingsTitle.
  ///
  /// In ru, this message translates to:
  /// **'Персональные рекомендации'**
  String get recoSettingsTitle;

  /// No description provided for @recoSettingsHint.
  ///
  /// In ru, this message translates to:
  /// **'Подбираем сериалы по вашим просмотрам, списку и любимым жанрам.'**
  String get recoSettingsHint;

  /// No description provided for @recoSavedLater.
  ///
  /// In ru, this message translates to:
  /// **'Изменение сохранено на устройстве и будет отправлено при подключении.'**
  String get recoSavedLater;

  /// No description provided for @recoDisclosure.
  ///
  /// In ru, this message translates to:
  /// **'В Сервисе применяются рекомендательные технологии'**
  String get recoDisclosure;

  /// No description provided for @recoEditGenres.
  ///
  /// In ru, this message translates to:
  /// **'Любимые жанры'**
  String get recoEditGenres;

  /// No description provided for @recoDocuments.
  ///
  /// In ru, this message translates to:
  /// **'Документы'**
  String get recoDocuments;

  /// No description provided for @guestViewOnlyHint.
  ///
  /// In ru, this message translates to:
  /// **'Гостям доступны бесплатные серии. Войдите или зарегистрируйтесь, чтобы получать монеты, сохранять историю и избранное, пользоваться ВИП.'**
  String get guestViewOnlyHint;

  /// No description provided for @unlockPriceChanged.
  ///
  /// In ru, this message translates to:
  /// **'Цена изменилась. Проверьте новую цену и нажмите ещё раз.'**
  String get unlockPriceChanged;

  /// No description provided for @feedNotInterested.
  ///
  /// In ru, this message translates to:
  /// **'Не интересно'**
  String get feedNotInterested;

  /// No description provided for @feedNotInterestedDone.
  ///
  /// In ru, this message translates to:
  /// **'Покажем меньше похожего'**
  String get feedNotInterestedDone;

  /// No description provided for @episodeEndSettingTitle.
  ///
  /// In ru, this message translates to:
  /// **'После окончания видео'**
  String get episodeEndSettingTitle;

  /// No description provided for @episodeEndNext.
  ///
  /// In ru, this message translates to:
  /// **'Следующая серия'**
  String get episodeEndNext;

  /// No description provided for @episodeEndNextHint.
  ///
  /// In ru, this message translates to:
  /// **'Автоматически открывать следующую серию'**
  String get episodeEndNextHint;

  /// No description provided for @episodeEndReplay.
  ///
  /// In ru, this message translates to:
  /// **'Повторить видео'**
  String get episodeEndReplay;

  /// No description provided for @episodeEndReplayHint.
  ///
  /// In ru, this message translates to:
  /// **'Воспроизводить просмотренное видео заново'**
  String get episodeEndReplayHint;

  /// No description provided for @autoUnlockDialogTitle.
  ///
  /// In ru, this message translates to:
  /// **'Серия {number} закрыта'**
  String autoUnlockDialogTitle(int number);

  /// No description provided for @autoUnlockPromptBody.
  ///
  /// In ru, this message translates to:
  /// **'Открыть серию {number} за {price, plural, one{{price} монету} few{{price} монеты} many{{price} монет} other{{price} монеты}}? Ваш баланс: {balance}.'**
  String autoUnlockPromptBody(int number, int price, int balance);

  /// No description provided for @autoUnlockInsufficientBody.
  ///
  /// In ru, this message translates to:
  /// **'Для открытия серии нужно {price, plural, one{{price} монета} few{{price} монеты} many{{price} монет} other{{price} монеты}}, у вас {balance}.'**
  String autoUnlockInsufficientBody(int price, int balance);

  /// No description provided for @autoUnlockGuestBody.
  ///
  /// In ru, this message translates to:
  /// **'Войдите в аккаунт, чтобы открыть серию за монеты и продолжить просмотр.'**
  String get autoUnlockGuestBody;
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
      <String>['ru'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'ru':
      return AppLocalizationsRu();
  }

  throw FlutterError(
      'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
      'an issue with the localizations generation tool. Please file an issue '
      'on GitHub with a reproducible sample app and the gen-l10n configuration '
      'that was used.');
}
