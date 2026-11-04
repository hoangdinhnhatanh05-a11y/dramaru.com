import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/config.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/library_service.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/theme.dart';

// Seven-day check-in strip with the claim button.
class CheckinCard extends StatefulWidget {
  const CheckinCard({super.key, this.onClaimed});

  final VoidCallback? onClaimed;

  @override
  State<CheckinCard> createState() => _CheckinCardState();
}

class _CheckinCardState extends State<CheckinCard> {
  CheckinStatus? _status;
  bool _claiming = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final status = await library.checkinStatus();
      if (mounted) {
        setState(() => _status = status);
      }
    } catch (_) {}
  }

  Future<void> _claim() async {
    final l10n = context.l10n;
    setState(() => _claiming = true);
    try {
      final reward = await library.claimCheckin();
      Fluttertoast.showToast(
          msg: l10n.checkinClaimed(reward), gravity: ToastGravity.CENTER);
      widget.onClaimed?.call();
    } catch (_) {
      Fluttertoast.showToast(msg: l10n.checkinAlreadyClaimed);
    }
    await _load();
    if (mounted) {
      setState(() => _claiming = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final status = _status;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: kSurface, borderRadius: BorderRadius.circular(14)),
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Expanded(
                child: Text(l10n.checkinTitle,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold)),
              ),
              if (status != null && status.streak > 0)
                Text(l10n.checkinStreak(status.streak),
                    style: const TextStyle(color: kMuted, fontSize: 12)),
            ]),
            const SizedBox(height: 12),
            if (status == null)
              const SizedBox(
                  height: 64, child: Center(child: CircularProgressIndicator()))
            else
              Row(children: [
                for (var i = 0; i < status.rewards.length; i++)
                  Expanded(child: _day(status, i)),
              ]),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const Key('checkin-claim'),
                onPressed: status == null || status.claimedToday || _claiming
                    ? null
                    : _claim,
                child: Text(status == null
                    ? l10n.loading
                    : status.claimedToday
                        ? l10n.checkinDone
                        : l10n.checkinClaim(status.nextReward)),
              ),
            ),
            Center(
                child: TextButton.icon(
                    onPressed: () =>
                        Navigator.pushNamed(context, '/notifications'),
                    icon: const Icon(Icons.notifications_outlined, size: 18),
                    label: Text(l10n.notificationsRewardAction))),
          ]),
    );
  }

  Widget _day(CheckinStatus status, int i) {
    final cycle = status.rewards.length;
    // days already taken in the current 7-day cycle
    final taken = status.streak == 0
        ? 0
        : (status.claimedToday
            ? (status.streak - 1) % cycle + 1
            : status.streak % cycle);
    final done = i < taken;
    final isNext = !status.claimedToday && i == status.nextIndex;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 2),
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: done
            ? kAccent.withOpacity(0.25)
            : (isNext ? kGold.withOpacity(0.18) : Colors.white10),
        borderRadius: BorderRadius.circular(8),
        border: isNext ? Border.all(color: kGold) : null,
      ),
      child: Column(children: [
        Icon(done ? Icons.check_circle : Icons.monetization_on,
            size: 18, color: done ? kAccent : kGold),
        const SizedBox(height: 4),
        Text('+${status.rewards[i]}', style: const TextStyle(fontSize: 12)),
        Text(context.l10n.checkinDay(i + 1),
            maxLines: 1,
            overflow: TextOverflow.fade,
            softWrap: false,
            style: const TextStyle(fontSize: 10, color: kMuted)),
      ]),
    );
  }
}

// Shown once per launch when today's reward is still waiting.
Future<void> showCheckinPopupIfNeeded(BuildContext context) async {
  if (!dailyRewardsEnabled || !account.isRegistered) return;
  try {
    final status = await library.checkinStatus();
    if (status.claimedToday ||
        !context.mounted ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16),
        child: CheckinCard(onClaimed: () => Navigator.of(context).pop()),
      ),
    );
  } catch (_) {}
}
