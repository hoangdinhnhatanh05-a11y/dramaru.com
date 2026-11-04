import 'package:flutter/material.dart';
import '../localization/l10n.dart';
import '../config.dart';
import '../pages/account_sheet.dart';
import '../theme.dart';

class AccountRequiredPrompt extends StatelessWidget {
  const AccountRequiredPrompt({super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(context.l10n.profileGuest,
                style:
                    const TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            Text(
                hasCoinFeatures
                    ? context.l10n.guestViewOnlyHint
                    : context.l10n.consentReaderIntro,
                style: const TextStyle(color: kMuted)),
            const SizedBox(height: 20),
            FilledButton.icon(
              key: const Key('guest-sign-in'),
              onPressed: () =>
                  showAccountSheet(context, AccountSheetMode.login),
              icon: const Icon(Icons.login),
              label: Text(context.l10n.accountSheetTitleLogin),
            ),
          ],
        ),
      );
}
