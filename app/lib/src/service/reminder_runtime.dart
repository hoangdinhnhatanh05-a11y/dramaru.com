import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../config.dart';
import 'account_service.dart';
import 'consent_service.dart';
import 'library_service.dart';
import 'reminder_service.dart';

// Kept for the process lifetime. No permission request, guest creation or
// network access before the existing consent gate grants access.
class ReminderRuntime with WidgetsBindingObserver {
  bool _started = false;

  // once: «Повторить» after a failed startup runs main() again
  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    consent.addListener(_sync);
    Supabase.instance.client.auth.onAuthStateChange.listen((_) => _sync());
    _sync();
  }

  void _sync() {
    if (consent.status == ConsentStatus.checking) return;
    final owner = consent.status == ConsentStatus.given && account.isRegistered
        ? account.userId
        : null;
    unawaited(reminders.bindUser(owner).then((_) => _refresh(owner)));
  }

  Future<void> _refresh(String? owner) async {
    await reminders.refresh();
    if (owner == null || owner != account.userId || !dailyRewardsEnabled) {
      return;
    }
    try {
      await library.checkinStatus();
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _sync();
  }
}

final reminderRuntime = ReminderRuntime();
