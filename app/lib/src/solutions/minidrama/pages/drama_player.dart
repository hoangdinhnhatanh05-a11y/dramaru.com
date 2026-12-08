import 'package:phim_ngan_ai/src/pages/account_sheet.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/service/playback_scope.dart';
import 'package:phim_ngan_ai/src/service/age_gate_service.dart';
import 'package:phim_ngan_ai/src/service/library_service.dart';
import 'package:phim_ngan_ai/src/service/reminder_service.dart';
import 'package:phim_ngan_ai/src/service/reminder_plan.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/constants/api.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/widgets/drama_player/vertical_player.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/widgets/series_modal/series_pay_modal.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/service/drama_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/video_sdk/player_controller.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/video_sdk/video_controller.dart';
import 'package:phim_ngan_ai/src/theme.dart';
import 'package:phim_ngan_ai/src/widgets/age_badge.dart';
import 'package:phim_ngan_ai/src/widgets/vip_access_sheet.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:logger/logger.dart';
import 'package:loader_overlay/loader_overlay.dart';

final Logger _logger = Logger();

// the viewer went back from the 18+ question; the page is closing
class _AdultDeclined implements Exception {
  const _AdultDeclined();
}

class DramaPlayerView extends StatefulWidget {
  const DramaPlayerView({super.key});
  static const routeName = '/drama_player';

  @override
  State<DramaPlayerView> createState() => _DramaPlayerViewState();
}

class _DramaPlayerViewState extends State<DramaPlayerView> {
  // replaced together with dramaService when another season is opened
  late PlayerController playerController;

  VideoController? _handoff;

  late int defaultOrder = 1;

  late DramaMeta dramaMeta;

  late DramaService dramaService;

  late Future<Null> ready;

  late Future<void> initFuture;

  late final PlaybackScope _playback;

  // where playback starts, in seconds of the first episode shown
  double startTime = 0;

  bool _resume = false;
  bool _playbackFinished = false;
  bool _openingDrama = false;
  Future<void>? _accessRefresh;
  bool _unlocking = false;
  bool _pendingAutoAdvancePrompt = false;
  bool _promptingAutoUnlock = false;

  Timer? _progressTimer;
  int? _savedOrder;
  int _savedSeconds = -1;
  // progress and reminders are saved for this account only
  String? _owner = account.userId;
  bool _configured = false;

  // all seasons of the franchise (season switcher); empty for a drama with
  // one season
  List<DramaMeta> seasons = const [];

  // set while an 18+ drama waits for «Мне исполнилось 18 лет»
  Completer<bool>? _adultGate;

  @override
  void initState() {
    super.initState();
    _playback = PlaybackScope(
        onHidden: () => changePlayerState(true),
        onVisible: () => changePlayerState(false));

    ready = Future.microtask(() {
      if (!mounted) return;
      final dramaInfo =
          ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>;
      dramaMeta = dramaInfo['dramaMeta'] as DramaMeta;
      defaultOrder = (dramaInfo['order'] ?? 1) as int;
      startTime = double.tryParse('${dramaInfo['currentTime'] ?? 0}') ?? 0;
      _resume = dramaInfo['resume'] == true;
      _pendingAutoAdvancePrompt = dramaInfo['autoAdvancePrompt'] == true;
      playerController = _newPlayerController();
      final handoff = dramaInfo['handoff'];
      if (handoff is VideoController &&
          !_resume &&
          handoff.dramaMeta?.dramaId == dramaMeta.dramaId &&
          handoff.videoMeta.order == defaultOrder) {
        final lender = handoff.owner;
        if (lender is PlayerController &&
            lender != playerController &&
            lender.lend(handoff)) {
          playerController.adopt(handoff);
          _handoff = handoff;
        }
      }
      dramaService = DramaService(dramaId: dramaMeta.dramaId!);
      _configured = true;
      if (_handoff != null && mounted) {
        setState(() {});
      }
    });
    initFuture = _init();
    account.identity.addListener(_onAccountChanged);
  }

