import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/service/reader_account_link_service.dart';

class ReaderAccountLink extends StatefulWidget {
  const ReaderAccountLink({super.key, this.service, this.onReturned});
  final ReaderAccountLinkService? service;
  final Future<void> Function()? onReturned;

  @override
  State<ReaderAccountLink> createState() => _ReaderAccountLinkState();
}

class _ReaderAccountLinkState extends State<ReaderAccountLink> {
  ReaderAccountLinkService get _service => widget.service ?? readerAccountLink;
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    _service.refresh();
    _lifecycle = AppLifecycleListener(onResume: () => _service.refresh());
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    final result = await _service.open();
    if (!mounted) return;
    if (result == ReaderAccountLinkResult.failed ||
        result == ReaderAccountLinkResult.unavailable) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.accountLinkUnavailable)));
    }
    try {
      await (widget.onReturned?.call() ?? account.refreshWallet());
    } catch (_) {/* Resume/manual refresh retries an offline account check. */}
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _service,
        builder: (context, _) {
          final url = _service.url;
          if (url == null) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Semantics(
              link: true,
              child: InkWell(
                key: const Key('reader-account-link'),
                onTap: _service.opening ? null : _open,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(context.l10n.accountManageOnWebsite(url.host),
                      style: const TextStyle(
                          color: Color(0xFF64B5F6),
                          decoration: TextDecoration.underline,
                          decorationColor: Color(0xFF64B5F6),
                          fontSize: 16)),
                ),
              ),
            ),
          );
        },
      );
}
