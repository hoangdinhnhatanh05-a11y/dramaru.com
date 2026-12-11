// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Russian (`ru`).
class AppLocalizationsRu extends AppLocalizations {
  AppLocalizationsRu([String locale = 'ru']) : super(locale);

  @override
  String get appTitle => 'DramaRU';

  @override
  String get cancel => 'Отмена';

  @override
  String get close => 'Закрыть';

  @override
  String get delete => 'Удалить';

  @override
  String get retry => 'Повторить';

  @override
  String get loading => 'Загрузка…';

  @override
  String get loadFailed => 'Не удалось загрузить';

  @override
  String get loadFailedTryLater => 'Не удалось загрузить. Попробуйте позже.';

  @override
  String get somethingWentWrong => 'Что-то пошло не так. Попробуйте позже.';

  @override
  String get signIn => 'Войти';

  @override
  String get termsOfUse => 'Пользовательское соглашение';

  @override
  String get privacyPolicy => 'Политика конфиденциальности';

  @override
  String get offer => 'Оферта';

  @override
  String shortDate(DateTime date) {
    final intl.DateFormat dateDateFormat = intl.DateFormat.yMd(localeName);
    final String dateString = dateDateFormat.format(date);

    return '$dateString';
  }

  @override
  String coins(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString монеты',
      many: '$countString монет',
      few: '$countString монеты',
      one: '$countString монета',
    );
    return '$_temp0';
  }

  @override
  String coinsWord(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'монеты',
      many: 'монет',
      few: 'монеты',
      one: 'монета',
    );
    return '$_temp0';
  }

  @override
  String episodeNumber(int number) {
    return 'Серия $number';
  }

  @override
  String episodeProgress(int number, String total) {
    return 'Серия $number/$total';
  }

  @override
  String episodeWithText(int number, String text) {
    return 'Серия $number · $text';
  }

  @override
  String episodesCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count серии',
      many: '$count серий',
      few: '$count серии',
      one: '$count серия',
    );
    return '$_temp0';
  }

  @override
  String get tabHome => 'Главная';

  @override
  String get tabFeed => 'Рекомендации';

  @override
  String get tabMyList => 'Мой список';

  @override
  String get tabProfile => 'Профиль';

  @override
  String get searchTooltip => 'Поиск';

  @override
  String get homeTabPopular => 'Выбор редакции';

  @override
  String get homeTabNew => 'Новинки';

  @override
  String get homeTabTop => 'Топ';

  @override
  String get homeTabEmpty => 'Здесь пока ничего нет';

  @override
  String get homeContinue => 'Продолжить';

  @override
  String get homeContinueHide => 'Скрыть';

  @override
  String get homeFilter => 'Жанры';

  @override
  String get homeGenresTitle => 'Жанры';

  @override
  String get homeGenresAll => 'Все сериалы';

  @override
  String get showAdultTitle => 'Показывать сериалы 18+';

  @override
  String get showAdultSubtitle => 'Только для зрителей старше 18 лет';

  @override
  String get homeLoadFailed => 'Не удалось загрузить подборки';

  @override
  String get homeOffline => 'Нет связи с сервером. Проверьте интернет';

  @override
  String get homeAutoRetry => 'Повторим загрузку автоматически';

  @override
  String badgeTop(int rank) {
    return 'ТОП-$rank';
  }

  @override
  String get badgeNew => 'Новинка';

  @override
  String get watchNow => 'Смотреть';

  @override
  String get shortDramaTag => 'Сериал';

  @override
  String get searchHint => 'Название сериала или жанр…';

  @override
  String get searchPrompt => 'Введите название сериала или жанр';

  @override
  String get searchNoResults => 'Ничего не найдено';

  @override
  String get myListTitle => 'Мой список';

  @override
  String get myListReload => 'Обновить список';

  @override
  String get myListWatching => 'Продолжить просмотр';

  @override
  String get myListWatchingEmpty =>
      'Здесь появятся сериалы, которые вы начали смотреть';

  @override
  String get myListSaved => 'Сохранённые';

  @override
  String get myListSavedEmpty =>
      'Нажмите ♡ «В список» во время просмотра, чтобы сохранить сериал здесь';

  @override
  String get favoriteAdd => 'В список';

  @override
  String get favoriteAdded => 'В списке';

  @override
  String get favoriteAddedToast => 'Добавлено в «Мой список»';

  @override
  String get favoriteRemovedToast => 'Удалено из «Моего списка»';

  @override
  String get networkLost => 'Нет подключения к интернету';

  @override
  String get networkRestored => 'Подключение восстановлено';

  @override
  String get episodeList => 'Список серий';

  @override
  String episodeListWithTotal(int count) {
    return 'Список серий · всего $count';
  }

  @override
  String wholeSeries(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count серии',
      many: '$count серий',
      few: '$count серии',
      one: '$count серия',
    );
    return 'Весь сериал · $_temp0';
  }

  @override
  String seriesTotal(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Всего $count серии',
      many: 'Всего $count серий',
      few: 'Всего $count серии',
      one: 'Всего $count серия',
    );
    return '$_temp0';
  }

  @override
  String get fullScreen => 'Во весь экран';

  @override
  String get videoPlaybackFailed => 'Не удалось воспроизвести видео';

  @override
  String get playbackSpeed => 'Скорость воспроизведения';

  @override
  String get mediaLanguageShort => 'Язык';

  @override
  String get mediaLanguageTitle => 'Озвучка и субтитры';

  @override
  String get mediaAudio => 'Озвучка';

  @override
  String get mediaSubtitles => 'Субтитры';

  @override
  String playbackSpeedValue(double speed) {
    final intl.NumberFormat speedNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String speedString = speedNumberFormat.format(speed);

    return '$speedString×';
  }

  @override
  String get videoQuality => 'Качество';

  @override
  String get videoQualityAuto => 'Авто';

  @override
  String get unlockAllSeries => 'Открыть все';

  @override
  String get unlockWithCoins => 'Открыть за монеты';

  @override
  String get watchWithVip => 'Смотреть с ВИП';

  @override
  String get vipCheckoutUnavailable => 'Оплата сейчас недоступна.';

  @override
  String get vipSignInHint =>
      'Если ВИП-доступ уже подключён, войдите в тот же аккаунт.';

  @override
  String get unlockQuoteFailed => 'Не удалось загрузить стоимость серий';

  @override
  String unlockSuccess(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Открыто $count серии',
      many: 'Открыто $count серий',
      few: 'Открыты $count серии',
      one: 'Открыта $count серия',
    );
    return '$_temp0';
  }

  @override
  String get unlockNotEnoughCoins => 'Недостаточно монет — пополните баланс';

  @override
  String get unlockFailed => 'Не удалось открыть серию';

  @override
  String unlockEpisodeTitle(int number) {
    return 'Открыть серию $number';
  }

  @override
  String unlockBalance(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString монеты',
      many: '$countString монет',
      few: '$countString монеты',
      one: '$countString монета',
    );
    return 'Баланс: $_temp0';
  }

  @override
  String unlockThisEpisode(int price) {
    String _temp0 = intl.Intl.pluralLogic(
      price,
      locale: localeName,
      other: '$price монеты',
      many: '$price монет',
      few: '$price монеты',
      one: '$price монета',
    );
    return 'Открыть серию · $_temp0';
  }

  @override
  String get unlockTopUp => 'Пополнить и открыть';

  @override
  String get unlockSeveralCheaper => 'Несколько серий — дешевле';

  @override
  String get unlockVipHint => 'ВИП‑доступ: все серии без монет';

  @override
  String get unlockSeveralTitle => 'Открыть несколько серий';

  @override
  String get unlockForever => 'Доступ навсегда';

  @override
  String get unlockNoRefund => 'Без возврата монет';

  @override
  String unlockNextEpisodes(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Следующие $count серии',
      many: 'Следующие $count серий',
      few: 'Следующие $count серии',
      one: 'Следующая $count серия',
    );
    return '$_temp0';
  }

  @override
  String get unlockWholeSeries => 'Весь сериал';

  @override
  String unlockPay(int price, int balance) {
    final intl.NumberFormat priceNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String priceString = priceNumberFormat.format(price);
    final intl.NumberFormat balanceNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String balanceString = balanceNumberFormat.format(balance);

    String _temp0 = intl.Intl.pluralLogic(
      price,
      locale: localeName,
      other: '$priceString монеты',
      many: '$priceString монет',
      few: '$priceString монеты',
      one: '$priceString монету',
    );
    return 'Открыть за $_temp0 (у вас $balanceString)';
  }

  @override
  String unlockNeedTopUp(int price, int balance) {
    final intl.NumberFormat priceNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String priceString = priceNumberFormat.format(price);
    final intl.NumberFormat balanceNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String balanceString = balanceNumberFormat.format(balance);

    return 'Пополнить: нужно $priceString, у вас $balanceString';
  }

  @override
  String discountPercent(int percent) {
    return '−$percent%';
  }

  @override
  String get vipOnlyEpisode => 'Для просмотра этой серии требуется доступ';

  @override
  String get vipOnlySignInHint =>
      'Уже открыли эту серию или подключили ВИП? Войдите в свой аккаунт.';

  @override
  String get profileGuest => 'Гость';

  @override
  String get profileNotSaved => 'Гостевой просмотр без сохранения данных';

  @override
  String get profileNotSavedCoins =>
      'Войдите, чтобы получать монеты и сохранять данные';

  @override
  String profileId(String id) {
    return 'ID $id';
  }

  @override
  String get profileSave => 'Сохранить';

  @override
  String get vipActive => 'ВИП‑доступ активен';

  @override
  String get vipInactive => 'ВИП‑доступ не активен';

  @override
  String vipUntil(DateTime date) {
    final intl.DateFormat dateDateFormat = intl.DateFormat.yMd(localeName);
    final String dateString = dateDateFormat.format(date);

    return 'до $dateString';
  }

  @override
  String get vipFreeEpisodesHint => 'Бесплатные серии доступны без ВИП';

  @override
  String get walletTopUp => 'Пополнить';

  @override
  String get walletVip => 'ВИП';

  @override
  String get walletNoVip => 'Нет ВИП';

  @override
  String get walletVipHint => 'Все серии сразу';

  @override
  String get menuCoinHistory => 'История монет';

  @override
  String get menuRestorePurchases => 'Восстановить покупки';

  @override
  String get purchasesRestored => 'Покупки восстановлены';

  @override
  String get purchasesRestoreFailed => 'Не удалось восстановить покупки';

  @override
  String get menuSignOut => 'Выйти';

  @override
  String get menuAccountManage => 'Управление аккаунтом';

  @override
  String get menuSupport => 'Написать в поддержку';

  @override
  String get menuDeleteAccount => 'Удалить аккаунт';

  @override
  String get signOutTitle => 'Выйти из аккаунта?';

  @override
  String signOutBody(String email) {
    return 'Вы сможете снова войти, указав почту $email.';
  }

  @override
  String get signedOut => 'Вы вышли из аккаунта';

  @override
  String get deleteAccountTitle => 'Удалить аккаунт?';

  @override
  String get deleteAccountDataReader =>
      'ВИП‑доступ, «Мой список» и история просмотра';

  @override
  String get deleteAccountData =>
      'монеты, ВИП‑доступ, «Мой список» и история просмотра';

  @override
  String deleteAccountGuestWarning(String data) {
    return 'Все данные гостевого аккаунта на этом устройстве ($data) будут удалены безвозвратно.';
  }

  @override
  String deleteAccountWarning(String email, String data) {
    return 'Аккаунт $email и все его данные ($data) будут удалены безвозвратно.';
  }

  @override
  String get deleteAccountStoreNote =>
      'Подписку ВИП в App Store / Google Play нужно отменить отдельно в настройках магазина.';

  @override
  String get deleteForever => 'Удалить навсегда';

  @override
  String get accountDeleted => 'Аккаунт удалён';

  @override
  String deleteAccountRequestBody(String email, String data) {
    return 'Мы удалим аккаунт $email и его данные ($data) в течение 30 дней. Вернуть их будет нельзя. Сведения об оплатах хранятся отдельно столько, сколько требует закон. Пока аккаунт не удалён, запрос можно отменить в профиле.';
  }

  @override
  String get deletionRequested => 'Запрос на удаление отправлен';

  @override
  String get deletionPendingTitle => 'Аккаунт будет удалён';

  @override
  String deletionPendingBody(DateTime date) {
    final intl.DateFormat dateDateFormat = intl.DateFormat.yMd(localeName);
    final String dateString = dateDateFormat.format(date);

    return 'Мы удалим аккаунт и его данные до $dateString. Если передумали, отмените запрос.';
  }

  @override
  String get deletionCancel => 'Отменить удаление';

  @override
  String get adultUnavailable => 'Этот сериал недоступен в приложении';

  @override
  String get updateRequiredTitle => 'Обновите приложение';

  @override
  String get updateRequiredBody =>
      'Эта версия приложения больше не поддерживается. Установите обновление, чтобы продолжить.';

  @override
  String get updateAction => 'Обновить';

  @override
  String get updateAvailable => 'Доступна новая версия приложения';

  @override
  String get maintenanceTitle => 'Идут технические работы';

  @override
  String get maintenanceBody =>
      'Сервис временно недоступен. Пожалуйста, зайдите позже.';

  @override
  String get openSourceLicenses => 'Лицензии открытого ПО';

  @override
  String get startupFailed =>
      'Не удалось запустить приложение. Проверьте подключение к интернету и попробуйте ещё раз.';

  @override
  String get deletionCanceled => 'Запрос на удаление отменён';

  @override
  String get checkinTitle => 'Ежедневный бонус';

  @override
  String checkinStreak(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days дня подряд',
      many: '$days дней подряд',
      few: '$days дня подряд',
      one: '$days день подряд',
    );
    return '$_temp0';
  }

  @override
  String checkinDay(int day) {
    return 'День $day';
  }

  @override
  String checkinClaim(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count монеты',
      many: '$count монет',
      few: '$count монеты',
      one: '$count монету',
    );
    return 'Забрать +$_temp0';
  }

  @override
  String get checkinDone => 'Бонус получен, возвращайтесь завтра';

  @override
  String checkinClaimed(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count монеты',
      many: '$count монет',
      few: '$count монеты',
      one: '$count монета',
    );
    return 'Бонус получен: +$_temp0';
  }

  @override
  String get checkinAlreadyClaimed => 'Сегодня бонус уже получен';

  @override
  String get transactionsTitle => 'История монет';

  @override
  String get transactionsLoadFailed => 'Не удалось загрузить историю';

  @override
  String get transactionsEmpty => 'Операций пока нет';

  @override
  String get transactionSignupBonus => 'Приветственный бонус';

  @override
  String get transactionCheckin => 'Ежедневный бонус';

  @override
  String get transactionPurchase => 'Покупка монет';

  @override
  String get transactionUnlock => 'Открытие серий';

  @override
  String transactionAmount(String sign, int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString монеты',
      many: '$countString монет',
      few: '$countString монеты',
      one: '$countString монета',
    );
    return '$sign$_temp0';
  }

  @override
  String transactionTime(DateTime date) {
    final intl.DateFormat dateDateFormat =
        intl.DateFormat('dd.MM.yyyy, HH:mm', localeName);
    final String dateString = dateDateFormat.format(date);

    return '$dateString';
  }

  @override
  String get storeTitle => 'Монеты и ВИП';

  @override
  String get storeBalance => 'Баланс';

  @override
  String storeVipUntil(DateTime date) {
    final intl.DateFormat dateDateFormat = intl.DateFormat.yMd(localeName);
    final String dateString = dateDateFormat.format(date);

    return 'ВИП до $dateString';
  }

  @override
  String get storeNoVip => 'Нет ВИП';

  @override
  String get storeDevNotice =>
      'Тестовый режим: покупка начисляется сразу, деньги не списываются.';

  @override
  String get storeUnavailable =>
      'Не удалось подключиться к App Store / Google Play. Попробуйте позже.';

  @override
  String get storeVipSection => 'ВИП‑доступ';

  @override
  String get storeVipSectionHint => 'Все серии без открытия за монеты';

  @override
  String get storeCoinsSection => 'Монеты';

  @override
  String get storeCoinsSectionHint => 'Открывайте серии по одной';

  @override
  String storeBonusCoins(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString монеты',
      many: '$countString монет',
      few: '$countString монеты',
      one: '$countString монета',
    );
    return '+$_temp0 в подарок';
  }

  @override
  String get storeSaveAccountReason =>
      'Войдите или зарегистрируйтесь, чтобы оформить покупку и сохранить доступ в аккаунте.';

  @override
  String get storeProductUnavailable => 'Этот пакет сейчас недоступен';

  @override
  String purchaseVipActivated(String plan) {
    return 'ВИП‑доступ активирован: $plan';
  }

  @override
  String purchaseCoinsCredited(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Начислено $countString монеты',
      many: 'Начислено $countString монет',
      few: 'Начислено $countString монеты',
      one: 'Начислена $countString монета',
    );
    return '$_temp0';
  }

  @override
  String get purchasePending =>
      'Ожидаем подтверждение оплаты. Монеты или ВИП‑доступ начислятся автоматически, как только платёж подтвердится.';

  @override
  String get purchaseFailed => 'Оплата не прошла. Попробуйте ещё раз.';

  @override
  String get purchaseTooManyOrders =>
      'Слишком много попыток оплаты. Попробуйте через несколько минут.';

  @override
  String get purchaseUnavailable =>
      'Платёжный сервис временно недоступен. Попробуйте позже.';

  @override
  String get storeIapLegal =>
      'Подписка ВИП продлевается автоматически в конце каждого периода, если не отключить автопродление не позднее чем за 24 часа до его окончания. Оплата списывается с аккаунта App Store / Google Play. Управлять подпиской и отменить её можно в настройках аккаунта магазина. Купленные монеты не возвращаются.';

  @override
  String get storeRubLegal =>
      'Оплата картой, через СБП или T-Pay на защищённой странице Т-Банка. Электронный чек придёт на почту аккаунта. ВИП‑доступ действует указанное число дней и не продлевается автоматически. Выбирая пакет, вы принимаете условия оферты.';

  @override
  String get paymentWaitingTitle => 'Ожидаем оплату';

  @override
  String get paymentWaitingBody =>
      'Завершите оплату на странице Т-Банка. Монеты или ВИП‑доступ начислятся сразу после подтверждения банка.';

  @override
  String get paymentCheck => 'Проверить оплату';

  @override
  String get accountSheetTitleSave => 'Сохранить аккаунт';

  @override
  String get accountSheetTitleLogin => 'Вход / Регистрация';

  @override
  String get accountSheetTitlePassword => 'Вход с паролем';

  @override
  String get accountSheetSubtitleSave =>
      'Привяжите электронную почту, чтобы монеты, ВИП‑доступ и «Мой список» сохранились при смене телефона.';

  @override
  String get accountSheetSubtitleSaveReader =>
      'Привяжите электронную почту, чтобы ВИП‑доступ и «Мой список» были доступны на любом устройстве.';

  @override
  String get accountSheetSubtitleLogin =>
      'Введите электронную почту — мы отправим код из 6 цифр. Если аккаунта ещё нет, он будет создан после подтверждения почты.';

  @override
  String get accountSheetSubtitlePassword =>
      'Введите электронную почту и пароль аккаунта.';

  @override
  String get accountEmailLabel => 'Электронная почта';

  @override
  String get accountPasswordLabel => 'Пароль';

  @override
  String get accountCodeLabel => 'Код из письма';

  @override
  String accountCodeSentTo(String email) {
    return 'Отправили на $email';
  }

  @override
  String get accountSendCode => 'Отправить код';

  @override
  String get accountConfirm => 'Подтвердить';

  @override
  String accountResendIn(int seconds) {
    return 'Отправить ещё раз через $seconds с';
  }

  @override
  String get accountResend => 'Отправить код ещё раз';

  @override
  String get accountChangeEmail => 'Изменить почту';

  @override
  String get accountUseCode => 'Войти по коду из письма';

  @override
  String get accountUsePassword => 'Войти с паролем';

  @override
  String get accountSaved => 'Аккаунт сохранён';

  @override
  String get accountSignedIn => 'Вы вошли в аккаунт';

  @override
  String get accountEmailTaken =>
      'Эта почта уже привязана к другому аккаунту. Нажмите «Отправить код», чтобы войти в него. Монеты и покупки гостевого аккаунта на этом устройстве не перенесутся.';

  @override
  String get accountEmailTakenReader =>
      'Эта почта уже привязана к другому аккаунту. Нажмите «Отправить код», чтобы войти в него. Данные гостевого аккаунта на этом устройстве не перенесутся.';

  @override
  String get accountEnterCode => 'Введите 6 цифр из письма';

  @override
  String get accountEnterPassword => 'Введите пароль';

  @override
  String get ageConfirm16 =>
      'Продолжая, вы подтверждаете, что вам исполнилось 16 лет';

  @override
  String get authErrorNetwork =>
      'Нет связи с сервером. Проверьте интернет и попробуйте снова.';

  @override
  String get authErrorNoAccount => 'Аккаунт с этой почтой не найден';

  @override
  String get authErrorBadCode => 'Неверный или устаревший код';

  @override
  String get authErrorBadCredentials => 'Неверная почта или пароль';

  @override
  String get authErrorEmailNotConfirmed =>
      'Почта ещё не подтверждена. Войдите по коду из письма.';

  @override
  String get authErrorBadEmail => 'Проверьте адрес электронной почты';

  @override
  String get authErrorRateLimit =>
      'Слишком много запросов. Подождите минуту и попробуйте снова.';

  @override
  String get authErrorSendFailed =>
      'Не удалось отправить код. Попробуйте позже.';

  @override
  String get authErrorSignInFailed => 'Не удалось войти. Попробуйте позже.';

  @override
  String get consentReaderIntro =>
      'Вы можете смотреть бесплатные серии как гость. Чтобы сохранять историю и избранное и пользоваться доступом своего аккаунта, войдите по электронной почте.';

  @override
  String get consentWelcome => 'Добро пожаловать!';

  @override
  String get consentIntro =>
      'Вы можете смотреть бесплатные серии как гость. Чтобы получать монеты, сохранять историю и избранное, пользоваться ВИП, войдите или зарегистрируйтесь по электронной почте.';

  @override
  String get consentPd => 'Я даю согласие на обработку персональных данных';

  @override
  String get consentPdLink => 'обработку персональных данных';

  @override
  String get consentMarketing =>
      'Я согласен(на) получать новости и специальные предложения';

  @override
  String get consentRequiredHint =>
      'Чтобы продолжить, отметьте согласие на обработку персональных данных';

  @override
  String get consentContinue => 'Принять и продолжить';

  @override
  String get consentUpdatedIntro =>
      'Мы обновили текст согласия на обработку персональных данных. Чтобы продолжить просмотр, ознакомьтесь с ним и подтвердите согласие ещё раз. Ваш аккаунт, «Мой список» и история просмотра сохранятся.';

  @override
  String get menuMarketing => 'Получать новости и специальные предложения';

  @override
  String get marketingSavedLater =>
      'Нет связи с сервером: изменение сохранится при следующем запуске';

  @override
  String get menuWithdrawConsent => 'Отозвать согласие на обработку данных';

  @override
  String get withdrawConsentTitle => 'Отозвать согласие?';

  @override
  String withdrawConsentBody(String email, String data) {
    return 'Без согласия на обработку персональных данных сервис не может работать. Мы удалим аккаунт $email и его данные ($data) в течение 30 дней, а приложение вернётся к экрану согласия. Если передумаете до удаления, дайте согласие снова, войдите и отмените удаление в профиле.';
  }

  @override
  String get withdrawConsentAction => 'Отозвать и удалить';

  @override
  String get withdrawConsentGuestBody =>
      'Без согласия на обработку персональных данных сервис не может работать. Приложение вернётся к экрану согласия.';

  @override
  String get withdrawConsentGuestAction => 'Отозвать';

  @override
  String get consentWithdrawn => 'Согласие отозвано';

  @override
  String get consentWithdrawnAccount =>
      'Согласие отозвано. Аккаунт будет удалён в течение 30 дней';

  @override
  String seasonNumber(int number) {
    return 'Сезон $number';
  }

  @override
  String seasonFinished(int number) {
    return 'Сезон $number просмотрен';
  }

  @override
  String get nextSeason => 'Следующий сезон';

  @override
  String episodeOfTotal(int number, int total) {
    return 'Серия $number из $total';
  }

  @override
  String get relatedDramas => 'Похожие сериалы';

  @override
  String get dramaDetails => 'Подробнее';

  @override
  String ageRatingMark(int age) {
    return '$age+';
  }

  @override
  String get adultGateTitle => 'Сериал для взрослых';

  @override
  String get adultGateBody =>
      'Этот сериал предназначен только для зрителей старше 18 лет. Подтвердите, что вам исполнилось 18 лет.';

  @override
  String get adultGateConfirm => 'Мне исполнилось 18 лет';

  @override
  String get adultGateBack => 'Назад';

  @override
  String get settingsTitle => 'Настройки';

  @override
  String get themeSystem => 'Как в системе';

  @override
  String get themeLight => 'Светлая тема';

  @override
  String get themeDark => 'Тёмная тема';

  @override
  String get walletFreeEpisodes => 'Бесплатные серии';

  @override
  String get insufficientCoins => 'Недостаточно монет';

  @override
  String get earnDailyCoinsHint =>
      'Получайте монеты за ежедневные бонусы в профиле.';

  @override
  String get reportEpisode => 'Сообщить о проблеме';

  @override
  String get reportKind => 'Что случилось?';

  @override
  String get reportPlayback => 'Видео не воспроизводится';

  @override
  String get reportAudio => 'Проблема со звуком';

  @override
  String get reportSubtitles => 'Проблема с субтитрами';

  @override
  String get reportWrongEpisode => 'Не та серия';

  @override
  String get reportOther => 'Другая проблема';

  @override
  String get reportDetails => 'Описание';

  @override
  String get reportDetailsHint =>
      'Что произошло? Для других проблем описание обязательно.';

  @override
  String get reportPrivacyHint =>
      'Сообщение увидит только поддержка. Не указывайте пароли и личные данные.';

  @override
  String get reportOtherRequired =>
      'Кратко опишите проблему (до 1000 символов).';

  @override
  String get reportSend => 'Отправить';

  @override
  String get reportSending => 'Отправляем…';

  @override
  String get reportSentTitle => 'Сообщение отправлено';

  @override
  String get reportSentBody => 'Спасибо! Мы проверим эту серию.';

  @override
  String get reportFailed =>
      'Не удалось отправить сообщение. Проверьте интернет и попробуйте ещё раз.';

  @override
  String get reportRateLimited =>
      'Вы уже отправили несколько сообщений. Попробуйте позже.';

  @override
  String get reportEpisodeGone => 'Эта серия больше недоступна.';

  @override
  String reportPosition(String position) {
    return 'Момент в серии: $position';
  }

  @override
  String get notificationsTitle => 'Уведомления';

  @override
  String get notificationsHeading => 'Возвращайтесь за хорошим';

  @override
  String get notificationsIntro =>
      'Новые сериалы, продолжение просмотра и подарки — всё в одном месте. Вы можете отключить любой тип в любой момент.';

  @override
  String get notificationsEnableAll => 'Включить все уведомления';

  @override
  String get notificationsRewards => 'Ежедневные подарки';

  @override
  String get notificationsRewardsHint =>
      'Напомним забрать бонус. Если вы уже получили его в приложении, в этот день напоминания не будет.';

  @override
  String get notificationsRewardsGuestHint =>
      'Войдите в аккаунт, чтобы получать ежедневные бонусы и напоминания о них.';

  @override
  String get notificationsRewardTime => 'Время напоминания';

  @override
  String get notificationsLocalTime => 'По времени вашего телефона';

  @override
  String get notificationsContinue => 'Продолжить просмотр';

  @override
  String get notificationsContinueHint =>
      'Напомним о незаконченном сериале уже в этот же день, а затем через 1, 3 и 7 дней (с названием и серией, кроме 18+). Ночью не беспокоим: с 22:45 до 09:30.';

  @override
  String get notificationsRecommendations => 'Новинки и рекомендации';

  @override
  String get notificationsRecommendationsHint =>
      'Утренние премьеры, подборки на обед, вечерние хиты и сериалы перед сном.';

  @override
  String get notificationsPermissionHint =>
      'Разрешите уведомления, чтобы не пропускать новые серии и подарки. Если доступ уже запрещён, откройте настройки телефона.';

  @override
  String get notificationsSystemSettings => 'Настройки телефона';

  @override
  String get notificationsPrivacy =>
      'Напоминания планируются на устройстве и могут приходить как push-уведомления через службы Apple/Google. Названия сериалов 18+ на экране блокировки скрыты. Любой тип можно отключить в любое время.';

  @override
  String get notificationsPreview => 'Проверить уведомления';

  @override
  String get notificationsPreviewSent =>
      'Тестовое уведомление придёт примерно через 10 секунд (можно свернуть приложение).';

  @override
  String get notificationsError =>
      'Не удалось настроить напоминания. Попробуйте ещё раз или перезапустите приложение.';

  @override
  String get notificationsRewardAction => 'Напоминать о подарках';

  @override
  String get notificationsOpenFailed =>
      'Не удалось открыть сериал. Проверьте интернет или найдите его на главной странице.';

  @override
  String get notificationsPromptTitle => 'Включить уведомления?';

  @override
  String get notificationsPromptBody =>
      'Будем напоминать, где вы остановились, присылать подборки на обед и вечер, а также сообщать о премьерах и подарках. Ночью с 22:45 до 09:30 не беспокоим.';

  @override
  String get notificationsPromptAllow => 'Включить';

  @override
  String get notificationsPromptLater => 'Не сейчас';

  @override
  String get notificationRewardTitle => 'Ваш ежедневный подарок 🎁';

  @override
  String get notificationRewardBody =>
      'Загляните в DramaRU и заберите бонус, если ещё не получили его сегодня.';

  @override
  String get notificationContinueTitle => 'Продолжим историю? ▶';

  @override
  String get notificationContinueBody =>
      'Вернитесь к сериалу — мы сохранили место, где вы остановились.';

  @override
  String notificationContinueNamedTitle(String title) {
    return 'Продолжить: «$title» ▶';
  }

  @override
  String notificationContinueNamedBody(int episode) {
    return 'Мы сохранили место в $episode-й серии — возвращайтесь к просмотру.';
  }

  @override
  String notificationContinueFollowupBody(int episode) {
    return 'Вы остановились на $episode-й серии. Узнайте, что будет дальше!';
  }

  @override
  String get notificationRecoTitle => 'Подборка для вас ✨';

  @override
  String get notificationRecoBody =>
      'Откройте DramaRU — подобрали для вас новый сериал.';

  @override
  String notificationRecoNamedTitle(String title) {
    return 'Советуем: «$title» ✨';
  }

  @override
  String get notificationRecoNamedBody =>
      'Захватывающая история уже ждёт вас в DramaRU — начните с 1-й серии.';

  @override
  String notificationRecoMorningTitle(String title) {
    return 'Премьера дня: «$title» 🔥';
  }

  @override
  String get notificationRecoMorningBody =>
      'Короткие серии по 1–2 минуты — начните день с яркой истории!';

  @override
  String notificationRecoLunchTitle(String title) {
    return 'На перерыв: «$title» ✨';
  }

  @override
  String get notificationRecoLunchBody =>
      'Идеально для обеда — включите 1-ю серию и отвлекитесь от дел!';

  @override
  String notificationRecoDinnerTitle(String title) {
    return 'Хит вечера: «$title» 🔥';
  }

  @override
  String get notificationRecoDinnerBody =>
      'Эту драму сейчас смотрят все — начните с 1-й серии за ужином!';

  @override
  String notificationRecoBedtimeTitle(String title) {
    return 'Перед сном: «$title» 🌙';
  }

  @override
  String get notificationRecoBedtimeBody =>
      'Осторожно, затягивает с первой минуты! Посмотрите 1-ю серию перед сном.';

  @override
  String notificationContinueSameDayBody(int episode) {
    return 'Интрига на самом интересном месте! Ждём вас в $episode-й серии.';
  }

  @override
  String get notificationPreviewTitle => 'Уведомления работают 🔔';

  @override
  String get notificationPreviewBody =>
      'Здесь будут появляться выбранные вами напоминания DramaRU.';

  @override
  String get captureBlockedTitle => 'Просмотр приостановлен';

  @override
  String get captureBlockedBody =>
      'Остановите запись или трансляцию экрана, чтобы продолжить.';

  @override
  String get captureCheckingTitle => 'Защита экрана';

  @override
  String get captureUnavailable =>
      'Не удалось включить защиту экрана. Повторите попытку.';

  @override
  String get dramaFinished => 'Вы посмотрели все серии!';

  @override
  String get dramaReplay => 'Смотреть сначала';

  @override
  String get relatedDramasEmpty => 'Других доступных сериалов пока нет.';

  @override
  String get relatedDramasFailed => 'Не удалось загрузить рекомендации.';

  @override
  String accountManageOnWebsite(String domain) {
    return 'Управление аккаунтом на $domain';
  }

  @override
  String get accountLinkUnavailable =>
      'Ссылка управления аккаунтом сейчас недоступна. Повторите попытку позже.';

  @override
  String get vipRefreshStatus => 'Обновить статус доступа';

  @override
  String get recoGenresTitle => 'Что вам нравится?';

  @override
  String get recoGenresHint =>
      'Выберите до 5 жанров. Вы сможете изменить выбор в профиле.';

  @override
  String get recoSave => 'Сохранить';

  @override
  String get recoSkip => 'Пропустить';

  @override
  String get recoForYou => 'Для вас';

  @override
  String get recoSettingsTitle => 'Персональные рекомендации';

  @override
  String get recoSettingsHint =>
      'Подбираем сериалы по вашим просмотрам, списку и любимым жанрам.';

  @override
  String get recoSavedLater =>
      'Изменение сохранено на устройстве и будет отправлено при подключении.';

  @override
  String get recoDisclosure =>
      'В Сервисе применяются рекомендательные технологии';

  @override
  String get recoEditGenres => 'Любимые жанры';

  @override
  String get recoDocuments => 'Документы';

  @override
  String get guestViewOnlyHint =>
      'Гостям доступны бесплатные серии. Войдите или зарегистрируйтесь, чтобы получать монеты, сохранять историю и избранное, пользоваться ВИП.';

  @override
  String get unlockPriceChanged =>
      'Цена изменилась. Проверьте новую цену и нажмите ещё раз.';

  @override
  String get feedNotInterested => 'Не интересно';

  @override
  String get feedNotInterestedDone => 'Покажем меньше похожего';

  @override
  String get episodeEndSettingTitle => 'После окончания видео';

  @override
  String get episodeEndNext => 'Следующая серия';

  @override
  String get episodeEndNextHint => 'Автоматически открывать следующую серию';

  @override
  String get episodeEndReplay => 'Повторить видео';

  @override
  String get episodeEndReplayHint =>
      'Воспроизводить просмотренное видео заново';

  @override
  String autoUnlockDialogTitle(int number) {
    return 'Серия $number закрыта';
  }

  @override
  String autoUnlockPromptBody(int number, int price, int balance) {
    String _temp0 = intl.Intl.pluralLogic(
      price,
      locale: localeName,
      other: '$price монеты',
      many: '$price монет',
      few: '$price монеты',
      one: '$price монету',
    );
    return 'Открыть серию $number за $_temp0? Ваш баланс: $balance.';
  }

  @override
  String autoUnlockInsufficientBody(int price, int balance) {
    String _temp0 = intl.Intl.pluralLogic(
      price,
      locale: localeName,
      other: '$price монеты',
      many: '$price монет',
      few: '$price монеты',
      one: '$price монета',
    );
    return 'Для открытия серии нужно $_temp0, у вас $balance.';
  }

  @override
  String get autoUnlockGuestBody =>
      'Войдите в аккаунт, чтобы открыть серию за монеты и продолжить просмотр.';
}