  // Signs in from a locked episode. StartGate keeps this page (see
  // pageKeptOnSignIn) and _onAccountChanged reloads it for the new account.
  Future<void> _signIn() =>
      showAccountSheet(context, AccountSheetMode.login, keepPage: true);

  // The account changed while this page stayed open (signed in from a locked
  // episode). Nothing of the previous viewer is reused: new players, a new
  // episode list with the new account's access, progress saved for the new
  // account only. The viewer stays on the episode on screen.
  void _onAccountChanged() {
    if (!mounted || _owner == account.userId) return;
    // closed by StartGate (the account changed elsewhere): nothing to reload
    if (ModalRoute.of(context)?.isActive != true) return;
    if (!_configured) {
      // nothing is loaded yet; _init runs for the new account
      _owner = account.userId;
      return;
    }
    final current = playerController.getCurrentVideoController();
    final order = current?.videoMeta.order ?? defaultOrder;
    final seconds = current == null || current.isVip
        ? 0.0
        : current.position.inSeconds.toDouble();
    final oldPlayer = playerController;
    final oldService = dramaService;
    oldPlayer.pauseAll();
    setState(() {
      _owner = account.userId;
      defaultOrder = order;
      startTime = seconds;
      _resume = false;
      _pendingAutoAdvancePrompt = false;
      _playbackFinished = false;
      _savedOrder = null;
      _savedSeconds = -1;
      _handoff = null;
      playerController = _newPlayerController();
      dramaService = DramaService(dramaId: dramaMeta.dramaId!);
      initFuture = _init();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      oldPlayer.dispose();
      oldService.dispose();
    });
  }

