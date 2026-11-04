import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/service/drama_service.dart';
import 'package:phim_ngan_ai/src/theme.dart';

// The price and explicit unlock action live in the player itself. Merely
// reaching a locked episode never opens a dialog or spends coins.
class CoinUnlockNotice extends StatefulWidget {
  const CoinUnlockNotice(
      {super.key,
      required this.order,
      required this.loadQuote,
      required this.onUnlock,
      required this.onVip,
      required this.onSignIn,
      this.needsSignIn = false});

  final int order;
  final Future<UnlockQuote> Function() loadQuote;
  final Future<void> Function(UnlockQuote quote) onUnlock;
  final VoidCallback onVip;
  final VoidCallback onSignIn;
  final bool needsSignIn;

  @override
  State<CoinUnlockNotice> createState() => _CoinUnlockNoticeState();
}

class _CoinUnlockNoticeState extends State<CoinUnlockNotice> {
  UnlockQuote? _quote;
  bool _failed = false;
  bool _busy = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant CoinUnlockNotice oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.order != widget.order ||
        oldWidget.needsSignIn != widget.needsSignIn) {
      _load();
    }
  }

  Future<void> _load() async {
    final request = ++_request;
    setState(() {
      _quote = null;
      _failed = false;
    });
    if (widget.needsSignIn) return;
    try {
      final quote = await widget.loadQuote();
      if (mounted && request == _request) setState(() => _quote = quote);
    } catch (_) {
      if (mounted && request == _request) setState(() => _failed = true);
    }
  }

  Future<void> _unlock() async {
    final quote = _quote;
    if (_busy || quote == null) return;
    setState(() => _busy = true);
    try {
      await widget.onUnlock(quote);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        // Refresh the displayed balance/price after a failed debit or top-up.
        await _load();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final quote = _quote;
    final enough = quote != null && quote.coins >= quote.episodePrice;
    final alreadyAccessible =
        quote != null && (quote.isVip || quote.lockedCount == 0);
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 32),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.8),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.lock_outline, color: Colors.white, size: 36),
          const SizedBox(height: 12),
          Text(l10n.unlockEpisodeTitle(widget.order),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 18)),
          const SizedBox(height: 16),
          if (!widget.needsSignIn && quote != null) ...[
            Text(l10n.unlockBalance(quote.coins),
                style: const TextStyle(color: Colors.white70)),
            const SizedBox(height: 12),
          ],
          FilledButton.icon(
              key: const Key('coin-unlock-open'),
              onPressed: _busy
                  ? null
                  : widget.needsSignIn
                      ? widget.onSignIn
                      : quote != null &&
                              (alreadyAccessible || enough || purchasesEnabled)
                          ? _unlock
                          : null,
              icon: const Icon(Icons.monetization_on_outlined),
              label: Text(widget.needsSignIn
                  ? l10n.accountSheetTitleLogin
                  : _busy || quote == null
                      ? (_failed ? l10n.unlockWithCoins : l10n.loading)
                      : alreadyAccessible
                          ? l10n.watchNow
                          : enough
                              ? l10n.unlockThisEpisode(quote.episodePrice)
                              : l10n.unlockNeedTopUp(
                                  quote.episodePrice, quote.coins))),
          if (_failed)
            TextButton.icon(
                key: const Key('unlock-quote-retry'),
                onPressed: _load,
                icon: const Icon(Icons.refresh),
                label: Text(l10n.unlockQuoteFailed)),
          if (quote != null &&
              !enough &&
              !purchasesEnabled &&
              dailyRewardsEnabled)
            Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(l10n.earnDailyCoinsHint,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70))),
          const SizedBox(height: 10),
          FilledButton.icon(
              key: const Key('vip-access-open'),
              style: FilledButton.styleFrom(
                  backgroundColor: kVipGold, foregroundColor: Colors.black87),
              onPressed: _busy ? null : widget.onVip,
              icon: const Icon(Icons.workspace_premium_outlined),
              label: Text(context.l10n.watchWithVip)),
          const SizedBox(height: 8),
          Text(context.l10n.storeVipSectionHint,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 12)),
        ]),
      ),
    );
  }
}
