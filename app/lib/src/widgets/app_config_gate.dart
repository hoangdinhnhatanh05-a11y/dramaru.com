import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/app_config_service.dart';
import 'package:phim_ngan_ai/src/theme.dart';

// Wraps every screen (MaterialApp.builder). Maintenance and a required update
// replace the whole app, so players and requests stop; it starts again from
// the start screen once the server allows it. A newer optional build is
// offered with a banner that can be closed.
class AppConfigGate extends StatefulWidget {
  const AppConfigGate({super.key, required this.child, this.service});

  final Widget child;
  final AppConfigService? service;

  @override
  State<AppConfigGate> createState() => _AppConfigGateState();
}

class _AppConfigGateState extends State<AppConfigGate> {
  AppConfigService get _service => widget.service ?? appConfig;
  // the build whose offer is known to be closed on this device
  int? _dismissed;
  int? _checked;

  @override
  void initState() {
    super.initState();
    _service.addListener(_onConfig);
    _onConfig();
  }

  @override
  void dispose() {
    _service.removeListener(_onConfig);
    super.dispose();
  }

  void _onConfig() {
    final latest = _service.value.latestBuild;
    if (latest != null && latest != _checked) {
      _checked = latest;
      _service.isDismissed(latest).then((closed) {
        if (closed && mounted) setState(() => _dismissed = latest);
      });
    }
    if (mounted) setState(() {});
  }

  void _openStore(String url) =>
      launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final config = _service.value;
    if (config.maintenance) {
      return _BlockingPage(
        key: const Key('maintenance-page'),
        icon: Icons.construction_outlined,
        title: l10n.maintenanceTitle,
        body: config.message ?? l10n.maintenanceBody,
        action: l10n.retry,
        onPressed: () => _service.refresh(force: true),
      );
    }
    final store = config.storeUrl;
    if (config.update == AppUpdate.required) {
      return _BlockingPage(
        key: const Key('update-required-page'),
        icon: Icons.system_update_outlined,
        title: l10n.updateRequiredTitle,
        body: l10n.updateRequiredBody,
        action: l10n.updateAction,
        onPressed: store == null ? null : () => _openStore(store),
      );
    }
    final latest = config.latestBuild;
    final offer = config.update == AppUpdate.recommended &&
        store != null &&
        latest != null &&
        _dismissed != latest;
    return Stack(fit: StackFit.expand, children: [
      widget.child,
      if (offer)
        Positioned(
          left: 12,
          right: 12,
          top: 0,
          child: SafeArea(
            child: Material(
              key: const Key('update-banner'),
              color: kSurface,
              elevation: 6,
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
                child: Row(children: [
                  const Icon(Icons.system_update_outlined, color: kAccent),
                  const SizedBox(width: 12),
                  Expanded(child: Text(l10n.updateAvailable)),
                  TextButton(
                    key: const Key('update-banner-open'),
                    onPressed: () => _openStore(store),
                    child: Text(l10n.updateAction,
                        style: const TextStyle(color: kAccent)),
                  ),
                  // no tooltip: this sits above the Navigator, without an
                  // Overlay to show one in
                  Semantics(
                    label: l10n.close,
                    button: true,
                    child: IconButton(
                      key: const Key('update-banner-close'),
                      icon: const Icon(Icons.close, color: Colors.white54),
                      onPressed: () {
                        setState(() => _dismissed = latest);
                        _service.dismiss(latest);
                      },
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
    ]);
  }
}

class _BlockingPage extends StatelessWidget {
  const _BlockingPage(
      {super.key,
      required this.icon,
      required this.title,
      required this.body,
      required this.action,
      required this.onPressed});

  final IconData icon;
  final String title;
  final String body;
  final String action;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.black,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(32),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 48, color: Colors.white),
                const SizedBox(height: 20),
                Text(title,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 22, fontWeight: FontWeight.w700)),
                const SizedBox(height: 12),
                Text(body,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: kMuted)),
                const SizedBox(height: 24),
                FilledButton(onPressed: onPressed, child: Text(action)),
              ]),
            ),
          ),
        ),
      );
}
