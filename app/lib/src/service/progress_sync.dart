import 'dart:async';
import 'dart:convert';
import 'package:flutter/widgets.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'account_service.dart';
import 'consent_service.dart';
import 'progress_queue.dart';
import '../config.dart';

class ProgressSync with WidgetsBindingObserver {
  static final _key = 'watch.pending.v1:${Uri.parse(supabaseUrl).origin}';
  final changes = ValueNotifier(0);
  SharedPreferences? _prefs;
  late final queue = ProgressQueue(
      send: _send,
      persist: (data) async {
        await _prefs?.setString(_key, jsonEncode(data));
      },
      onSaved: () => changes.value++);
  Future<void>? _initializing;

  Future<void> initialize() => _initializing ??= _initialize();
  Future<void> _initialize() async {
    Map<String, dynamic>? restored;
    try {
      _prefs = await SharedPreferences.getInstance();
      final raw = _prefs!.getString(_key);
      if (raw != null) restored = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {}
    await queue.bind(account.isRegistered ? account.userId : null,
        restored: restored);
    account.identity.addListener(_identityChanged);
    consent.addListener(_tryFlush);
    Connectivity().onConnectivityChanged.listen((states) {
      if (states.any((s) => s != ConnectivityResult.none)) _tryFlush();
    });
    WidgetsBinding.instance.addObserver(this);
    _tryFlush();
  }

  void _identityChanged() {
    // bind clears the old queue synchronously, before another screen can save.
    unawaited(queue
        .bind(account.isRegistered ? account.userId : null)
        .then((_) => _tryFlush())
        .catchError((_) {}));
    changes.value++;
  }

  void _tryFlush() {
    if (account.isRegistered &&
        consent.status == ConsentStatus.given &&
        queue.owner == account.userId) {
      unawaited(queue.flush().catchError((_) {}));
    }
  }

  Future<void> save(
      String owner, String dramaId, int episode, int seconds) async {
    if (!account.isRegistered || owner != account.userId) return;
    await queue.enqueue(owner,
        WatchProgress(dramaId, episode, seconds, DateTime.now().toUtc()));
    _tryFlush();
  }

  Future<void> _send(String owner, WatchProgress p) async {
    final client = Supabase.instance.client;
    final session = client.auth.currentSession;
    if (!account.isRegistered || session == null || session.user.id != owner) {
      throw StateError('Account changed');
    }
    // Explicit token prevents an in-flight request from taking the next account's token.
    await client
        .rpc('save_progress_at', params: {
          'p_drama_id': p.dramaId,
          'p_episode_number': p.episode,
          'p_position_seconds': p.seconds,
          'p_watched_at': p.watchedAt.toUtc().toIso8601String()
        })
        .setHeader('Authorization', 'Bearer ${session.accessToken}')
        .timeout(const Duration(seconds: 15));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _tryFlush();
  }
}

final progressSync = ProgressSync();
