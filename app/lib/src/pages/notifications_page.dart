import 'package:flutter/material.dart';
import '../config.dart';
import '../localization/l10n.dart';
import '../service/reminder_plan.dart';
import '../service/reminder_service.dart';
import '../theme.dart';

class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key, this.service});
  static const routeName = '/notifications';
  final ReminderService? service;
  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  ReminderService get service => widget.service ?? reminders;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    service.refresh();
  }

  Future<void> _change(ReminderPreferences value) async {
    setState(() => _busy = true);
    await service.setPreferences(value);
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _enableAll() async {
    setState(() => _busy = true);
    await service.enableAll();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _time() async {
    final value = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: service.preferences.hour,
        minute: service.preferences.minute,
      ),
    );
    if (value != null && mounted) {
      await _change(
        service.preferences.copyWith(hour: value.hour, minute: value.minute),
      );
    }
  }

  Future<void> _preview() async {
    setState(() => _busy = true);
    await service.preview();
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(service.failed
          ? context.l10n.somethingWentWrong
          : context.l10n.notificationsPreviewSent),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final text = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(text.notificationsTitle)),
      body: ListenableBuilder(
        listenable: service,
        builder: (context, _) {
          final prefs = service.preferences;
          final enabled = service.ready && service.userId != null && !_busy;
          final showRewardSwitch = dailyRewardsEnabled && service.isRegistered;
          final allOn = service.permitted &&
              prefs.continueWatching &&
              prefs.recommendations &&
              (!showRewardSwitch || prefs.rewards);
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: kSurface,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.notifications_active_outlined,
                        color: kGold, size: 36),
                    const SizedBox(height: 14),
                    Text(text.notificationsHeading,
                        style: const TextStyle(
                            fontSize: 22, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    Text(text.notificationsIntro,
                        style: const TextStyle(color: kMuted, height: 1.5)),
                    if (!allOn) ...[
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          key: const Key('notifications-enable-all'),
                          style:
                              FilledButton.styleFrom(backgroundColor: kAccent),
                          onPressed: enabled ? _enableAll : null,
                          icon: const Icon(Icons.notifications_on_outlined),
                          label: Text(text.notificationsEnableAll),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 20),
              if (service.failed || !service.ready)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(text.notificationsError,
                      style: const TextStyle(color: kAccent)),
                ),
              if (!service.permitted) ...[
                Text(text.notificationsPermissionHint,
                    style: const TextStyle(color: kMuted, height: 1.4)),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: enabled
                        ? () async {
                            if (!await service.driver.openSettings() &&
                                context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                    content: Text(text.somethingWentWrong)),
                              );
                            }
                          }
                        : null,
                    icon: const Icon(Icons.settings_outlined),
                    label: Text(text.notificationsSystemSettings),
                  ),
                ),
              ],
              if (showRewardSwitch) ...[
                SwitchListTile(
                  key: const Key('reward-reminder-switch'),
                  contentPadding: EdgeInsets.zero,
                  activeTrackColor: kAccent,
                  title: Text(text.notificationsRewards),
                  subtitle: Text(text.notificationsRewardsHint),
                  value: prefs.rewards,
                  onChanged: enabled
                      ? (value) => _change(prefs.copyWith(rewards: value))
                      : null,
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.schedule, color: kMuted),
                  title: Text(text.notificationsRewardTime),
                  subtitle: Text(text.notificationsLocalTime),
                  trailing: Text(
                    TimeOfDay(hour: prefs.hour, minute: prefs.minute)
                        .format(context),
                    style: const TextStyle(fontSize: 16, color: kGold),
                  ),
                  onTap: enabled && prefs.rewards ? _time : null,
                ),
                const Divider(height: 28),
              ] else if (dailyRewardsEnabled && !service.isRegistered) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.card_giftcard_outlined,
                      color: kMuted),
                  title: Text(text.notificationsRewards),
                  subtitle: Text(text.notificationsRewardsGuestHint),
                ),
                const Divider(height: 28),
              ],
              SwitchListTile(
                key: const Key('continue-reminder-switch'),
                contentPadding: EdgeInsets.zero,
                activeTrackColor: kAccent,
                title: Text(text.notificationsContinue),
                subtitle: Text(text.notificationsContinueHint),
                value: prefs.continueWatching,
                onChanged: enabled
                    ? (value) =>
                        _change(prefs.copyWith(continueWatching: value))
                    : null,
              ),
              const Divider(height: 28),
              SwitchListTile(
                key: const Key('reco-reminder-switch'),
                contentPadding: EdgeInsets.zero,
                activeTrackColor: kAccent,
                title: Text(text.notificationsRecommendations),
                subtitle: Text(text.notificationsRecommendationsHint),
                value: prefs.recommendations,
                onChanged: enabled
                    ? (value) =>
                        _change(prefs.copyWith(recommendations: value))
                    : null,
              ),
              const SizedBox(height: 20),
              Text(text.notificationsPrivacy,
                  style: const TextStyle(color: kMuted, height: 1.5)),
              const SizedBox(height: 20),
              OutlinedButton.icon(
                onPressed: enabled && service.permitted ? _preview : null,
                icon: const Icon(Icons.send_outlined),
                label: Text(text.notificationsPreview),
              ),
            ],
          );
        },
      ),
    );
  }
}
