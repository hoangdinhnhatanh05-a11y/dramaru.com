import 'package:phim_ngan_ai/src/widgets/for_you_shelf.dart';
import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/service/age_gate_service.dart';
import 'package:phim_ngan_ai/src/service/auto_retry.dart';
import 'package:phim_ngan_ai/src/service/library_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/constants/api.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/widgets/common/coin_badge.dart';
import 'package:phim_ngan_ai/src/theme.dart';
import 'package:phim_ngan_ai/src/widgets/age_badge.dart';
import 'package:phim_ngan_ai/src/widgets/drama_grid.dart';
import 'package:phim_ngan_ai/src/widgets/season_badge.dart';

// "Главная" in the ReelShort layout: a one-row header (logo, search, ВИП or
// coins), three sorting tabs (Выбор редакции · Новинки · Топ) and a genre filter.
// Each tab has a 3-column grid of posters that loads page by page. The series the
// viewer was watching floats as a small «Продолжить» card at the bottom.
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with SingleTickerProviderStateMixin {
  static const _sorts = ['popular', 'new', 'top'];
  late final TabController _tabController =
      TabController(length: _sorts.length, vsync: this);
  String? _selectedTag;

  // a title of the catalog as the search placeholder, like ReelShort
  String? _searchPlaceholder;

  @override
  void initState() {
    super.initState();
    ageGate.addListener(_onAdultChanged);
  }

  // «Показывать сериалы 18+» changed: clear the genre filter and reload grids.
  void _onAdultChanged() {
    if (!mounted) {
      return;
    }
    setState(() => _selectedTag = null);
  }

  @override
  void dispose() {
    ageGate.removeListener(_onAdultChanged);
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _pickGenre() async {
    final picked = await showModalBottomSheet<_GenreChoice>(
      context: context,
      backgroundColor: kSurface,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _GenreSheet(selected: _selectedTag),
    );
    if (picked == null || !mounted) {
      return;
    }
    setState(() => _selectedTag = picked.tag);
  }

  String _tabLabel(BuildContext context, String sort) {
    final l10n = context.l10n;
    return switch (sort) {
      'new' => l10n.homeTabNew,
      'top' => l10n.homeTabTop,
      _ => l10n.homeTabPopular,
    };
  }

  @override
  Widget build(BuildContext context) {
    return Stack(children: [
      SafeArea(
        bottom: false,
        child: Column(children: [
          _header(context),
          _tabBar(context),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                for (final sort in _sorts)
                  _CatalogGrid(
                    key: PageStorageKey(
                        'home-$sort-$_selectedTag-${ageGate.showAdult}'),
                    sort: sort,
                    tag: _selectedTag,
                    ranked: sort == 'top',
                    onFirstPage: sort == 'popular' && _selectedTag == null
                        ? (dramas) {
                            if (_searchPlaceholder == null &&
                                dramas.isNotEmpty) {
                              setState(() =>
                                  _searchPlaceholder = dramas.first.dramaTitle);
                            }
                          }
                        : null,
                  ),
              ],
            ),
          ),
        ]),
      ),
      const Positioned(left: 12, bottom: 12, child: _ContinueCard()),
    ]);
  }

  Widget _header(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Row(children: [
        const Icon(Icons.play_circle_fill, color: kAccent, size: 26),
        const SizedBox(width: 4),
        Text(l10n.appTitle,
            style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: Colors.white)),
        const SizedBox(width: 10),
        Expanded(
          child: Container(
            height: 36,
            decoration: BoxDecoration(
              color: kSurface,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(children: [
              // the search page opens with its field focused
              Expanded(
                child: Semantics(
                  button: true,
                  label: l10n.searchTooltip,
                  child: GestureDetector(
                    key: const Key('home-search'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => Navigator.pushNamed(context, '/search'),
                    child: Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: Row(children: [
                        const Icon(Icons.search,
                            size: 18, color: Colors.white54),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(_searchPlaceholder ?? l10n.searchHint,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 14, color: Colors.white54)),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
              IconButton(
                key: const Key('home-filter'),
                tooltip: l10n.homeFilter,
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.tune,
                    size: 20,
                    color: _selectedTag != null ? kAccent : Colors.white70),
                onPressed: _pickGenre,
              ),
            ]),
          ),
        ),
        const SizedBox(width: 10),
        // Wallet visibility is independent of rewards and purchases.
        if (!coinWalletEnabled)
          ListenableBuilder(
            listenable: account,
            builder: (context, _) =>
                account.isVip ? const _VipStatus() : const SizedBox.shrink(),
          )
        else
          GestureDetector(
              onTap: () => Navigator.pushNamed(
                  context, purchasesEnabled ? '/store' : '/transactions'),
              child: const CoinBadge()),
      ]),
    );
  }

  Widget _tabBar(BuildContext context) {
    return SizedBox(
      height: 44,
      child: TabBar(
        key: const Key('home-tabs'),
        controller: _tabController,
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        labelPadding: const EdgeInsets.symmetric(horizontal: 8),
        dividerColor: Colors.transparent,
        indicatorColor: Colors.transparent,
        overlayColor: WidgetStateProperty.all(Colors.transparent),
        labelColor: Colors.white,
        unselectedLabelColor: Colors.white54,
        labelStyle: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
        unselectedLabelStyle:
            const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
        tabs: [for (final sort in _sorts) Tab(text: _tabLabel(context, sort))],
      ),
    );
  }
}

// what the genre sheet returns: a genre, or null for every series
class _GenreChoice {
  const _GenreChoice(this.tag);

  final String? tag;
}

// «Жанры»: every genre of the catalog (get_drama_genres) as chips.
class _GenreSheet extends StatefulWidget {
  const _GenreSheet({this.selected});

  final String? selected;

  @override
  State<_GenreSheet> createState() => _GenreSheetState();
}

class _GenreSheetState extends State<_GenreSheet> {
  List<String>? _genres;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _failed = false);
    try {
      final res = await Request.rpc(GET_DRAMA_GENRES,
          {'p_limit': 30, 'p_include_adult': await ageGate.includeAdult()});
      if (mounted) {
        setState(() =>
            _genres = res is List ? res.cast<String>() : const <String>[]);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _failed = true);
      }
    }
  }

  // on: asks «Мне исполнилось 18 лет» unless already confirmed here
  Future<void> _toggleAdult(bool show) async {
    final l10n = context.l10n;
    if (show && !await ageGate.isConfirmed()) {
      if (!mounted) {
        return;
      }
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          key: const Key('adult-confirm-dialog'),
          title: Text(l10n.adultGateTitle),
          content: Text(l10n.adultGateBody),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(l10n.cancel)),
            FilledButton(
                key: const Key('adult-confirm-yes'),
                onPressed: () => Navigator.pop(context, true),
                child: Text(l10n.adultGateConfirm)),
          ],
        ),
      );
      if (ok != true) {
        return;
      }
      await ageGate.confirm();
    }
    await ageGate.setShowAdult(show);
    if (mounted) {
      // the genres themselves can change (18+-only genres)
      setState(() => _genres = null);
      _load();
    }
  }

  Widget _chip(String label, String? tag) {
    final selected = widget.selected == tag;
    return ChoiceChip(
      key: Key('genre-${tag ?? 'all'}'),
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      selectedColor: kAccent,
      backgroundColor: kBackground,
      labelStyle: TextStyle(
          color: selected ? Colors.white : Colors.white70,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500),
      side: BorderSide.none,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      onSelected: (_) => Navigator.pop(context, _GenreChoice(tag)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final genres = _genres;
    return SafeArea(
      // many genres: the sheet stops below the status bar and scrolls
      child: ConstrainedBox(
        constraints:
            BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
              key: const Key('genre-sheet'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.homeGenresTitle,
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.w700)),
                // above the genres, so it never ends up off screen; never on
                // iOS (App Store 16+)
                if (adultContentAvailable)
                  ListenableBuilder(
                    listenable: ageGate,
                    builder: (context, _) => SwitchListTile(
                      key: const Key('show-adult-switch'),
                      contentPadding: EdgeInsets.zero,
                      activeThumbColor: kAccent,
                      title: Text(l10n.showAdultTitle),
                      subtitle: Text(l10n.showAdultSubtitle,
                          style: const TextStyle(color: Colors.white54)),
                      value: ageGate.showAdult,
                      onChanged: _toggleAdult,
                    ),
                  ),
                const SizedBox(height: 8),
                if (genres == null && !_failed)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_failed)
                  Center(
                    child:
                        TextButton(onPressed: _load, child: Text(l10n.retry)),
                  )
                else
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    _chip(l10n.homeGenresAll, null),
                    for (final g in genres!) _chip(g, g),
                  ]),
              ]),
        ),
      ),
    );
  }
}

