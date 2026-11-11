import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';

enum AppUpdate { none, recommended, required }

// What the server says about this build (get_app_config). Edited in
// app_settings, so no app update is needed to force an update or close the
// service for maintenance.
@immutable
class AppConfig {
  const AppConfig(
      {this.update = AppUpdate.none,
      this.latestBuild,
      this.storeUrl,
      this.maintenance = false,
      this.message});

  factory AppConfig.fromJson(Map<String, dynamic> json) => AppConfig(
        update: switch (json['update']) {
          'required' => AppUpdate.required,
          'recommended' => AppUpdate.recommended,
          _ => AppUpdate.none,
        },
        latestBuild: json['latest_build'] as int?,
        storeUrl: json['store_url'] as String?,
        maintenance: json['maintenance'] == true,
        message: json['message'] as String?,
      );

  final AppUpdate update;
  final int? latestBuild;
  final String? storeUrl;
  final bool maintenance;
  final String? message;
}

// Fails open: until the server answers (offline, old backend), nothing is
// blocked. Asked at start and when the app returns to the foreground, at most
// every [minInterval]. Sends only the platform and the build number, so it
// may run before the consent screen.
class AppConfigService extends ValueNotifier<AppConfig>
    with WidgetsBindingObserver {
  AppConfigService(
      {MethodChannel channel = const MethodChannel('dramaru/app_info'),
      Future<dynamic> Function(Map<String, dynamic> params)? fetch,
      this.minInterval = const Duration(minutes: 5)})
      : _channel = channel,
        _fetch = fetch ?? ((p) => Request.rpc('get_app_config', p)),
        super(const AppConfig());

  static const _dismissedKey = 'update_dismissed_build';

  final MethodChannel _channel;
  final Future<dynamic> Function(Map<String, dynamic>) _fetch;
  final Duration minInterval;
  final Stopwatch _sinceRefresh = Stopwatch();
  Future<void>? _refreshing;
  bool _buildRead = false;
  int? _build;
  bool _started = false;

  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    unawaited(refresh(force: true));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(refresh());
  }

  String? get _platform => switch (defaultTargetPlatform) {
        TargetPlatform.iOS => 'ios',
        TargetPlatform.android => 'android',
        _ => null,
      };

  Future<int?> _buildNumber() async {
    if (!_buildRead) {
      try {
        _build = await _channel.invokeMethod<int>('build');
      } catch (_) {
        // no native side (tests, other platforms): updates are not checked
      }
      _buildRead = true;
    }
    return _build;
  }

  Future<void> refresh({bool force = false}) {
    if (_refreshing != null) return _refreshing!;
    if (!force &&
        _sinceRefresh.isRunning &&
        _sinceRefresh.elapsed < minInterval) {
      return Future.value();
    }
    return _refreshing = _load().whenComplete(() => _refreshing = null);
  }

  Future<void> _load() async {
    try {
      final res = await _fetch({
        'p_platform': _platform,
        'p_build': await _buildNumber(),
      }).timeout(const Duration(seconds: 10));
      if (res is Map) value = AppConfig.fromJson(res.cast<String, dynamic>());
      _sinceRefresh
        ..reset()
        ..start();
    } catch (_) {
      // keep the last answer; the next foreground check retries
    }
  }

  // The offer to update is shown once per newer build.
  Future<bool> isDismissed(int build) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return (prefs.getInt(_dismissedKey) ?? 0) >= build;
    } catch (_) {
      return false;
    }
  }

  Future<void> dismiss(int build) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_dismissedKey, build);
    } catch (_) {}
  }
}

final appConfig = AppConfigService();
