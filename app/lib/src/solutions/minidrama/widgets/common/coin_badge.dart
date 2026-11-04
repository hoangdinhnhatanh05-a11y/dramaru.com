import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';

// Coin balance pill shown on top of the home page and in the unlock sheets.
class CoinBadge extends StatelessWidget {
  const CoinBadge({super.key, this.dark = true});

  final bool dark;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: account,
      builder: (context, child) {
        if (!account.isRegistered) return const SizedBox.shrink();
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: dark
                ? Colors.black.withOpacity(0.45)
                : const Color.fromRGBO(254, 44, 85, 0.08),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.monetization_on,
                size: 16, color: Color.fromRGBO(255, 193, 7, 1)),
            const SizedBox(width: 4),
            Text(
              account.isVip
                  ? context.l10n.walletVip
                  : context.l10n.coins(account.coins),
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: dark
                      ? Colors.white
                      : const Color.fromRGBO(22, 24, 35, 1)),
            ),
          ]),
        );
      },
    );
  }
}