class _VipStatus extends StatelessWidget {
  const _VipStatus();

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('home-vip-status'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: kVipGold),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.workspace_premium, size: 16, color: kVipGold),
        const SizedBox(width: 2),
        Text(context.l10n.walletVip,
            style: const TextStyle(
                fontSize: 13, fontWeight: FontWeight.w700, color: kVipGold)),
      ]),
    );
  }
}

// One tab: posters of get_drama_catalog, 30 at a time as the viewer scrolls.
class _CatalogGrid extends StatefulWidget {
  const _CatalogGrid(
      {super.key,
      required this.sort,
      this.tag,
      this.ranked = false,
      this.onFirstPage});

  final String sort;
  final String? tag;
  // «Топ»: the first ten carry their rank
  final bool ranked;
  final ValueChanged<List<DramaMeta>>? onFirstPage;

  @override
  State<_CatalogGrid> createState() => _CatalogGridState();
}

class _CatalogGridState extends State<_CatalogGrid>
    with AutomaticKeepAliveClientMixin {
  static const _pageSize = 30;

  final List<DramaMeta> _dramas = [];
  bool _loading = false;
  bool _done = false;
  // the last try failed; the error stays on screen while the next one runs
  bool _failed = false;
  // ...because the server could not be reached (no answer at all)
  bool _offline = false;
  // a failed page loads again by itself (timer, network back, app resumed)
  late final AutoRetry _autoRetry;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _autoRetry = AutoRetry(retry: _loadMore);
    _loadMore();
  }

  @override
  void dispose() {
    _autoRetry.dispose();
    super.dispose();
  }

  Future<void> _loadMore() async {
    if (_loading || _done) {
      return;
    }
    setState(() => _loading = true);
    try {
      final res = await Request.rpc(GET_DRAMA_CATALOG, {
        'p_sort': widget.sort,
        'p_tag': widget.tag,
        'p_offset': _dramas.length,
        'p_page_size': _pageSize,
        'p_include_adult': await ageGate.includeAdult(),
      });
      final page = res is List
          ? res
              .map((e) => DramaMeta.fromJson(e as Map<String, dynamic>))
              .toList()
          : <DramaMeta>[];
      if (!mounted) {
        return;
      }
      final first = _dramas.isEmpty;
      setState(() {
        _dramas.addAll(page);
        _done = page.length < _pageSize;
        _failed = false;
        _offline = false;
      });
      _autoRetry.succeeded();
      if (first) {
        widget.onFirstPage?.call(page);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _failed = true;
          _offline = isConnectionError(e);
        });
        _autoRetry.failed();
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _refresh() async {
    setState(() {
      _dramas.clear();
      _done = false;
    });
    await _loadMore();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = context.l10n;
    if (_dramas.isEmpty) {
      if (_failed) {
        return Center(
          key: const Key('home-load-failed'),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (_offline) ...[
                const Icon(Icons.wifi_off, color: Colors.white54, size: 32),
                const SizedBox(height: 10),
              ],
              Text(_offline ? l10n.homeOffline : l10n.homeLoadFailed,
                  textAlign: TextAlign.center),
              const SizedBox(height: 6),
              Text(l10n.homeAutoRetry,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13, color: Colors.white54)),
              const SizedBox(height: 14),
              // while a try runs (timed, network back or a tap) the button
              // turns into a spinner, so a tap visibly does something
              SizedBox(
                height: 40,
                child: _loading
                    ? const Center(
                        child: SizedBox.square(
                            key: Key('home-retrying'),
                            dimension: 24,
                            child: CircularProgressIndicator(strokeWidth: 2.5)))
                    : FilledButton(
                        key: const Key('home-retry'),
                        onPressed: _loadMore,
                        child: Text(l10n.retry)),
              ),
            ]),
          ),
        );
      }
      return Center(
        child: _loading
            ? const CircularProgressIndicator()
            : Text(l10n.homeTabEmpty,
                style: const TextStyle(color: Colors.white54)),
      );
    }
    return LayoutBuilder(builder: (context, constraints) {
      const gutter = 12.0;
      const gap = 8.0;
      final tileWidth = (constraints.maxWidth - 2 * gutter - 2 * gap) / 3;
      // 3:4 poster, two lines of title, one line of genre
      final textScale = MediaQuery.textScalerOf(context).scale(1);
      final tileHeight = tileWidth * 4 / 3 + 6 + 54 * textScale;
      return NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n.metrics.pixels > n.metrics.maxScrollExtent - 600) {
            _loadMore();
          }
          return false;
        },
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: CustomScrollView(slivers: [
            if (widget.sort == 'popular' && widget.tag == null)
              const SliverToBoxAdapter(child: ForYouShelf()),
            SliverPadding(
                // room for the «Продолжить» card under the last row
                padding: const EdgeInsets.fromLTRB(gutter, 4, gutter, 96),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    crossAxisSpacing: gap,
                    mainAxisSpacing: 12,
                    mainAxisExtent: tileHeight,
                  ),
                  delegate: SliverChildBuilderDelegate(
                      (context, i) => _PosterTile(
                            dramaMeta: _dramas[i],
                            rank: widget.ranked && i < 10 ? i + 1 : null,
                          ),
                      childCount: _dramas.length),
                )),
          ]),
        ),
      );
    });
  }
}

