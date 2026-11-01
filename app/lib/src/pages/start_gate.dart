import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/pages/consent_page.dart';
import 'package:phim_ngan_ai/src/service/consent_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/pages/drama_channel.dart';
import 'package:phim_ngan_ai/src/theme.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';

// The home route: the consent screen until the viewer has agreed to the
// processing of personal data (no account exists before that), then the
// tabs. Goes back to the consent screen when the consent is withdrawn.
class StartGate extends StatefulWidget {
  const StartGate({super.key});

  @override
  State<StartGate> createState() => _StartGateState();
}

class _StartGateState extends State<StartGate> {
  @override
  void initState() {
    super.initState();
    consent.addListener(_onConsentChanged);
    account.identity.addListener(_onIdentityChanged);
    consent.start();
  }

  @override
  void dispose() {
    consent.removeListener(_onConsentChanged);
    account.identity.removeListener(_onIdentityChanged);
    super.dispose();
  }

  void _onIdentityChanged() {
    if (!mounted) return;
    // Dispose cached libraries and players belonging to the previous viewer.
    Navigator.of(context).popUntil((route) => route.isFirst);
    setState(() {});
  }

  // consent withdrawn: close everything opened on top of the tabs
  void _onConsentChanged() {
    if (mounted && consent.status == ConsentStatus.required) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: consent,
      builder: (context, child) => switch (consent.status) {
        ConsentStatus.checking => const _Splash(),
        ConsentStatus.required => const ConsentPage(),
        ConsentStatus.given =>
          DramaChannelView(key: ValueKey(account.identity.value)),
      },
    );
  }
}

class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(context.l10n.appTitle,
              style:
                  const TextStyle(fontSize: 28, fontWeight: FontWeight.bold)),
          const SizedBox(height: 20),
          const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2, color: kAccent)),
        ]),
      ),
    );
  }
}
