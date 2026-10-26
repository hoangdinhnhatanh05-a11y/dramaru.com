import 'package:flutter/material.dart';
import '../localization/l10n.dart';
import '../service/screen_protection_service.dart';

// Covers the entire Navigator: player, feed, dialogs and account pages. Keep
// routes mounted so their state survives, but remove their paint and semantics.
class ScreenProtectionBoundary extends StatelessWidget {
  const ScreenProtectionBoundary(
      {super.key, required this.child, this.service});
  final Widget child;
  final ScreenProtectionService? service;

  @override
  Widget build(BuildContext context) {
    final guard = service ?? screenProtection;
    return ValueListenableBuilder<ScreenProtectionStatus>(
      valueListenable: guard,
      builder: (context, status, _) => Stack(fit: StackFit.expand, children: [
        Offstage(
            offstage: guard.blocked,
            child: TickerMode(enabled: !guard.blocked, child: child)),
        if (guard.blocked)
          Material(
              color: Colors.black,
              child: SafeArea(
                  child: Center(
                      child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.screen_lock_portrait_outlined,
                      size: 42, color: Colors.white),
                  const SizedBox(height: 20),
                  Text(
                      status == ScreenProtectionStatus.captured
                          ? context.l10n.captureBlockedTitle
                          : context.l10n.captureCheckingTitle,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 22, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 12),
                  if (status == ScreenProtectionStatus.captured)
                    Text(context.l10n.captureBlockedBody,
                        textAlign: TextAlign.center),
                  if (status == ScreenProtectionStatus.unavailable) ...[
                    Text(context.l10n.captureUnavailable,
                        textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    FilledButton(
                        onPressed: guard.initialize,
                        child: Text(context.l10n.retry)),
                  ],
                ]),
              )))),
      ]),
    );
  }
}
