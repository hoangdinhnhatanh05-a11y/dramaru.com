import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/meta/drama_meta.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/widgets/series_modal/series_modal.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/service/drama_service.dart';

enum UnlockType {
  unlockAll,
  unlockPartial,
  // not enough coins: open the store
  topUp,
}

class SeriesPayModal extends StatefulWidget {
  const SeriesPayModal(
      {super.key,
      required this.dramaMeta,
      required this.dramaService,
      required this.quote});
  final DramaMeta dramaMeta;
  final DramaService dramaService;
  final UnlockQuote quote;
  @override
  State<SeriesPayModal> createState() => _SeriesPayModalState();
}

//  剧集付费modal: prices come from the server quote, the server charges them
class _SeriesPayModalState extends State<SeriesPayModal> {
  // the partial option unlocks the next episodes, like getNext10UnlockVid()
  static const int partialNumber = 10;

  late int selectIndex = 0;
  UnlockType unlockType = UnlockType.unlockAll;

  int get lockedCount => widget.quote.lockedCount;

  int get partialCount =>
      lockedCount < partialNumber ? lockedCount : partialNumber;

  // mirrors _bulk_price() in the backend
  int get partialPrice => partialCount == lockedCount
      ? widget.quote.allPrice
      : partialCount * widget.quote.episodePrice;

  int get allPrice => widget.quote.allPrice;

  int get originalPrice => lockedCount * widget.quote.episodePrice;

  bool get hasPartial => partialCount < lockedCount;

  int get totalPrice =>
      unlockType == UnlockType.unlockAll ? allPrice : partialPrice;

  @override
  void initState() {
    super.initState();
    selectIndex = hasPartial ? 1 : 0;
  }

  onClose() {
    Navigator.pop(context);
  }

  Future<void> onPayFor() async {
    if (widget.quote.coins < totalPrice) {
      if (!purchasesEnabled) return;
      Navigator.of(context).pop(UnlockType.topUp);
      return;
    }
    Navigator.of(context).pop(unlockType);
  }

  Widget _buildPayTitle() {
    return SizedBox(
      height: 28,
      child: Row(
        children: [
          Expanded(
            child: Text(context.l10n.unlockSeveralTitle,
                style: const TextStyle(
                    fontWeight: FontWeight.w500,
                    fontSize: 16,
                    color: Color.fromRGBO(12, 13, 14, 1))),
          ),
          GestureDetector(
              onTap: onClose,
              child: Container(
                width: 28,
                height: 28,
                decoration: const BoxDecoration(
                    color: Color.fromRGBO(217, 217, 217, 1),
                    borderRadius: BorderRadius.all(Radius.circular(14))),
                child: const Icon(
                  Icons.close,
                  color: Colors.black,
                  size: 18,
                  weight: 700,
                ),
              ))
        ],
      ),
    );
  }

