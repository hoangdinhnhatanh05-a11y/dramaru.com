import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/theme.dart';

// Keep the unlock action visible after dismissing the price confirmation.
// Opening it only requests a quote; spending still requires confirmation.
class CoinUnlockNotice extends StatelessWidget {
  const CoinUnlockNotice(
      {super.key,
      required this.order,
      required this.onUnlock,
      required this.onVip});

  final int order;
  final VoidCallback onUnlock;
  final VoidCallback onVip;

  @override
  Widget build(BuildContext context) => Center(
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
            Text(context.l10n.unlockEpisodeTitle(order),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 18)),
            const SizedBox(height: 16),
            FilledButton.icon(
                key: const Key('coin-unlock-open'),
                onPressed: onUnlock,
                icon: const Icon(Icons.monetization_on_outlined),
                label: Text(context.l10n.unlockWithCoins)),
            const SizedBox(height: 10),
            FilledButton.icon(
                key: const Key('vip-access-open'),
                style: FilledButton.styleFrom(
                    backgroundColor: kVipGold, foregroundColor: Colors.black87),
                onPressed: onVip,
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
