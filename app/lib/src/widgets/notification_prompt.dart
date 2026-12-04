import 'package:flutter/material.dart';
import '../localization/l10n.dart';
import '../service/reminder_service.dart';
import '../theme.dart';

bool _promptVisible = false;

// Shown once per install after consent if the viewer has not yet been invited
// and has not already granted OS notification permission. Tapping «Включить»
// requests OS permission and enables all available notification categories.
Future<void> showNotificationPromptIfNeeded(
  BuildContext context, {
  ReminderService? service,
}) async {
  final target = service ?? reminders;
  if (_promptVisible || !target.ready || target.userId == null) return;
  if (target.prompted) return;
  if (target.permitted) {
    await target.autoEnableIfPermitted();
    return;
  }
  if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) return;

  _promptVisible = true;
  try {
    final text = context.l10n;
    final allow = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: kSurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        icon: const Icon(Icons.notifications_active_outlined,
            color: kGold, size: 42),
        title: Text(text.notificationsPromptTitle, textAlign: TextAlign.center),
        content: Text(
          text.notificationsPromptBody,
          textAlign: TextAlign.center,
          style: const TextStyle(color: kMuted, height: 1.45),
        ),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          TextButton(
            key: const Key('notif-prompt-later'),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(text.notificationsPromptLater),
          ),
          FilledButton(
            key: const Key('notif-prompt-allow'),
            style: FilledButton.styleFrom(backgroundColor: kAccent),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(text.notificationsPromptAllow),
          ),
        ],
      ),
    );
    if (allow == true) {
      await target.enableAll();
    } else {
      await target.markPrompted();
    }
  } finally {
    _promptVisible = false;
  }
}
