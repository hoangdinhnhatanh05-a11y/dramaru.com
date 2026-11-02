import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/service/drama_service.dart';
import 'package:phim_ngan_ai/src/theme.dart';

enum LockSelect {
  unlockSingle,
  unlockAll,
  vip,
  // not enough coins: open the store (coin packs and VIP)
  topUp,
}

// Shown when the viewer reaches a locked episode: unlock it alone or the
// whole series at the discounted price.
class SingleUnLockModal extends StatelessWidget {
  const SingleUnLockModal(
      {super.key,
      required this.dramaMeta,
      required this.dramaService,
      required this.order,
      required this.quote});

  final DramaMeta dramaMeta;
  final DramaService dramaService;
  final int order;
  final UnlockQuote quote;

  Widget _buildModalContainer(BuildContext context) {
    final l10n = context.l10n;
    final enoughForOne = quote.coins >= quote.episodePrice;
    return Container(
        width: 260,
        decoration: const BoxDecoration(
            color: Color.fromRGBO(255, 249, 241, 1),
            borderRadius: BorderRadius.all(Radius.circular(20))),
        padding: const EdgeInsets.fromLTRB(22, 28, 22, 20),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  l10n.unlockEpisodeTitle(order),
                  style: const TextStyle(
                      fontWeight: FontWeight.w500,
                      fontSize: 14,
                      color: Color.fromRGBO(81, 32, 12, 1)),
                ),
                const SizedBox(height: 6),
                Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '${quote.episodePrice}',
                        style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 36,
                            color: Color.fromRGBO(254, 44, 85, 1)),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6, left: 4),
                        child: Text(l10n.coinsWord(quote.episodePrice),
                            style: const TextStyle(
                                fontWeight: FontWeight.w500,
                                fontSize: 14,
                                color: Color.fromRGBO(254, 44, 85, 1))),
                      )
                    ]),
                Text(
                  l10n.unlockBalance(quote.coins),
                  style: const TextStyle(
                      fontSize: 12, color: Color.fromRGBO(81, 32, 12, 0.7)),
                ),
                Container(
                  height: 36,
                  margin: const EdgeInsets.only(top: 16),
                  width: double.infinity,
                  child: TextButton(
                      key: const Key('unlock-single'),
                      onPressed: enoughForOne || purchasesEnabled
                          ? () => Navigator.of(context).pop(enoughForOne
                              ? LockSelect.unlockSingle
                              : LockSelect.topUp)
                          : null,
                      style: ButtonStyle(
                        backgroundColor: WidgetStateProperty.all(
                            const Color.fromRGBO(254, 44, 85, 1)),
                        shape: WidgetStateProperty.all(
                            const RoundedRectangleBorder(
                                borderRadius:
                                    BorderRadius.all(Radius.circular(50)))),
                      ),
                      child: Text(
                          enoughForOne
                              ? l10n.unlockThisEpisode(quote.episodePrice)
                              : (purchasesEnabled
                                  ? l10n.unlockTopUp
                                  : l10n.insufficientCoins),
                          style: const TextStyle(
                              fontWeight: FontWeight.w500,
                              fontSize: 14,
                              color: Colors.white))),
                ),
                if (quote.lockedCount > 1)
                  Container(
                    height: 36,
                    margin: const EdgeInsets.only(top: 12),
                    width: double.infinity,
                    child: TextButton(
                        key: const Key('unlock-several'),
                        onPressed: () {
                          Navigator.of(context).pop(LockSelect.unlockAll);
                        },
                        style: ButtonStyle(
                            shape: WidgetStateProperty.all(
                                const RoundedRectangleBorder(
                                    borderRadius:
                                        BorderRadius.all(Radius.circular(50)))),
                            side: WidgetStateProperty.all(const BorderSide(
                                color: Color.fromRGBO(254, 44, 85, 1),
                                width: 1))),
                        child: Text(l10n.unlockSeveralCheaper,
                            style: const TextStyle(
                                fontWeight: FontWeight.w500,
                                fontSize: 14,
                                color: Color.fromRGBO(254, 44, 85, 1)))),
                  ),
                if (!enoughForOne && !purchasesEnabled && dailyRewardsEnabled)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(l10n.earnDailyCoinsHint,
                        textAlign: TextAlign.center),
                  ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    key: const Key('unlock-vip'),
                    style: FilledButton.styleFrom(
                        backgroundColor: kVipGold,
                        foregroundColor: const Color.fromRGBO(81, 32, 12, 1)),
                    onPressed: () => Navigator.of(context).pop(LockSelect.vip),
                    icon: const Icon(Icons.workspace_premium_outlined),
                    label: Text(l10n.watchWithVip),
                  ),
                ),
                const SizedBox(height: 6),
                Text(l10n.storeVipSectionHint,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 12, color: Color.fromRGBO(81, 32, 12, 0.7))),
              ],
            ),
            Positioned(
                width: 100,
                height: 80,
                top: -68,
                left: 58,
                child: Image.asset('assets/minidrama/common/lock_video.png')),
          ],
        ));
  }

  @override
  Widget build(BuildContext context) {
    return SimpleDialog(
      contentPadding: const EdgeInsets.all(12),
      backgroundColor: const Color.fromRGBO(0, 0, 0, 0),
      children: [_buildModalContainer(context)],
    );
  }
}