class _PosterTile extends StatelessWidget {
  const _PosterTile({required this.dramaMeta, this.rank});

  final DramaMeta dramaMeta;
  final int? rank;

  // top left: the rank in «Топ», else «Новинка», else «Сезон N»
  Widget? _label(BuildContext context) {
    final l10n = context.l10n;
    if (rank != null) {
      return _CornerLabel(
        text: l10n.badgeTop(rank!),
        colors: rank! <= 3
            ? const [Color(0xFFFFD86B), Color(0xFFFFA928)]
            : const [Color(0xFF3A3A44), Color(0xFF2A2A31)],
        textColor: rank! <= 3 ? const Color(0xFF6B2A00) : Colors.white,
      );
    }
    if (dramaMeta.newRelease == true) {
      return _CornerLabel(
          text: l10n.badgeNew,
          colors: const [Color(0xFFFE3BD3), Color(0xFFF50067)]);
    }
    if (dramaMeta.isLaterSeason) {
      return SeasonBadge(dramaMeta: dramaMeta, fontSize: 10);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final label = _label(context);
    final genre = dramaMeta.tags.isEmpty ? '' : dramaMeta.tags.first;
    return GestureDetector(
      key: Key('home-poster-${dramaMeta.dramaId}'),
      behavior: HitTestBehavior.opaque,
      onTap: () => openDrama(context, dramaMeta),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AspectRatio(
          aspectRatio: 3 / 4,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Stack(fit: StackFit.expand, children: [
              Image.network(dramaMeta.dramaCoverUrl ?? '',
                  fit: BoxFit.cover,
                  // a third of the screen: decoding full posters costs
                  // memory and frames while scrolling
                  cacheWidth: 360,
                  errorBuilder: (_, __, ___) => Container(color: kSurface)),
              // keeps the view count readable on light covers
              const Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 36,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Colors.black54]),
                  ),
                ),
              ),
              if (label != null) Positioned(left: 0, top: 0, child: label),
              Positioned(
                  right: 4, top: 4, child: AgeBadge(dramaMeta: dramaMeta)),
              Positioned(
                right: 5,
                bottom: 4,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.play_arrow_rounded,
                      size: 14, color: Colors.white),
                  Text(
                    context.l10n.compactCount(dramaMeta.dramaPlayTimes ?? 0),
                    style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Colors.white),
                  ),
                ]),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 6),
        Text(dramaMeta.dramaTitle ?? '',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 13, height: 1.3, fontWeight: FontWeight.w500)),
        const SizedBox(height: 2),
        Text(genre,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, color: Colors.white54)),
      ]),
    );
  }
}