  Future<void> _init() async {
    await ready;
    if (!mounted) return;
    if (!await _confirmAdult(dramaMeta)) {
      if (mounted) {
        Navigator.of(context).pop();
      }
      throw const _AdultDeclined();
    }
    final progress = _resume
        ? library.progress(dramaMeta).catchError((_) => null)
        : Future<ContinueItem?>.value(null);
    final dramaId = dramaMeta.dramaId;
    unawaited(_loadSeasons().then((loaded) {
      if (mounted && dramaMeta.dramaId == dramaId) {
        setState(() => seasons = loaded.length > 1 ? loaded : const []);
      }
    }));
    await dramaService.loadDramaList();
    if (dramaService.dramaList.isEmpty) {
      throw StateError('No available episodes');
    }
    if (!mounted) return;
    if (defaultOrder > dramaService.dramaList.length) {
      defaultOrder = dramaService.dramaList.length;
    }
    if (defaultOrder < 1) {
      defaultOrder = 1;
    }
    // continue from the episode and second the viewer left off
    final last = await progress;
    if (!mounted) return;
    if (last != null && last.episodeNumber <= dramaService.dramaList.length) {
      defaultOrder = last.episodeNumber;
      startTime = last.positionSeconds.toDouble();
    }
    if (_pendingAutoAdvancePrompt) {
      _pendingAutoAdvancePrompt = false;
      final item = dramaService.getDramaItemByIndex(defaultOrder - 1);
      if (!readerMode && item != null && item.videoMeta.vip == true) {
        final targetOrder = defaultOrder;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_promptAutoUnlock(targetOrder));
        });
      }
    }
    _progressTimer ??=
        Timer.periodic(const Duration(seconds: 10), (_) => _saveProgress());
  }

  // 18+ dramas: nothing loads or plays until the viewer confirms their age,
  // once per device. False when they went back instead.
  Future<bool> _confirmAdult(DramaMeta meta) async {
    if (meta.isAdult && !adultContentAvailable) {
      // iOS (App Store 16+): 18+ dramas never play
      Fluttertoast.showToast(msg: context.l10n.adultUnavailable);
      return false;
    }
    if (!meta.isAdult || await ageGate.isConfirmed()) {
      return true;
    }
    if (!mounted) {
      return false;
    }
    final gate = Completer<bool>();
    setState(() => _adultGate = gate);
    final confirmed = await gate.future;
    if (confirmed) {
      await ageGate.confirm();
    }
    if (mounted) {
      setState(() => _adultGate = null);
    }
    return confirmed;
  }

  void _answerAdult(bool confirmed) {
    final gate = _adultGate;
    if (gate != null && !gate.isCompleted) {
      gate.complete(confirmed);
    }
  }

  // The seasons of the franchise for the season switcher; none when the
  // drama has one season or they cannot be loaded.
  Future<List<DramaMeta>> _loadSeasons() async {
    final group = dramaMeta.seasonGroup;
    if (group == null) {
      return const [];
    }
    try {
      final res =
          await Request.rpc(GET_DRAMA_SEASONS, {'p_season_group': group});
      return res is List
          ? res
              .map((e) => DramaMeta.fromJson(e as Map<String, dynamic>))
              // iOS: an 18+ season is neither listed nor offered as next
              .where((d) => adultContentAvailable || !d.isAdult)
              .toList()
          : const [];
    } catch (e) {
      _logger.w('load seasons failed: $e');
      return const [];
    }
  }

  // A related drama or another season starts in this same player
  // route (back still goes to where the viewer came from). The route is not
  // replaced: that would complete the push future of the page below (the
  // feed resumes its own video on it) and dispose this player only after the
  // new one is shown.
  Future<void> _openDrama(DramaMeta season) async {
    if (_openingDrama || season.dramaId == dramaMeta.dramaId) {
      return;
    }
    _openingDrama = true;
    try {
      _saveProgress();
      playerController.pauseCurrentVideo();
      if (!await _confirmAdult(season)) {
        // stays on the season on screen
        if (!_playbackFinished) {
          playerController.getCurrentVideoController()?.play();
        }
        return;
      }
      if (!mounted) {
        return;
      }
      final oldPlayer = playerController;
      final oldService = dramaService;
      setState(() {
        dramaMeta = season;
        defaultOrder = 1;
        startTime = 0;
        _resume = false;
        _pendingAutoAdvancePrompt = false;
        _playbackFinished = false;
        seasons = const [];
        _savedOrder = null;
        _savedSeconds = -1;
        _handoff = null;
        playerController = _newPlayerController();
        dramaService = DramaService(dramaId: season.dramaId!);
        initFuture = _init();
      });
      // the old season's player widgets are gone after this frame
      WidgetsBinding.instance.addPostFrameCallback((_) {
        oldPlayer.dispose();
        oldService.dispose();
      });
      try {
        await initFuture;
      } catch (_) {
        // The player FutureBuilder presents a retry/close action.
      }
    } finally {
      _openingDrama = false;
    }
  }

  void _onFinished() {
    if (!mounted || _owner != account.userId) return;
    _playbackFinished = true;
    _saveProgress();
    // A completed drama should not generate a "continue watching" reminder.
    unawaited(reminders.recordWatch(account.userId, null));
  }

  void _saveProgress() {
    final owner = _owner;
    if (!_configured || owner == null || owner != account.userId) return;
    final controller = playerController.getCurrentVideoController();
    if (controller == null ||
        controller.isVip ||
        !controller.didStartToPlay ||
        !controller.didVideoReady) {
      return;
    }
    final order = controller.videoMeta.order ?? 1;
    final seconds = controller.position.inSeconds;
    final duration = controller.duration.inSeconds;
    if (order == _savedOrder &&
        (seconds - _savedSeconds).abs() < 5 &&
        !(duration > 0 && seconds >= duration - 3)) {
      return;
    }
    if (seconds >= 5) {
      final finished = order >= dramaService.dramaList.length &&
          duration > 0 &&
          seconds >= duration - 3;
      unawaited(reminders.recordWatch(
          account.userId,
          finished
              ? null
              : WatchReminder(
                  dramaId: dramaMeta.dramaId!,
                  episode: order,
                  seconds: seconds,
                  watchedAt: DateTime.now(),
                  title: dramaMeta.dramaTitle,
                  isAdult: dramaMeta.isAdult)));
    }
    _savedOrder = order;
    _savedSeconds = seconds;
    if (!account.isRegistered) return;
    library
        .saveProgress(dramaMeta.dramaId!, order, seconds, owner: owner)
        .catchError((_) {});
  }

  PlayerController _newPlayerController() {
    late final PlayerController controller;
    controller = PlayerController(
        canPlay: () =>
            mounted &&
            identical(controller, playerController) &&
            _playback.allowed &&
            !_playbackFinished &&
            _adultGate == null);
    return controller;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _playback.bind(context);
  }

  changePlayerState(isNeedPause) async {
    if (!mounted || !_configured) {
      return;
    }
    final currentPlaybackController =
        playerController.getCurrentVideoController();
    if (isNeedPause) {
      try {
        _saveProgress();
      } catch (_) {/* player may still be loading */}
      playerController.pauseAll();
    } else {
      if (currentPlaybackController?.isVip == true) {
        await _refreshAccess();
        if (!mounted) return;
      }
      if (!_playbackFinished &&
          _adultGate == null &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
          ModalRoute.of(context)?.isCurrent == true) {
        playerController.getCurrentVideoController()?.play();
      } else {
        playerController.pauseAll();
      }
    }
  }

  reload() {
    setState(() {
      initFuture = _init();
    });
  }

  @override
  void dispose() {
    // closed by the back gesture while the 18+ question was on screen
    _answerAdult(false);
    account.identity.removeListener(_onAccountChanged);
    _playback.dispose();
    _progressTimer?.cancel();
    try {
      _saveProgress();
    } catch (_) {
      // closed before the episode list loaded
    }
    if (_configured) {
      playerController.dispose();
      dramaService.dispose();
    }
    super.dispose();
  }

  Future<UnlockQuote?> _loadQuote() async {
    final failed = context.l10n.unlockQuoteFailed;
    context.loaderOverlay.show();
    try {
      return await dramaService.getUnlockQuote();
    } catch (e) {
      _logger.e('load unlock quote failed: $e');
      Fluttertoast.showToast(msg: failed, gravity: ToastGravity.CENTER);
      return null;
    } finally {
      context.loaderOverlay.hide();
    }
  }

  // After buying VIP or when the server already treats the viewer as VIP:
  // reload the episode list, which now comes back fully unlocked.
  Future<void> _reloadEpisodes() async {
    final service = dramaService;
    final player = playerController;
    await service.loadDramaList();
    if (!mounted || service != dramaService || player != playerController) {
      return;
    }
    player.updateVideo(service.dramaList);
    setState(() {});
    Future.microtask(() {
      if (mounted &&
          player == playerController &&
          !_playbackFinished &&
          _adultGate == null &&
          ModalRoute.of(context)?.isCurrent == true &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        player.getCurrentVideoController()?.play();
      }
    });
  }

  // Refresh both VIP and individual episode access acquired on another device.
  // Reader mode only reloads access; it never spends coins inside the app.
  Future<void> _refreshAccess() => _accessRefresh ??=
      _refreshAccessNow().whenComplete(() => _accessRefresh = null);

  Future<void> _refreshAccessNow() async {
    try {
      await account.refreshWallet();
      if (mounted) {
        await _reloadEpisodes();
      }
    } catch (e) {
      _logger.w('refresh wallet failed: $e');
    }
  }

  // Opens "Монеты и VIP"; then asks again with the new balance.
  Future<void> _topUp(int? order) async {
    if (!purchasesEnabled) {
      return;
    }
    await Navigator.pushNamed(context, '/store', arguments: 'unlock');
    if (mounted) {
      await doUnlock(order);
    }
  }

  Future<void> _openVip() async {
    if (!account.isRegistered) {
      await _signIn();
      return;
    }
    if (purchasesEnabled) {
      await Navigator.pushNamed(context, '/store', arguments: 'unlock');
    } else {
      await showVipAccessSheet(context);
    }
    if (mounted) await _refreshAccess();
  }

  Future<void> doUnlock([int? order]) async {
    if (!account.isRegistered) {
      await _signIn();
      return;
    }
    if (readerMode) {
      await _refreshAccess();
      return;
    }
    if (order != null) {
      await _refreshAccess();
      return;
    }
    final quote = await _loadQuote();
    if (quote == null || !mounted) {
      return;
    }
    if (quote.isVip || quote.lockedCount == 0) {
      await _reloadEpisodes();
      return;
    }
    await unLockAll(quote);
  }

  // Prompted once when playback auto-advances onto a locked episode.
  // Never shown in iOS reader mode or on manual swipes.
  Future<void> _promptAutoUnlock(int order) async {
    if (readerMode || !mounted || _unlocking || _promptingAutoUnlock) return;
    _promptingAutoUnlock = true;
    try {
      final item = dramaService.getDramaItemByIndex(order - 1);
      if (item == null || item.videoMeta.vip != true) return;
      final l10n = context.l10n;
      if (!account.isRegistered) {
        final signIn = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            key: const Key('auto-unlock-dialog'),
            backgroundColor: kSurface,
            title: Text(l10n.autoUnlockDialogTitle(order)),
            content: Text(l10n.autoUnlockGuestBody),
            actions: [
              TextButton(
                key: const Key('auto-unlock-cancel'),
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(l10n.cancel),
              ),
              FilledButton(
                key: const Key('auto-unlock-confirm'),
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(l10n.signIn),
              ),
            ],
          ),
        );
        if (signIn == true && mounted) {
          await _signIn();
        }
        return;
      }
      final quote = await _loadQuote();
      if (!mounted || quote == null) return;
      if (quote.isVip || quote.lockedCount == 0) {
        await _reloadEpisodes();
        return;
      }
      final cur = playerController.getCurrentVideoController();
      if (cur != null && cur.videoMeta.order != order) return;
      final currentItem = dramaService.getDramaItemByIndex(order - 1);
      if (currentItem == null || currentItem.videoMeta.vip != true) return;
      final enough = quote.coins >= quote.episodePrice;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const Key('auto-unlock-dialog'),
          backgroundColor: kSurface,
          title: Text(l10n.autoUnlockDialogTitle(order)),
          content: Text(
            enough
                ? l10n.autoUnlockPromptBody(
                    order, quote.episodePrice, quote.coins)
                : l10n.autoUnlockInsufficientBody(
                    quote.episodePrice, quote.coins),
          ),
          actions: [
            TextButton(
              key: const Key('auto-unlock-cancel'),
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(l10n.cancel),
            ),
            if (enough)
              FilledButton(
                key: const Key('auto-unlock-confirm'),
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(l10n.unlockThisEpisode(quote.episodePrice)),
              )
            else if (purchasesEnabled)
              FilledButton(
                key: const Key('auto-unlock-confirm'),
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(l10n.unlockTopUp),
              ),
          ],
        ),
      );
      if (confirmed == true && mounted) {
        if (enough) {
          await _unlockEpisode(order, quote);
        } else if (purchasesEnabled) {
          await _topUp(order);
        }
      }
    } finally {
      _promptingAutoUnlock = false;
    }
  }

  // Called only by the visible button, with the price the viewer just saw.
  Future<void> _unlockEpisode(int order, UnlockQuote quote) async {
    if (!account.isRegistered) {
      await _signIn();
      return;
    }
    if (readerMode || _unlocking) return;
    if (quote.isVip || quote.lockedCount == 0) {
      await _refreshAccess();
      return;
    }
    if (quote.coins < quote.episodePrice) {
      if (purchasesEnabled) await _topUp(order);
      return;
    }
    final item = dramaService.getDramaItemByIndex(order - 1);
    if (item == null || item.videoMeta.vid == null) return;
    await _unlock([item.videoMeta.vid!], expectedMaxCost: quote.episodePrice);
  }

  Future<void> unLockAll(UnlockQuote quote) async {
    final result = await showModalBottomSheet<UnlockType>(
        context: context,
        scrollControlDisabledMaxHeightRatio: 0.5,
        builder: (builder) {
          return SeriesPayModal(
              dramaMeta: dramaMeta, dramaService: dramaService, quote: quote);
        });
    if (result == null) {
      return;
    }
    if (result == UnlockType.topUp) {
      await _topUp(null);
      return;
    }
    final all = result == UnlockType.unlockAll;
    final lockVidList = all
        ? dramaService.getAllUnlockVid()
        : dramaService.getNext10UnlockVid();
    // the server refuses (PRICE_CHANGED) to charge more than the modal showed
    await _unlock(lockVidList,
        expectedMaxCost: all ? quote.allPrice : quote.partialPrice);
  }

  // Spends coins on the server, then swaps the unlocked episodes into the
  // player and resumes the episode on screen.
  Future<void> _unlock(List<String> vidList, {int? expectedMaxCost}) async {
    if (vidList.isEmpty || readerMode || _unlocking || !account.isRegistered) {
      return;
    }
    final l10n = context.l10n;
    final service = dramaService;
    final player = playerController;
    final overlay = context.loaderOverlay..show();
    _unlocking = true;
    try {
      await service.unlockDrama(vidList, expectedMaxCost: expectedMaxCost);
      if (!mounted || service != dramaService || player != playerController) {
        return;
      }
      player.updateVideo(service.dramaList);
      overlay.hide();
      setState(() {});
      Fluttertoast.showToast(
        msg: l10n.unlockSuccess(vidList.length),
        toastLength: Toast.LENGTH_SHORT,
        gravity: ToastGravity.CENTER,
        timeInSecForIosWeb: 1,
        backgroundColor: Colors.black,
        textColor: Colors.white,
        fontSize: 16.0,
      );
      Future.microtask(() {
        if (mounted) playerController.getCurrentVideoController()?.play();
      });
    } catch (e) {
      final insufficient = Request.isInsufficientCoins(e);
      Fluttertoast.showToast(
          msg: insufficient
              ? (purchasesEnabled
                  ? l10n.unlockNotEnoughCoins
                  : l10n.insufficientCoins)
              : (e.toString().contains('PRICE_CHANGED')
                  ? l10n.unlockPriceChanged
                  : l10n.unlockFailed),
          toastLength: Toast.LENGTH_SHORT,
          gravity: ToastGravity.CENTER,
          timeInSecForIosWeb: 1,
          backgroundColor: Colors.red,
          textColor: Colors.white,
          fontSize: 16.0);
    } finally {
      _unlocking = false;
      overlay.hide();
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentTime = startTime;

    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: false,
      body: Stack(children: [
        _player(currentTime),
        if (_adultGate != null)
          Positioned.fill(
            child: ColoredBox(
              color: Colors.black,
              child: AdultGate(
                onConfirm: () => _answerAdult(true),
                onBack: () => _answerAdult(false),
              ),
            ),
          ),
      ]),
    );
  }

  Widget _player(double currentTime) {
    return FutureBuilder(
      future: initFuture,
      builder: (context, snapshot) {
        if (snapshot.error is _AdultDeclined) {
          return const SizedBox.shrink();
        }
        if (snapshot.hasError) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(context.l10n.loadFailed,
                    style: const TextStyle(fontSize: 18, color: Colors.white)),
                const SizedBox(height: 12),
                FilledButton(
                    onPressed: reload, child: Text(context.l10n.retry)),
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(context.l10n.close)),
              ],
            ),
          );
        }
        if (snapshot.connectionState == ConnectionState.done) {
          return VerticalPlayer(
            // a new season or account gets new player state
            key: ObjectKey(playerController),
            playerController: playerController,
            dramaService: dramaService,
            defaultOrder: defaultOrder,
            dramaMeta: dramaMeta,
            currentTime: currentTime,
            doUnlock: doUnlock,
            unlockEpisode: _unlockEpisode,
            openVip: _openVip,
            seasons: seasons,
            onOpenDrama: _openDrama,
            onAutoAdvanceLocked: (order) => unawaited(_promptAutoUnlock(order)),
            onFinished: _onFinished,
            onPlaybackResumed: () => _playbackFinished = false,
          );
        }
        if (_handoff != null && _handoff!.didVideoReady) {
          return Stack(
            fit: StackFit.expand,
            children: [_handoff!.getPlayView()],
          );
        }
        return const Center(
          child: CircularProgressIndicator(),
        );
      },
    );
  }
}
