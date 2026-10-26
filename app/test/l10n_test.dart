// Russian texts from app_ru.arb: plural forms, dates and numbers.
//   flutter test test/l10n_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';

void main() {
  final l10n = lookupAppLocalizations(appLocale);

  setUpAll(() => initializeDateFormatting('ru'));

  test('coins: монета / монеты / монет', () {
    expect(l10n.coins(1), '1 монета');
    expect(l10n.coins(3), '3 монеты');
    expect(l10n.coins(5), '5 монет');
    expect(l10n.coins(11), '11 монет');
    expect(l10n.coins(21), '21 монета');
    expect(l10n.coins(0), '0 монет');
    // thousands are grouped with a no-break space
    expect(l10n.coins(1190), '1\u00a0190 монет');
    expect(l10n.unlockPay(1, 300), 'Открыть за 1 монету (у вас 300)');
    expect(l10n.unlockPay(120, 90), 'Открыть за 120 монет (у вас 90)');
    expect(l10n.checkinClaim(2), 'Забрать +2 монеты');
    expect(l10n.purchaseCoinsCredited(1), 'Начислена 1 монета');
    expect(l10n.purchaseCoinsCredited(690), 'Начислено 690 монет');
    expect(l10n.transactionAmount('−', 10), '−10 монет');
  });

  test('episodes and other counters', () {
    expect(l10n.episodeNumber(4), 'Серия 4');
    expect(l10n.episodesCount(1), '1 серия');
    expect(l10n.episodesCount(2), '2 серии');
    expect(l10n.episodesCount(12), '12 серий');
    expect(l10n.seriesTotal(24), 'Всего 24 серии');
    expect(l10n.unlockNextEpisodes(10), 'Следующие 10 серий');
    expect(l10n.unlockSuccess(1), 'Открыта 1 серия');
    expect(l10n.commentsCount(3), '3 комментария');
    expect(l10n.checkinStreak(5), '5 дней подряд');
  });

  test('brand, ВИП and seasons', () {
    expect(l10n.appTitle, 'DramaRU');
    // 168-FZ: no Latin "VIP"; the non-breaking hyphen stays
    expect(l10n.vipOnlyEpisode, 'Эта серия доступна с ВИП\u2011доступом');
    expect(l10n.walletVip, 'ВИП');
    expect(l10n.accountEmailLabel, 'Электронная почта');
    expect(l10n.seasonNumber(2), 'Сезон 2');
    expect(l10n.seasonFinished(1), 'Сезон 1 просмотрен');
    expect(l10n.ageConfirm16,
        'Продолжая, вы подтверждаете, что вам исполнилось 16\u00a0лет');
    expect(l10n.consentPd, contains(l10n.consentPdLink));
  });

  test('age marks', () {
    expect(l10n.ageRatingMark(16), '16+');
    expect(l10n.ageRatingMark(0), '0+');
    expect(l10n.adultGateConfirm, 'Мне исполнилось 18\u00a0лет');
    final adult = DramaMeta.fromJson({'drama_id': 'a', 'age_rating': 18});
    expect(adult.ageRating, 18);
    expect(adult.isAdult, isTrue);
    expect(DramaMeta.fromJson({'age_rating': 16}).isAdult, isFalse);
    // an older server sends no rating: no mark, no question
    expect(DramaMeta.fromJson({}).ageRating, isNull);
    expect(DramaMeta.fromJson({}).isAdult, isFalse);
  });

  test('compact numbers, dates', () {
    expect(l10n.compactCount(950), '950');
    expect(l10n.compactCount(1234), '1,2\u00a0тыс.');
    expect(l10n.compactCount(1972), '2\u00a0тыс.');
    expect(l10n.compactCount(12345), '12,3\u00a0тыс.');
    expect(l10n.compactCount(125000), '125\u00a0тыс.');
    expect(l10n.compactCount(125100), '125\u00a0тыс.');
    expect(l10n.compactCount(1250000), '1,3\u00a0млн');
    expect(l10n.playbackSpeedValue(1.5), '1,5×');
    expect(l10n.playbackSpeedValue(1.0), '1×');
    final date = DateTime(2026, 11, 3, 9, 5);
    expect(l10n.vipUntil(date), 'до 03.11.2026');
    expect(l10n.storeVipUntil(date), 'ВИП до 03.11.2026');
    expect(l10n.transactionTime(date), '03.11.2026, 09:05');
  });
}