class _CornerLabel extends StatelessWidget {
  const _CornerLabel(
      {required this.text,
      required this.colors,
      this.textColor = Colors.white});

  final String text;
  final List<Color> colors;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: colors),
        borderRadius: const BorderRadius.only(bottomRight: Radius.circular(6)),
      ),
      child: Text(text,
          maxLines: 1,
          softWrap: false,
          style: TextStyle(
              fontSize: 11,
              height: 1.2,
              fontWeight: FontWeight.w700,
              color: textColor)),
    );
  }
}

// The series the viewer watched last: a mini poster and «Серия N»; tap to
// continue where they stopped, ✕ to hide it until they watch something else.
class _ContinueCard extends StatefulWidget {
  const _ContinueCard();

  @override
  State<_ContinueCard> createState() => _ContinueCardState();
}

class _ContinueCardState extends State<_ContinueCard> {
  ContinueItem? _item;
  // dramaId:episode of the item the viewer closed
  String? _closed;

  @override
  void initState() {
    super.initState();
    _load();
    library.changes.addListener(_load);
  }

  @override
  void dispose() {
    library.changes.removeListener(_load);
    super.dispose();
  }

  String _keyOf(ContinueItem item) =>
      '${item.dramaMeta.dramaId}:${item.episodeNumber}';

