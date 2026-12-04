import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../config.dart';
import '../solutions/minidrama/utils/request.dart';
import 'age_gate_service.dart';
import 'reminder_plan.dart';

// Bridges native APNs (iOS) / FCM (Android) tokens and remote notification taps
// to our Supabase RPCs (save_mobile_push_token / remove_mobile_push_token).
// Gracefully becomes a no-op when running on unsupported platforms, simulators
// without APNs, or Android builds without google-services.json.
class PushTokenService {
  static const _channel = MethodChannel('dramaru/push_token');

  String? _token;
  String _environment = 'production';
  String? _lastSyncedSignature;
  bool _initialized = false;
  void Function(String?)? _onTap;
  VoidCallback? _onTokenReceived;

  String? get token => _token;

  Future<void> initialize({
    required void Function(String?) onTap,
    VoidCallback? onTokenReceived,
  }) async {
    _onTap = onTap;
    _onTokenReceived = onTokenReceived;
    if (_initialized || kIsWeb || !(Platform.isIOS || Platform.isAndroid)) {
      return;
    }
    _initialized = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onToken') {
        _storeToken(call.arguments);
        _onTokenReceived?.call();
      } else if (call.method == 'onTap' && call.arguments is String) {
        _onTap?.call(call.arguments as String);
      }
    });
    try {
      final initial = await _channel
          .invokeMethod<String>('getInitialPayload')
          .timeout(const Duration(seconds: 3));
      if (initial != null && initial.isNotEmpty) {
        _onTap?.call(initial);
      }
    } catch (_) {}
  }

  void _storeToken(dynamic raw) {
    if (raw is! Map) return;
    final tok = (raw['token'] as String?)?.trim();
    if (tok == null || tok.isEmpty) return;
    _token = tok;
    final env = raw['environment'] as String?;
    _environment = env == 'sandbox' ? 'sandbox' : 'production';
  }

  Future<void> requestRegistration() async {
    if (kIsWeb || !(Platform.isIOS || Platform.isAndroid)) return;
    try {
      final result = await _channel
          .invokeMethod<dynamic>('register')
          .timeout(const Duration(seconds: 5));
      _storeToken(result);
    } catch (_) {}
  }

  Future<void> sync({
    required String? userId,
    required bool isRegistered,
    required bool permitted,
    required ReminderPreferences preferences,
    required String timezone,
  }) async {
    if (kIsWeb || !(Platform.isIOS || Platform.isAndroid)) return;
    final platform = Platform.isIOS ? 'ios' : 'android';

    if (userId == null || !permitted || !preferences.anyEnabled) {
      if (_token != null && _lastSyncedSignature != null) {
        try {
          await Request.rpc('remove_mobile_push_token', {
            'p_platform': platform,
            'p_token': _token,
          }).timeout(const Duration(seconds: 10));
        } catch (_) {}
      }
      _lastSyncedSignature = null;
      return;
    }

    if (_token == null) {
      await requestRegistration();
    }
    final tok = _token;
    if (tok == null || tok.isEmpty) return;

    final includeAdult =
        Platform.isAndroid && adultContentAvailable && await ageGate.includeAdult();
    final rewards = preferences.rewards && isRegistered && dailyRewardsEnabled;
    final cont = preferences.continueWatching && isRegistered;
    final reco = preferences.recommendations;
    final sig = [
      userId,
      platform,
      tok,
      _environment,
      rewards,
      cont,
      reco,
      includeAdult,
      preferences.formattedTime,
      timezone,
    ].join('|');
    if (sig == _lastSyncedSignature) return;

    try {
      await Request.rpc('save_mobile_push_token', {
        'p_platform': platform,
        'p_token': tok,
        'p_apns_environment': _environment,
        'p_rewards': rewards,
        'p_continue': cont,
        'p_recommendations': reco,
        'p_include_adult': includeAdult,
        'p_reward_time': preferences.formattedTime,
        'p_timezone': timezone,
      }).timeout(const Duration(seconds: 10));
      _lastSyncedSignature = sig;
    } catch (_) {
      // Safe when backend migration 20261204000200 is not applied yet or offline.
    }
  }
}

final pushTokens = PushTokenService();
