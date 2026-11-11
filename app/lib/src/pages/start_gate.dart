import 'package:phim_ngan_ai/src/pages/account_sheet.dart';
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
    // Signing in from the player keeps the player: it reloads episode access
    // and its progress owner for the new account itself.
    final kept = pageKeptOnSignIn;
    Navigator.of(context)
        .popUntil((route) => route.isFirst || identical(route, kept));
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
        // _onIdentityChanged rebuilds this gate; each viewer gets fresh state.
        ConsentStatus.given => GenreGate(
            key: ValueKey(account.identity.value),
            userId: account.isRegistered ? account.identity.value : null,
            child: DramaChannelView(key: ValueKey(account.identity.value))),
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

// Public widget so the account-scoped cache and RPC boundary can be tested
// without booting Supabase, the player or the full application shell.
class GenreGate extends StatefulWidget {
  const GenreGate(
      {super.key,
      required this.userId,
      this.loadPreferences,
      this.child = const DramaChannelView()});
  final String? userId;
  final Future<Map<String, dynamic>> Function()? loadPreferences;
  final Widget child;
  @override
  State<GenreGate> createState() => _GenreGateState();
}

class _GenreGateState extends State<GenreGate> {
  static const _timeout = Duration(seconds: 3);
  bool? _needed;
  int _generation = 0;
  String get _key => 'reco.onboarded.${widget.userId}';
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant GenreGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId) {
      _needed = null;
      _load();
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    final key = _key;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted || generation != _generation) return;
      // A completed/ skipped choice on this device never waits for the server.
      if (widget.userId == null || prefs.getBool(key) == true) {
        setState(() => _needed = false);
        return;
      }
      final state = await (widget.loadPreferences?.call() ??
              Request.rpc('get_genre_prefs')
                  .then((value) => value as Map<String, dynamic>))
          .timeout(_timeout);
      if (!mounted || generation != _generation) return;
      if (state['onboarded'] == true) await prefs.setBool(key, true);
      if (mounted && generation == _generation) {
        setState(() =>
            _needed = state['enabled'] == true && state['onboarded'] != true);
      }
    } catch (_) {
      // Offline/slow launch remains usable; retry on the next account launch.
      if (mounted && generation == _generation) setState(() => _needed = false);
    }
  }

  Future<void> _save(List<String> tags) async {
    final owner = widget.userId;
    final key = _key;
    final prefs = await SharedPreferences.getInstance();
    try {
      await Request.rpc('set_genre_prefs', {'p_tags': tags}).timeout(_timeout);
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
          : widget.child;
}
