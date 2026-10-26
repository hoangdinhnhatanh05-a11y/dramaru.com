import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/library_service.dart';
import 'package:phim_ngan_ai/src/theme.dart';

class TransactionsPage extends StatelessWidget {
  const TransactionsPage({super.key});

  static const routeName = '/transactions';

  static String _label(AppLocalizations l10n, CoinTransaction tx) =>
      switch (tx.reason) {
        'signup_bonus' => l10n.transactionSignupBonus,
        'checkin' => l10n.transactionCheckin,
        'purchase' => l10n.transactionPurchase,
        'unlock' => l10n.transactionUnlock,
        _ => tx.reason,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.transactionsTitle)),
      body: FutureBuilder<List<CoinTransaction>>(
        future: library.transactions(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(child: Text(l10n.transactionsLoadFailed));
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final items = snapshot.data!;
          if (items.isEmpty) {
            return Center(child: Text(l10n.transactionsEmpty));
          }
          return ListView.separated(
            itemCount: items.length,
            separatorBuilder: (_, __) =>
                const Divider(height: 1, color: Colors.white10),
            itemBuilder: (context, i) {
              final tx = items[i];
              return ListTile(
                title: Text(_label(l10n, tx)),
                subtitle: Text(l10n.transactionTime(tx.createdAt),
                    style: const TextStyle(color: kMuted)),
                trailing: Text(
                  l10n.transactionAmount(
                      tx.amount > 0 ? '+' : (tx.amount < 0 ? '−' : ''),
                      tx.amount.abs()),
                  style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: tx.amount > 0 ? kGold : Colors.white70),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
