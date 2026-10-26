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

  AppLifecycleListener? _lifecycleListener;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _tabController.addListener(() {
      _curIndex = _tabController.index;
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
    _lifecycleListener = AppLifecycleListener(
        onResume: () => account.refreshWallet().catchError((_) {}));
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (account.vipLapsed) {
        await store.syncSubscription();
      }
      // reader mode (iOS) has no coins, so no check-in either
      if (mounted && !readerMode) {
        await showCheckinPopupIfNeeded(context);
      }
    });
  }

  updateSelectedIndex(int index) {
    _curIndex = index;
    _tabController.index = index;
    setState(() {});
  }

  @override
  void dispose() {
    _lifecycleListener?.dispose();
    _tabController.dispose();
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
                    ),
                  ),
                  const KeepAliveWrapper(
                      keepAlive: true, child: MyListPage()),
                  const KeepAliveWrapper(
                      keepAlive: true, child: ProfilePage()),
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
