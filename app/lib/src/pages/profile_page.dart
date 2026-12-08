import 'package:phim_ngan_ai/src/widgets/recommendation_settings.dart';
import 'package:phim_ngan_ai/src/pages/genre_preferences_page.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';
import 'package:flutter/material.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:loader_overlay/loader_overlay.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/widgets/account_required_prompt.dart';
import 'package:phim_ngan_ai/src/pages/consent_page.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/service/consent_service.dart';
import 'package:phim_ngan_ai/src/service/playback_settings_service.dart';
import 'package:phim_ngan_ai/src/service/store_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/avatar.dart';
import 'package:phim_ngan_ai/src/theme.dart';
import 'package:phim_ngan_ai/src/widgets/checkin.dart';
import 'package:phim_ngan_ai/src/widgets/episode_end_setting_sheet.dart';
import 'package:phim_ngan_ai/src/widgets/reader_account_link.dart';

// "Профиль": account, wallet, VIP, check-in, consents and settings.
// Rewards, wallet and purchase links follow their own feature switches.
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  // rebuilds the check-in card after an account switch
  int _generation = 0;

  // newsletter consent of the account (get_my_consents); null while loading
  // or offline
  bool? _marketing;
  bool _savingMarketing = false;
  // the account the newsletter switch was loaded for
  String? _consentsUserId;
  // deadline of this account's pending deletion request; null when none or
  // not loaded yet (requesting again returns the pending request)
  DateTime? _deletionDue;

  Future<void> _refresh() async {
    await account.refreshWallet();
    if (!mounted) return;
    setState(() => _generation++);
    await _loadMarketing();
    await _loadDeletion();
    await consent.refreshRecommendations();
  }

  Future<void> _loadDeletion() async {
    final userId = account.userId;
    if (!account.isRegistered) return;
    try {
      final due = await account.deletionDueAt();
      if (mounted && account.userId == userId) {
        setState(() => _deletionDue = due);
      }
    } catch (e) {
      // offline: the delete item stays available; filing again is idempotent
    }
  }

  Future<void> _deleteAccount() async {
    final l10n = context.l10n;
    final data =
        hasCoinFeatures ? l10n.deleteAccountData : l10n.deleteAccountDataReader;
    final warning = [
      l10n.deleteAccountRequestBody(account.email ?? '', data),
      if (store.usesStoreBilling && purchasesEnabled)
        l10n.deleteAccountStoreNote,
    ].join(' ');
    if (!await _confirm(
        l10n.deleteAccountTitle, warning, l10n.menuDeleteAccount)) {
      return;
    }
    if (!mounted) return;
    final owner = account.userId;
    final overlay = context.loaderOverlay..show();
    try {
      final due = await account.requestDeletion();
      if (mounted && account.userId == owner) {
        setState(() => _deletionDue = due);
      }
      Fluttertoast.showToast(msg: l10n.deletionRequested);
    } catch (e) {
      Fluttertoast.showToast(msg: l10n.somethingWentWrong);
    } finally {
      overlay.hide();
    }
  }

  Future<void> _cancelDeletion() async {
    final l10n = context.l10n;
    final owner = account.userId;
    final overlay = context.loaderOverlay..show();
    try {
      await account.cancelDeletion();
      if (mounted && account.userId == owner) {
        setState(() => _deletionDue = null);
      }
      Fluttertoast.showToast(msg: l10n.deletionCanceled);
    } catch (e) {
      Fluttertoast.showToast(msg: l10n.somethingWentWrong);
    } finally {
      overlay.hide();
    }
  }

  // Withdrawal of the consent to personal data processing (152-FZ art. 9
  // part 2). The service cannot run without it: a saved account is deleted
  // like «Удалить аккаунт» (a request carried out within 30 days, which the
  // owner can still cancel after consenting and signing in again); then the
  // withdrawal is recorded, this session ends and the consent screen is back.
  Future<void> _withdrawConsent() async {
    final l10n = context.l10n;
    final registered = account.isRegistered;
    final data =
        hasCoinFeatures ? l10n.deleteAccountData : l10n.deleteAccountDataReader;
    if (!await _confirm(
        l10n.withdrawConsentTitle,
        registered
            ? l10n.withdrawConsentBody(account.email ?? '', data)
            : l10n.withdrawConsentGuestBody,
        registered
            ? l10n.withdrawConsentAction
            : l10n.withdrawConsentGuestAction)) {
      return;
    }
    if (!mounted) return;
    final overlay = context.loaderOverlay..show();
    try {
      // the deletion request first: if it fails nothing is withdrawn yet
      if (registered) await account.requestDeletion();
      await consent.withdraw();
      Fluttertoast.showToast(
          msg: registered ? l10n.consentWithdrawnAccount : l10n.consentWithdrawn);
    } catch (e) {
      Fluttertoast.showToast(msg: l10n.somethingWentWrong);
    } finally {
      overlay.hide();
    }
  }

  Future<void> _loadMarketing() async {
    final userId = account.userId;
    _consentsUserId = userId;
    if (userId == null) {
      return;
    }
    try {
      final granted = await consent.marketingGranted();
      if (mounted && account.userId == userId) {
        setState(() => _marketing = granted);
      }
    } catch (e) {
      // offline: the switch stays disabled until the next refresh
    }
  }

  // Recorded at once: withdrawing the newsletter consent takes effect
  // immediately.
  Future<void> _setMarketing(bool granted) async {
    final l10n = context.l10n;
    final previous = _marketing;
    setState(() {
      _marketing = granted;
      _savingMarketing = true;
    });
    try {
      if (!await consent.setMarketing(granted)) {
        Fluttertoast.showToast(msg: l10n.marketingSavedLater);
      }
    } catch (e) {
      Fluttertoast.showToast(msg: l10n.somethingWentWrong);
      if (mounted) {
        setState(() => _marketing = previous);
      }
    } finally {
      if (mounted) {
        setState(() => _savingMarketing = false);
      }
    }
  }

  Future<void> _run(Future<void> Function() action, String done) async {
    final failed = context.l10n.somethingWentWrong;
    // Signing out replaces this account's profile before the request finishes.
    // Keep the global overlay handle so it can be dismissed after disposal.
    final overlay = context.loaderOverlay..show();
    try {
      await action();
      Fluttertoast.showToast(msg: done);
      if (mounted) setState(() => _generation++);
    } catch (e) {
      Fluttertoast.showToast(msg: failed);
    } finally {
      overlay.hide();
    }
  }

  Future<bool> _confirm(String title, String content, String action) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.l10n.cancel)),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action, style: const TextStyle(color: kAccent))),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _signOut() async {
    final l10n = context.l10n;
    if (await _confirm(l10n.signOutTitle, l10n.signOutBody(account.email ?? ''),
        l10n.menuSignOut)) {
      await _run(account.signOut, l10n.signedOut);
    }
  }

  @override
  void initState() {
    super.initState();
    _loadMarketing();
    _loadDeletion();
  }

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.of(context).padding;
    return ListenableBuilder(
      listenable: account,
      builder: (context, child) {
        if (account.userId != _consentsUserId) {
          // another account: its own newsletter choice
          _consentsUserId = account.userId;
          _marketing = null;
          _deletionDue = null;
          Future.microtask(_loadMarketing);
          Future.microtask(_loadDeletion);
        }
        return RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            padding: EdgeInsets.fromLTRB(16, padding.top + 16, 16, 24),
            children: [
              _header(),
              if (account.isRegistered && _deletionDue != null) ...[
                const SizedBox(height: 16),
                _deletionNotice(_deletionDue!),
              ],
              const SizedBox(height: 16),
              if (account.isRegistered)
                if (coinWalletEnabled) _walletRow() else _vipCard(),
              if (account.isRegistered && dailyRewardsEnabled) ...[
                const SizedBox(height: 16),
                CheckinCard(key: ValueKey(_generation)),
              ],
              const SizedBox(height: 16),
              _menu(),
            ],
          ),
        );
      },
    );
  }

  Widget _header() {
    final l10n = context.l10n;
    if (!account.isRegistered) return const AccountRequiredPrompt();
    final name = account.isAnonymous
        ? l10n.profileGuest
        : (account.email ?? account.displayName ?? '');
    return Row(children: [
      CircleAvatar(
        radius: 28,
        backgroundImage: AssetImage(getAvatarUrl(account.userId ?? '')),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Flexible(
              child: Text(name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.bold)),
            ),
            if (account.isVip) ...[
              const SizedBox(width: 6),
              const Icon(Icons.workspace_premium, color: kVipGold, size: 20),
            ],
          ]),
          const SizedBox(height: 2),
          Text(
            account.isAnonymous
                ? (hasCoinFeatures
                    ? l10n.profileNotSavedCoins
                    : l10n.profileNotSaved)
                : l10n.profileId((account.userId ?? '').substring(0, 8)),
            style: const TextStyle(color: kMuted, fontSize: 12),
          ),
        ]),
      ),
    ]);
  }

  Widget _deletionNotice(DateTime due) {
    final l10n = context.l10n;
    return Container(
      key: const Key('deletion-pending'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: kSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: kAccent),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(l10n.deletionPendingTitle,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        Text(l10n.deletionPendingBody(due),
            style: const TextStyle(color: kMuted)),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            key: const Key('deletion-cancel'),
            onPressed: _cancelDeletion,
            child: Text(l10n.deletionCancel,
                style: const TextStyle(color: kAccent)),
          ),
        ),
      ]),
    );
  }

  // VIP remains visible when the coin wallet is hidden.
  Widget _vipCard() {
    final l10n = context.l10n;
    return _WalletCard(
      key: const Key('profile-vip'),
      icon: Icons.workspace_premium,
      color: kVipGold,
      title: account.isVip ? l10n.vipActive : l10n.vipInactive,
      subtitle: account.isVip
          ? l10n.vipUntil(account.vipUntil!)
          : (purchasesEnabled ? l10n.walletVipHint : l10n.vipFreeEpisodesHint),
      onTap: purchasesEnabled
          ? () => Navigator.pushNamed(context, '/store')
          : null,
    );
  }

  Widget _walletRow() {
    final l10n = context.l10n;
    return Row(children: [
      Expanded(
        child: _WalletCard(
          key: const Key('profile-coins'),
          icon: Icons.monetization_on,
          color: kGold,
          title: l10n.coins(account.coins),
          subtitle: purchasesEnabled ? l10n.walletTopUp : l10n.menuCoinHistory,
          onTap: () => Navigator.pushNamed(
              context, purchasesEnabled ? '/store' : '/transactions'),
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: _WalletCard(
          icon: Icons.workspace_premium,
          color: kVipGold,
          title: account.isVip ? l10n.walletVip : l10n.walletNoVip,
          subtitle: account.isVip
              ? l10n.vipUntil(account.vipUntil!)
              : (purchasesEnabled
                  ? l10n.walletVipHint
                  : l10n.walletFreeEpisodes),
          onTap: purchasesEnabled
              ? () => Navigator.pushNamed(context, '/store')
              : null,
        ),
      ),
    ]);
  }

  Future<void> _editGenres() async {
    try {
      final owner = account.userId;
      final state = await Request.rpc('get_genre_prefs');
      if (!mounted || owner != account.userId) return;
      await Navigator.push(
          context,
          MaterialPageRoute<void>(
              builder: (context) => GenrePreferencesPage(
                  initial: (state['tags'] as List).cast<String>(),
                  onDone: () {
                    consent.recommendationChanges.value++;
                    Navigator.pop(context);
                  })));
    } catch (_) {
      if (mounted) Fluttertoast.showToast(msg: context.l10n.somethingWentWrong);
    }
  }

  Widget _menu() {
    final l10n = context.l10n;
    Widget item(IconData icon, String title, VoidCallback onTap,
            {Color? color}) =>
        ListTile(
          leading: Icon(icon, color: color ?? Colors.white70),
          title: Text(title, style: TextStyle(color: color)),
          trailing: const Icon(Icons.chevron_right, color: Colors.white24),
          onTap: onTap,
        );
    void open(String url) =>
        launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    return Material(
      color: kSurface,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        item(Icons.notifications_outlined, l10n.notificationsTitle,
            () => Navigator.pushNamed(context, '/notifications')),
        ListenableBuilder(
          listenable: playbackSettings,
          builder: (context, _) => ListTile(
            key: const Key('episode-end-setting'),
            leading:
                const Icon(Icons.playlist_play_outlined, color: Colors.white70),
            title: Text(l10n.episodeEndSettingTitle),
            subtitle: Text(
              playbackSettings.replayOnEnd
                  ? l10n.episodeEndReplay
                  : l10n.episodeEndNext,
              style: const TextStyle(color: Colors.white54),
            ),
            trailing: const Icon(Icons.chevron_right, color: Colors.white24),
            onTap: () => showEpisodeEndSettingSheet(context),
          ),
        ),
        if (account.isRegistered && coinWalletEnabled)
          item(Icons.receipt_long, l10n.menuCoinHistory,
              () => Navigator.pushNamed(context, '/transactions')),
        if (account.isRegistered && purchasesEnabled && store.usesStoreBilling)
          item(Icons.restore, l10n.menuRestorePurchases,
              () => _run(store.restore, l10n.purchasesRestored)),
        if (account.isRegistered)
          item(Icons.logout, l10n.menuSignOut, _signOut),
        if (account.isRegistered && readerMode) const ReaderAccountLink(),
        if (account.isRegistered) const RecommendationSettings(),
        if (account.isRegistered)
          ValueListenableBuilder<bool>(
              valueListenable: consent.recommendationsEnabled,
              builder: (_, enabled, __) => enabled
                  ? item(
                      Icons.category_outlined, l10n.recoEditGenres, _editGenres)
                  : const SizedBox.shrink()),
        if (account.isRegistered)
          SwitchListTile(
            key: const Key('marketing-switch'),
            secondary:
                const Icon(Icons.campaign_outlined, color: Colors.white70),
            title: Text(l10n.menuMarketing),
            value: _marketing ?? false,
            activeTrackColor: kAccent,
            onChanged:
                _marketing == null || _savingMarketing ? null : _setMarketing,
          ),
        Padding(
            padding: const EdgeInsets.all(16), child: Text(l10n.recoDocuments)),
        item(Icons.info_outline, l10n.recoDisclosure,
            () => openLegalPage(recommendationsUrl)),
        item(Icons.description_outlined, l10n.termsOfUse,
            () => openLegalPage(termsUrl)),
        item(Icons.privacy_tip_outlined, l10n.privacyPolicy,
            () => openLegalPage(privacyUrl)),
        item(
            Icons.mail_outline,
            l10n.menuSupport,
            () => supportEmail.isEmpty
                ? openLegalPage(supportUrl)
                : open('mailto:$supportEmail')),
        item(
            Icons.code,
            l10n.openSourceLicenses,
            () =>
                showLicensePage(context: context, applicationName: 'DramaRU')),
        // 152-FZ: the consent can be withdrawn where it was given
        item(Icons.gpp_bad_outlined, l10n.menuWithdrawConsent, _withdrawConsent,
            color: kAccent),
        // App Store 5.1.1(v) / Google Play: deletion starts in the app
        if (account.isRegistered && _deletionDue == null)
          item(Icons.delete_outline, l10n.menuDeleteAccount, _deleteAccount,
              color: kAccent),
      ]),
    );
  }
}

class _WalletCard extends StatelessWidget {
  const _WalletCard(
      {super.key,
      required this.icon,
      required this.color,
      required this.title,
      required this.subtitle,
      this.onTap});

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: kSurface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withOpacity(0.35)),
        ),
        child: Row(children: [
          Icon(icon, color: color, size: 30),
          const SizedBox(width: 10),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.bold)),
              Text(subtitle,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: color, fontSize: 12)),
            ]),
          ),
        ]),
      ),
    );
  }
}
