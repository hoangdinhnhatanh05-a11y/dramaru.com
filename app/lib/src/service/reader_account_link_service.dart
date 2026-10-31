import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:phim_ngan_ai/src/config.dart';

enum ReaderAccountLinkResult { opened, canceled, unavailable, failed }

// An environment URL never opens a browser by itself. StoreKit must report
// eligibility for the same static Info.plist URL in this signed iOS build.
class ReaderAccountLinkService extends ChangeNotifier {
  ReaderAccountLinkService({
    MethodChannel channel = const MethodChannel('dramaru/reader_account_link'),
    String expectedUrl = iosAccountLinkUrl,
    bool Function()? enabled,
  })  : _channel = channel,
        _expectedUrl = expectedUrl,
        _enabled = enabled ??
            (() => Platform.isIOS && readerMode && !purchasesEnabled);

  final MethodChannel _channel;
  final String _expectedUrl;
  final bool Function() _enabled;
  Uri? _url;
  bool _opening = false;
  bool _disposed = false;
  Future<void>? _refreshing;

  Uri? get url => _enabled() ? _url : null;
  bool get opening => _opening;

  static bool _valid(Uri? url) =>
      url != null &&
      url.scheme == 'https' &&
      url.host.isNotEmpty &&
      url.host != 'localhost' &&
      !url.host.endsWith('.local') &&
      url.userInfo.isEmpty &&
      !url.hasQuery &&
      !url.hasFragment;

  Future<void> refresh() =>
      _refreshing ??= _refresh().whenComplete(() => _refreshing = null);

  Future<void> _refresh() async {
    Uri? next;
    if (_enabled() && _valid(Uri.tryParse(_expectedUrl))) {
      try {
        final nativeUrl = await _channel
            .invokeMethod<String>('availableUrl')
            .timeout(const Duration(seconds: 5));
        final parsed = nativeUrl == null ? null : Uri.tryParse(nativeUrl);
        if (nativeUrl == _expectedUrl && _valid(parsed)) next = parsed;
      } catch (_) {/* Missing entitlement, old iOS, network or plugin: hide. */}
    }
    if (!_disposed) {
      _url = next;
      notifyListeners();
    }
  }

  Future<ReaderAccountLinkResult> open() async {
    final current = url;
    if (_disposed || _opening || current == null) {
      return ReaderAccountLinkResult.unavailable;
    }
    _opening = true;
    notifyListeners();
    try {
      // Apple requires open() immediately on a deliberate tap, using the
      // eligibility checked before displaying the link, not a new canOpen call.
      final opened =
          await _channel.invokeMethod<bool>('open', current.toString());
      return opened == true
          ? ReaderAccountLinkResult.opened
          : ReaderAccountLinkResult.canceled;
    } on PlatformException catch (e) {
      if (e.code == 'UNAVAILABLE') _url = null;
      return e.code == 'UNAVAILABLE'
          ? ReaderAccountLinkResult.unavailable
          : ReaderAccountLinkResult.failed;
    } catch (_) {
      return ReaderAccountLinkResult.failed;
    } finally {
      _opening = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

final readerAccountLink = ReaderAccountLinkService();
