import 'package:phim_ngan_ai/src/pages/genre_preferences_page.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/material.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/pages/consent_page.dart';
import 'package:phim_ngan_ai/src/service/consent_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/pages/drama_channel.dart';
import 'package:phim_ngan_ai/src/theme.dart';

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
    consent.start();
  }

  @override
  void dispose() {
    consent.removeListener(_onConsentChanged);
    super.dispose();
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
        ConsentStatus.given => ListenableBuilder(
            listenable: account,
            builder: (_, __) => _GenreGate(key: ValueKey(account.userId))),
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

class _GenreGate extends StatefulWidget {
  const _GenreGate({super.key});
  @override
  State<_GenreGate> createState() => _GenreGateState();
}

class _GenreGateState extends State<_GenreGate> {
  bool? _needed;
  String get _key => 'reco.onboarded.${account.userId}';
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final state = await Request.rpc('get_genre_prefs')
          .timeout(const Duration(seconds: 6));
      if (mounted) {
        setState(() => _needed = state['enabled'] == true &&
            state['onboarded'] != true &&
            prefs.getBool(_key) != true);
      }
    } catch (_) {
      // Offline launch remains usable; ask when the account can be read.
      if (mounted) setState(() => _needed = false);
    }
  }

  Future<void> _save(List<String> tags) async {
    final owner = account.userId;
    final key = _key;
    final prefs = await SharedPreferences.getInstance();
    try {
      await Request.rpc('set_genre_prefs', {'p_tags': tags})
          .timeout(const Duration(seconds: 6));
    } catch (_) {
      if (tags.isNotEmpty) rethrow;
    }
    await prefs.setBool(key, true);
    if (owner == account.userId) consent.recommendationChanges.value++;
  }

  @override
  Widget build(BuildContext context) => _needed == null
      ? const _Splash()
      : _needed!
          ? GenrePreferencesPage(
              save: _save, onDone: () => setState(() => _needed = false))
          : const DramaChannelView();
}
