import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum ScreenProtectionStatus {
  checking,
  protected,
  captured,
  unavailable,
  unsupported
}

class ScreenProtectionService extends ValueNotifier<ScreenProtectionStatus> {
  ScreenProtectionService({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('dramaru/screen_protection'),
        super(ScreenProtectionStatus.checking);

  final MethodChannel _channel;
  Future<void>? _initializing;
  int _eventGeneration = 0;

  bool get blocked =>
      value != ScreenProtectionStatus.protected &&
      value != ScreenProtectionStatus.unsupported;

  Future<void> initialize() =>
      _initializing ??= _initialize().whenComplete(() => _initializing = null);

  Future<void> _initialize() async {
    value = ScreenProtectionStatus.checking;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'captureChanged' && call.arguments is bool) {
        _eventGeneration++;
        _setCaptured(call.arguments as bool);
      } else if (call.method == 'protectionUnavailable') {
        _eventGeneration++;
        value = ScreenProtectionStatus.unavailable;
      }
    });
    final generation = _eventGeneration;
    try {
      final captured = await _channel
          .invokeMethod<bool>('isCaptured')
          .timeout(const Duration(seconds: 5));
      if (generation == _eventGeneration) {
        if (captured == null) throw StateError('No native protection status');
        _setCaptured(captured);
      }
    } on PlatformException catch (error) {
      if (generation == _eventGeneration) {
        value = error.code == 'UNSUPPORTED_ANDROID_VERSION'
            ? ScreenProtectionStatus.unsupported
            : ScreenProtectionStatus.unavailable;
      }
    } catch (_) {
      if (generation == _eventGeneration) {
        value = ScreenProtectionStatus.unavailable;
      }
    }
  }

  void _setCaptured(bool captured) {
    value = captured
        ? ScreenProtectionStatus.captured
        : ScreenProtectionStatus.protected;
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    super.dispose();
  }
}

final screenProtection = ScreenProtectionService();
