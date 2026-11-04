import 'dart:async';
import 'package:flutter/widgets.dart';

final playbackRouteObserver = RouteObserver<ModalRoute<dynamic>>();

/// Playback belongs to the visible route, selected tab and foreground app.
/// Hiding is synchronous; resuming waits until navigation has finished updating.
class PlaybackScope with RouteAware, WidgetsBindingObserver {
  PlaybackScope({required this.onHidden, required this.onVisible}) {
    WidgetsBinding.instance.addObserver(this);
  }

  final VoidCallback onHidden;
  final VoidCallback onVisible;
  ModalRoute<dynamic>? _route;
  bool _active = true;
  bool _covered = false;
  bool _disposed = false;
  int _revision = 0;

  bool get allowed =>
      !_disposed &&
      _active &&
      !_covered &&
      _route?.isCurrent == true &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  set active(bool value) {
    if (_active == value) return;
    _active = value;
    _changed();
  }

  void bind(BuildContext context) {
    final route = ModalRoute.of(context);
    if (_route == route) return;
    playbackRouteObserver.unsubscribe(this);
    _route = route;
    _covered = route?.isCurrent != true;
    if (route != null) playbackRouteObserver.subscribe(this, route);
  }

  void _changed() {
    final revision = ++_revision;
    if (!allowed) {
      onHidden();
    } else {
      scheduleMicrotask(() {
        if (revision == _revision && allowed) onVisible();
      });
    }
  }

  @override
  void didPush() => _changed();

  @override
  void didPushNext() {
    _covered = true;
    _changed();
  }

  @override
  void didPopNext() {
    _covered = false;
    _changed();
  }

  @override
  void didPop() {
    _covered = true;
    _changed();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _changed();

  void dispose() {
    _disposed = true;
    _revision++;
    onHidden();
    playbackRouteObserver.unsubscribe(this);
    WidgetsBinding.instance.removeObserver(this);
  }
}
