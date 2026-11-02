import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/pages/account_sheet.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/theme.dart';

// VIP access remains usable while selling new passes is unavailable.
Future<void> showVipAccessSheet(BuildContext context) =>
    showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => const _VipAccessSheet());

class _VipAccessSheet extends StatefulWidget {
  const _VipAccessSheet();

  @override
  State<_VipAccessSheet> createState() => _VipAccessSheetState();
}

class _VipAccessSheetState extends State<_VipAccessSheet> {
  bool _refreshing = false;

  Future<void> _refresh() async {
    setState(() => _refreshing = true);
    try {
      await account.refreshWallet();
      if (mounted && account.isVip) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.somethingWentWrong)));
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SingleChildScrollView(
          key: const Key('vip-access-sheet'),
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
          child: ListenableBuilder(
            listenable: account,
            builder: (context, _) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.workspace_premium, color: kVipGold, size: 42),
                const SizedBox(height: 12),
                Text(context.l10n.storeVipSection,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 8),
                Text(context.l10n.storeVipSectionHint,
                    textAlign: TextAlign.center),
                const SizedBox(height: 16),
                Text(
                    account.isVip
                        ? context.l10n.vipActive
                        : context.l10n.vipInactive,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: kVipGold)),
                if (account.isVip && account.vipUntil != null)
                  Text(context.l10n.vipUntil(account.vipUntil!),
                      textAlign: TextAlign.center),
                if (!account.isVip) ...[
                  const SizedBox(height: 12),
                  Text(context.l10n.vipCheckoutUnavailable,
                      textAlign: TextAlign.center),
                ],
                if (account.isAnonymous) ...[
                  const SizedBox(height: 12),
                  Text(context.l10n.vipSignInHint, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  FilledButton(
                      onPressed: () async {
                        final signedIn = await showAccountSheet(
                            context, AccountSheetMode.login);
                        if (signedIn == true && mounted) Navigator.pop(context);
                      },
                      child: Text(context.l10n.signIn)),
                ],
                const SizedBox(height: 12),
                OutlinedButton.icon(
                    onPressed: _refreshing ? null : _refresh,
                    icon: const Icon(Icons.refresh),
                    label: Text(context.l10n.vipRefreshStatus)),
                TextButton(
                    key: const Key('vip-access-close'),
                    onPressed: () => Navigator.pop(context),
                    child: Text(context.l10n.close)),
              ],
            ),
          ),
        ),
      );
}
