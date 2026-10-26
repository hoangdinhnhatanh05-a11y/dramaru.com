import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/pages/account_sheet.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/theme.dart';

// Reader mode (iOS): shown on a locked episode instead of the unlock dialog.
// Neutral on purpose: no price, no purchase wording, no link. A guest can
// sign in to the account that already has VIP.
class VipOnlyNotice extends StatelessWidget {
  const VipOnlyNotice({super.key, this.onSignedIn});

  final VoidCallback? onSignedIn;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ListenableBuilder(
        listenable: account,
        builder: (context, child) {
          return Container(
            margin: const EdgeInsets.symmetric(horizontal: 32),
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.lock_outline, color: kVipGold, size: 36),
              const SizedBox(height: 10),
              Text(
                context.l10n.vipOnlyEpisode,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: Colors.white),
              ),
              if (account.isAnonymous) ...[
                const SizedBox(height: 8),
                Text(
                  context.l10n.vipOnlySignInHint,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13, color: kMuted),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  key: const Key('vip-notice-sign-in'),
                  style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white54)),
                  onPressed: () async {
                    final signedIn =
                        await showAccountSheet(context, AccountSheetMode.login);
                    if (signedIn == true) {
                      onSignedIn?.call();
                    }
                  },
                  child: Text(context.l10n.signIn),
                ),
              ],
            ]),
          );
        },
      ),
    );
  }
}
