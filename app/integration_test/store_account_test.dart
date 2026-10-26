// Coins and VIP bought through T-Kassa, email account (code from Mailpit),
// password sign-in of the App Store review demo account (and no password
// for anyone else), search and "Мой список",
// against the local backend:
//   - backend: npm run start && npm run functions (TKASSA_DEV_AUTOCONFIRM=true,
//     see backend/scripts/setup-local-env.sh)
//   - flutter test integration_test/store_account_test.dart -d <simulator> \
//       --dart-define-from-file=env/local.json \
//       --dart-define=TEST_SERVICE_ROLE_KEY="$(cd ../backend && npx supabase status -o env \
//         | sed -n 's/^SERVICE_ROLE_KEY="\(.*\)"$/\1/p')"
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phim_ngan_ai/main.dart' as app;
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/pages/store_page.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';

import 'helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'T-Kassa store, email account, password sign-in, search and my list',
      (tester) async {
    debugReaderModeOverride = false;
    expect(paymentProvider, PaymentProvider.tkassa,
        reason: 'run with env/local.json (PAYMENT_PROVIDER=tkassa)');
    final stamp = DateTime.now().millisecondsSinceEpoch;
    // the review demo account: email + password, a year of VIP
    final demoEmail = 'appreview$stamp@example.com';
    final demoPassword = 'Demo-$stamp-pass';
    final demoId = await createDemoAccount(demoEmail, demoPassword);

    // Only the demo account keeps a password. Nobody can set one in advance
    // for someone else's email: a public sign-up with a password, later
    // confirmed by the owner of the email with a code, never signs in with
    // that password (the owner and the attacker would share the account).
    final victimEmail = 'presignup$stamp@example.com';
    final attackerPassword = 'Attacker-$stamp-pass';
    final (signUpStatus, signUpBody) = await publicAuth(
        'signup', {'email': victimEmail, 'password': attackerPassword});
    expect(signUpStatus, 200, reason: 'public sign-up: $signUpBody');
    final victimId = (await userIdByEmail(victimEmail))!;
    addTearDown(() => deleteUser(victimId));
    await confirmEmail(victimId);
    final (passwordStatus, passwordBody) = await publicAuth(
        'token?grant_type=password',
        {'email': victimEmail, 'password': attackerPassword});
    expect(passwordStatus, 400,
        reason: 'the password from the sign-up is gone: $passwordBody');
    expect(passwordBody['error_code'], 'invalid_credentials');

    app.main();
    await waitForHome(tester);
    await openProfileAsGuest(tester);
    final startCoins = account.coins;

    // the store sells packs for rubles
    expect(find.text(l10n.coins(startCoins)), findsOneWidget);
    await tester.tap(find.byKey(const Key('profile-coins')));
    await pumpUntil(tester, () => visible(find.text(l10n.storeTitle)),
        reason: 'store page');
    expect(l10n.storeTitle, 'Монеты и ВИП');
    await pumpUntil(tester, () => visible(find.text('600')),
        reason: 'coin packs');
    expect(find.textContaining('₽'), findsWidgets);
    expect(find.text(l10n.coins(startCoins)), findsWidgets,
        reason: 'balance on the store page');
    expectRussianOnly('store');
    final storeList = find
        .descendant(
            of: find.byType(StorePage), matching: find.byType(Scrollable))
        .first;
    // payment terms: T-Bank page, receipt by email, no auto-renewal
    await tester.scrollUntilVisible(find.text(l10n.storeRubLegal), 300,
        scrollable: storeList);
    await tester.drag(storeList, const Offset(0, 2000));
    await tester.pump(const Duration(milliseconds: 500));

    // a guest saves the account by email before paying (54-FZ receipt);
    // the purchase then goes on by itself (dev autoconfirm on the backend)
    await tapText(tester, '600');
    await pumpUntil(
        tester, () => visible(find.text(l10n.accountSheetTitleSave)),
        reason: 'save account sheet before paying');
    expect(find.text(l10n.storeSaveAccountReason), findsOneWidget);
    // «электронная почта», and the 16+ statement under the button
    expect(find.text(l10n.accountEmailLabel), findsOneWidget);
    expect(l10n.accountEmailLabel, 'Электронная почта');
    expect(find.text(l10n.ageConfirm16), findsOneWidget);
    expectRussianOnly('save account sheet');
    final email = 'test$stamp@example.com';
    await signInWithEmailCode(tester, email);
    await pumpUntil(
        tester,
        () =>
            !account.isAnonymous &&
            account.email == email &&
            account.coins == startCoins + 690,
        reason: 'account saved, then coins credited by the server');

    // VIP pass (30 days, not auto-renewing); the product titles are in
    // Russian letters too (168-FZ)
    expect(find.textContaining('VIP'), findsNothing);
    await tapText(tester, 'ВИП-доступ на 30 дней');
    await pumpUntil(tester, () => account.isVip, reason: 'VIP active');
    expect(account.coins, startCoins + 690);
    await tester.drag(find.byType(ListView).first, const Offset(0, 600));
    await pumpUntil(
        tester,
        () => visible(find.text(l10n.storeVipUntil(account.vipUntil!))),
        reason: 'VIP expiry on the balance card');
    expect(find.text(l10n.coins(startCoins + 690)), findsWidgets);
    await tester.tap(find.byType(BackButton).first);
    await tester.pump(const Duration(milliseconds: 500));
    await pumpUntil(tester, () => visible(find.text(email)),
        reason: 'email shown in the profile');

    // search, open the drama, add it to "Мой список"
    await tapTab(tester, l10n.tabHome);
    await openSearch(tester);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.enterText(find.byType(TextField).first, 'миллиардер');
    await pumpUntil(tester, () => visible(find.textContaining('Миллиардер')),
        reason: 'search result');
    await tapText(tester, 'Миллиардер');
    await pumpUntil(tester, () => visible(find.text(l10n.favoriteAdd)),
        reason: 'player with the "В список" button');
    await pumpUntil(tester, anyVideoPlaying, reason: 'episode playing');
    await tester.tap(find.byKey(const Key('favorite-button')));
    await pumpUntil(tester, () => visible(find.text(l10n.favoriteAdded)),
        reason: 'added to my list');
    // VIP sees every episode unlocked: jump to episode 8 without any dialog
    for (var i = 0; i < 7; i++) {
      await tester.fling(
          find.byType(PageView).first, const Offset(0, -500), 2500);
      await tester.pump(const Duration(milliseconds: 700));
    }
    await pumpUntil(tester, () => visible(find.text(l10n.episodeNumber(8))),
        reason: 'episode 8');
    await pumpUntil(tester, anyVideoPlaying, reason: 'VIP episode playing');
    expect(find.byKey(const Key('unlock-single')), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    // the "‹ Серия 8" label at the top left closes the player
    await tester.tap(find.byKey(const Key('player-back')));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byType(BackButton).first);
    await tester.pump(const Duration(seconds: 1));

    // "Мой список" shows the drama under "Продолжить просмотр" ("Серия 8/N")
    // and "Сохранённые"
    await tapTab(tester, l10n.tabMyList);
    await pumpUntil(
        tester,
        () =>
            visible(find.textContaining(l10n.episodeProgress(8, ''))) &&
            find.textContaining('Миллиардер').evaluate().length >= 2,
        reason: 'continue watching and saved drama');
    expect(find.text(l10n.myListSaved), findsOneWidget);
    expectRussianOnly('my list');

    // sign out, then sign back in with an email code: coins and VIP come back
    final coinsBefore = account.coins;
    await tapTab(tester, l10n.tabProfile);
    await signOut(tester);
    await pumpUntil(tester, () => account.isAnonymous && !account.isVip,
        reason: 'guest again');
    await tapText(tester, l10n.signIn);
    await pumpUntil(
        tester, () => visible(find.text(l10n.accountSheetTitleLogin)),
        reason: 'login sheet');
    await signInWithEmailCode(tester, email);
    await pumpUntil(tester, () => account.isVip && account.coins == coinsBefore,
        reason: 'wallet restored after login');

    // delete the account: back to a new guest with the welcome bonus
    await tapText(tester, l10n.menuDeleteAccount);
    await tapText(tester, l10n.deleteForever);
    await pumpUntil(tester, () => account.isAnonymous && !account.isVip,
        reason: 'account deleted');

    // App Store review: "Войти" → "Войти с паролем" with the demo account
    await tapText(tester, l10n.signIn);
    await pumpUntil(tester, () => visible(find.text(l10n.accountUsePassword)),
        reason: 'password option');
    await tapText(tester, l10n.accountUsePassword);
    expect(find.text(l10n.accountSheetTitlePassword), findsOneWidget);
    await pumpUntil(tester,
        () => visible(find.byKey(const Key('account-submit')).hitTestable()),
        reason: 'password sheet settled');
    await pumpUntil(
        tester, () => visible(find.byKey(const Key('account-password'))),
        reason: 'password field');
    await tester.enterText(find.byKey(const Key('account-email')), demoEmail);
    await tester.enterText(
        find.byKey(const Key('account-password')), '$demoPassword-wrong');
    await tester.tap(find.byKey(const Key('account-submit')));
    await pumpUntil(
        tester, () => visible(find.text(l10n.authErrorBadCredentials)),
        reason: 'wrong password refused');
    await tester.enterText(
        find.byKey(const Key('account-password')), demoPassword);
    await tester.tap(find.byKey(const Key('account-submit')));
    await pumpUntil(tester,
        () => account.userId == demoId && account.isVip && !account.isAnonymous,
        reason: 'demo account signed in with VIP');
    await pumpUntil(tester, () => visible(find.text(demoEmail)),
        reason: 'demo email in the profile');
    await signOut(tester);
    await deleteUser(demoId);
  });
}
