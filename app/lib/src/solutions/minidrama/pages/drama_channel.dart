import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/pages/home_page.dart';
import 'package:phim_ngan_ai/src/pages/my_list_page.dart';
import 'package:phim_ngan_ai/src/pages/profile_page.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/service/store_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/pages/feed.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/widgets/common/keep_alive_wrapper.dart';
import 'package:flutter/services.dart';
import 'package:phim_ngan_ai/src/theme.dart';
import 'package:phim_ngan_ai/src/widgets/checkin.dart';
import 'package:phim_ngan_ai/src/widgets/notification_prompt.dart';
import 'package:phim_ngan_ai/src/service/reminder_service.dart';
import 'package:phim_ngan_ai/src/service/reminder_plan.dart';
import 'package:phim_ngan_ai/src/service/consent_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';

// Root screen: Главная · Рекомендации · Мой список · Профиль
class DramaChannelView extends StatefulWidget {
  const DramaChannelView({super.key});

  static const routeName = '/drama_channel';

  @override
  State<DramaChannelView> createState() => _DramaChannelViewState();
}

const _feedTab = 1;

class _DramaChannelViewState extends State<DramaChannelView>
    with TickerProviderStateMixin {
  late TabController _tabController;

  int _curIndex = 0;
  final _feedActive = ValueNotifier<bool>(false);

  AppLifecycleListener? _lifecycleListener;
  bool _openingReminder = false;

  @override
  void initState() {
    super.initState();
    reminders.pendingTap.addListener(_onReminderTap);
    _tabController = TabController(length: 4, vsync: this);
    _tabController.addListener(() {
      _curIndex = _tabController.index;
      _feedActive.value = _curIndex == _feedTab;
      setState(() {});
    });
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Colors.black,
      systemNavigationBarIconBrightness: Brightness.light,
    ));
    // listen for store transactions (renewals, purchases finished while the
    // app was closed) as early as possible; no-op without In-App Purchase
    store.init();
    // VIP bought on the website (or a payment confirmed later) shows up
    // when the viewer comes back to the app
    _lifecycleListener = AppLifecycleListener(onResume: () {
      account.refreshWallet().catchError((_) {});
      consent.flush().then((_) => consent.refreshRecommendations());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (account.vipLapsed) {
        await store.syncSubscription();
      }
      if (mounted && reminders.pendingTap.value != null) {
        _onReminderTap();
      } else {
        if (mounted) {
          await showNotificationPromptIfNeeded(context);
        }
        if (mounted && dailyRewardsEnabled) {
          await showCheckinPopupIfNeeded(context);
        }
      }
    });
  }

  void _onReminderTap() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _openReminder());
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _openReminder() async {
    final target = reminders.pendingTap.value;
    if (!mounted || _openingReminder || target == null) return;
    reminders.pendingTap.value = null;
    if (target.userId != account.userId ||
        consent.status != ConsentStatus.given) {
      return;
    }
    _openingReminder = true;
    try {
      Navigator.of(context).popUntil((route) => route.isFirst);
      if (target.kind == ReminderKind.preview) {
        Navigator.pushNamed(context, '/notifications');
      } else if (target.kind == ReminderKind.reward && dailyRewardsEnabled) {
        updateSelectedIndex(3);
        await showDialog<void>(
            context: context,
            builder: (context) => Dialog(
                backgroundColor: Colors.transparent,
                insetPadding: const EdgeInsets.symmetric(horizontal: 16),
                child: SingleChildScrollView(
                    child:
                        CheckinCard(onClaimed: () => Navigator.pop(context)))));
      } else if (target.kind == ReminderKind.continueWatching ||
          target.kind == ReminderKind.recommendation ||
          (target.kind == ReminderKind.campaign &&
              (target.dramaId?.isNotEmpty ?? false))) {
        // Deactivate a playing recommendation feed before opening a player.
        updateSelectedIndex(0);
        final json = await Request.rpc(
                'get_reminder_drama', {'p_drama_id': target.dramaId})
            .timeout(const Duration(seconds: 15));
        if (!mounted ||
            account.userId != target.userId ||
            consent.status != ConsentStatus.given) {
          return;
        }
        if (json is! Map<String, dynamic>) {
          throw StateError('Unavailable drama');
        }
        final drama = DramaMeta.fromJson(json);
        if (!adultContentAvailable && drama.isAdult) {
          throw StateError('Unavailable drama');
        }
        final isContinue = target.kind == ReminderKind.continueWatching;
        final saved = isContinue ? reminders.watch : null;
        Navigator.pushNamed(context, '/drama_player', arguments: {
          'dramaMeta': drama,
          'resume': isContinue,
          'order': saved?.dramaId == target.dramaId
              ? saved?.episode
              : (isContinue ? null : 1),
          'currentTime': saved?.dramaId == target.dramaId
              ? saved?.seconds
              : (isContinue ? null : 0),
        });
      } else if (target.kind == ReminderKind.campaign) {
        updateSelectedIndex(0);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.notificationsOpenFailed)));
      }
    } finally {
      _openingReminder = false;
      if (mounted && reminders.pendingTap.value != null) _onReminderTap();
    }
  }

  updateSelectedIndex(int index) {
    _curIndex = index;
    _feedActive.value = index == _feedTab;
    _tabController.index = index;
    setState(() {});
  }

  @override
  void dispose() {
    reminders.pendingTap.removeListener(_onReminderTap);
    _lifecycleListener?.dispose();
    _tabController.dispose();
    _feedActive.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;

    // the image assets (20-22 px) take the same 24 px as the Material icons,
    // so all four labels line up
    Widget icon(String name, int index) => SizedBox.square(
        dimension: 24,
        child: Center(
            child: Image.asset(
                'assets/minidrama/common/${_curIndex == index ? '${name}Select' : name}.png')));

    return Theme(
        data: appTheme,
        child: Scaffold(
            resizeToAvoidBottomInset: false,
            body: TabBarView(
                controller: _tabController,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  const KeepAliveWrapper(keepAlive: true, child: HomePage()),
                  KeepAliveWrapper(
                    keepAlive: true,
                    child: FeedView(
                      active: _curIndex == _feedTab,
                      activeListenable: _feedActive,
                    ),
                  ),
                  const KeepAliveWrapper(keepAlive: true, child: MyListPage()),
                  const KeepAliveWrapper(keepAlive: true, child: ProfilePage()),
                ]),
            bottomNavigationBar: BottomNavigationBar(
              type: BottomNavigationBarType.fixed,
              backgroundColor: Colors.black,
              selectedItemColor: Colors.white,
              unselectedItemColor: Colors.white54,
              // same size when selected: the Russian labels are long
              selectedFontSize: 12,
              unselectedFontSize: 12,
              items: [
                BottomNavigationBarItem(
                    icon: icon('home', 0), label: l10n.tabHome),
                BottomNavigationBarItem(
                    icon: icon('feed', _feedTab), label: l10n.tabFeed),
                BottomNavigationBarItem(
                    icon: Icon(_curIndex == 2
                        ? Icons.video_library
                        : Icons.video_library_outlined),
                    label: l10n.tabMyList),
                BottomNavigationBarItem(
                    icon: Icon(
                        _curIndex == 3 ? Icons.person : Icons.person_outline),
                    label: l10n.tabProfile),
              ],
              onTap: updateSelectedIndex,
              currentIndex: _curIndex,
            )));
  }
}