  Future<void> _load() async {
    try {
      final items = await library.continueWatching();
      if (mounted) {
        setState(() => _item = items.isEmpty ? null : items.first);
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final item = _item;
    if (item == null || _keyOf(item) == _closed) {
      return const SizedBox.shrink();
    }
    final l10n = context.l10n;
    return Material(
      key: const Key('continue-card'),
      color: kSurface,
      elevation: 6,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => openDrama(context, item.dramaMeta,
            order: item.episodeNumber, seconds: item.positionSeconds),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Image.network(item.dramaMeta.dramaCoverUrl ?? '',
                  width: 40,
                  height: 54,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) =>
                      Container(width: 40, height: 54, color: kBackground)),
            ),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 150),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(l10n.homeContinue,
                        style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: kAccent)),
                    const SizedBox(height: 2),
                    Text(item.dramaMeta.dramaTitle ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13)),
                    Text(l10n.episodeNumber(item.episodeNumber),
                        style: const TextStyle(
                            fontSize: 12, color: Colors.white54)),
                  ]),
            ),
            IconButton(
              key: const Key('continue-card-close'),
              tooltip: l10n.homeContinueHide,
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.close, size: 18, color: Colors.white54),
              onPressed: () => setState(() => _closed = _keyOf(item)),
            ),
          ]),
        ),
      ),
    );
  }
}