  Widget _buildSeriesDetail() {
    Widget buildDesText(text, isAllow) {
      var style = const TextStyle(
          fontWeight: FontWeight.w400,
          fontSize: 14,
          color: Color.fromRGBO(22, 24, 35, 1));
      return Container(
        margin: const EdgeInsets.only(right: 15),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
                margin: const EdgeInsets.only(right: 2),
                child: Image.asset(
                    'assets/minidrama/common/${isAllow ? 'allow' : 'not_allow'}.png')),
            Text(text, style: style)
          ],
        ),
      );
    }

    return Container(
        width: double.infinity,
        margin: const EdgeInsets.only(top: 15, bottom: 15),
        child: Wrap(runSpacing: 6, children: [
          buildDesText(context.l10n.unlockForever, true),
          buildDesText(context.l10n.unlockNoRefund, false),
        ]));
  }

  Widget _buildPaySelect() {
    void onSelect(index) {
      setState(() {
        selectIndex = index;
        unlockType = index == 0 && hasPartial
            ? UnlockType.unlockPartial
            : UnlockType.unlockAll;
      });
    }

    Widget buildSelectButton(child, index) {
      return GestureDetector(
          onTap: () => onSelect(index),
          child: Container(
            width: 155.5,
            height: 66,
            padding: const EdgeInsets.only(left: 10),
            margin: const EdgeInsets.only(right: 10),
            alignment: Alignment.centerLeft,
            decoration: BoxDecoration(
                color: selectIndex == index
                    ? const Color.fromRGBO(254, 44, 85, 0.04)
                    : const Color.fromRGBO(22, 24, 35, 0.01),
                borderRadius: const BorderRadius.all(Radius.circular(10)),
                border: Border.all(
                    color: selectIndex == index
                        ? const Color.fromRGBO(254, 44, 85, 1)
                        : const Color.fromRGBO(22, 24, 35, 0.01),
                    width: 1)),
            child: child,
          ));
    }

    Widget buildText(mode) {
      final l10n = context.l10n;
      const style = TextStyle(
          fontWeight: FontWeight.w500,
          fontSize: 14,
          color: Color.fromRGBO(22, 24, 35, 1));
      if (mode == 1) {
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.unlockNextEpisodes(partialCount),
              style: style,
            ),
            Text(
              l10n.coins(partialPrice),
              style: style,
            ),
          ],
        );
      } else {
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Text(
                l10n.unlockWholeSeries,
                style: style,
              ),
              if (allPrice < originalPrice)
                Container(
                  height: 16,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  margin: const EdgeInsets.only(left: 5),
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(
                      color: Color.fromRGBO(254, 44, 85, 1),
                      borderRadius: BorderRadius.all(Radius.circular(4))),
                  child: Text(
                    l10n.discountPercent(
                        ((1 - widget.quote.discount) * 100).round()),
                    style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Colors.white),
                  ),
                ),
            ]),
            Row(
              children: [
                Text(
                  '${l10n.coins(allPrice)} ',
                  style: style,
                ),
                if (allPrice < originalPrice)
                  Text(
                    '$originalPrice',
                    style: const TextStyle(
                      decoration: TextDecoration.lineThrough,
                      decorationColor: Color.fromRGBO(22, 24, 35, 0.75),
                      fontSize: 14,
                      fontWeight: FontWeight.w400,
                      color: Color.fromRGBO(22, 24, 35, 0.75),
                    ),
                  ),
              ],
            ),
          ],
        );
      }
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.start,
      children: [
        if (hasPartial) buildSelectButton(buildText(1), 0),
        buildSelectButton(buildText(2), hasPartial ? 1 : 0)
      ],
    );
  }

  Widget _buildPayInfo() {
    return Container(
      margin: const EdgeInsets.only(top: 15),
      padding: const EdgeInsets.all(12.0),
      decoration: const BoxDecoration(
          color: Color.fromRGBO(255, 255, 255, 1),
          borderRadius: BorderRadius.all(Radius.circular(20))),
      child: Column(children: [
        SeriesInfo(
          dramaMeta: widget.dramaMeta,
          dramaService: widget.dramaService,
          titleTextColor: const Color.fromRGBO(22, 24, 35, 1),
          descriptionColor: const Color.fromRGBO(22, 24, 35, 0.75),
        ),
        Divider(
          height: 0.5,
          color: Colors.grey.shade200,
        ),
        _buildSeriesDetail(),
        _buildPaySelect()
      ]),
    );
  }

  Widget _buildPayButton() {
    return Container(
      width: MediaQuery.of(context).size.width,
      height: 44,
      margin: const EdgeInsets.only(top: 15, bottom: 15),
      child: TextButton(
          onPressed: widget.quote.coins >= totalPrice || purchasesEnabled
              ? onPayFor
              : null,
          style: ButtonStyle(
            backgroundColor: WidgetStateProperty.resolveWith((states) {
              return const Color.fromRGBO(254, 44, 85, 1);
            }),
            shape: WidgetStateProperty.resolveWith((states) {
              return const RoundedRectangleBorder(
                  borderRadius: BorderRadius.all(Radius.circular(8)));
            }),
          ),
          child: Text(
            widget.quote.coins >= totalPrice
                ? context.l10n.unlockPay(totalPrice, widget.quote.coins)
                : (purchasesEnabled
                    ? context.l10n
                        .unlockNeedTopUp(totalPrice, widget.quote.coins)
                    : context.l10n.insufficientCoins),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                color: Color.fromRGBO(255, 255, 255, 1),
                fontWeight: FontWeight.w500,
                fontSize: 16),
          )),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(15.0),
      width: MediaQuery.of(context).size.width,
      decoration: const BoxDecoration(
        color: Color.fromRGBO(255, 249, 241, 1),
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(20),
          topRight: Radius.circular(20),
        ),
      ),
      height: 375,
      child: Column(
        children: [
          _buildPayTitle(),
          Expanded(child: SingleChildScrollView(child: _buildPayInfo())),
          _buildPayButton(),
        ],
      ),
    );
  }
}
