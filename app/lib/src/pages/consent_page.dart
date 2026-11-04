import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/consent_service.dart';
import 'package:phim_ngan_ai/src/theme.dart';

// Legal pages of the website made for apps (no site navigation), shown in
// an in-app browser view.
Future<void> openLegalPage(String url) async {
  final uri = Uri.parse(url);
  try {
    if (await launchUrl(uri, mode: LaunchMode.inAppBrowserView)) {
      return;
    }
  } catch (_) {
    // no in-app browser view: the default browser below
  }
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}

// First launch: consent to the processing of personal data (required) and to
// newsletters (optional), before any account exists. Shown again after the
// consent is withdrawn in the profile, and for an existing account when the
// website has published a new version of the consent text. The button wording
// «Принять и продолжить» and the links to the terms and the privacy policy are
// what the consent text and the terms (acceptance, 1.3) describe.
class ConsentPage extends StatefulWidget {
  const ConsentPage({super.key});

  @override
  State<ConsentPage> createState() => _ConsentPageState();
}

class _ConsentPageState extends State<ConsentPage> {
  bool _pd = false;
  bool _marketing = false;
  bool _busy = false;
  late final TapGestureRecognizer _consentLink = TapGestureRecognizer()
    ..onTap = () => openLegalPage(consentUrl);

  @override
  void dispose() {
    _consentLink.dispose();
    super.dispose();
  }

  Future<void> _continue() async {
    setState(() => _busy = true);
    try {
      await consent.accept(marketing: _marketing);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  // "Я даю согласие на [обработку персональных данных]": the underlined part
  // opens the consent text.
  InlineSpan _pdLabel(AppLocalizations l10n) {
    final text = l10n.consentPd;
    final link = l10n.consentPdLink;
    final start = text.indexOf(link);
    if (start < 0) {
      return TextSpan(text: text);
    }
    return TextSpan(children: [
      TextSpan(text: text.substring(0, start)),
      TextSpan(
        text: link,
        recognizer: _consentLink,
        style: const TextStyle(
            decoration: TextDecoration.underline,
            decorationColor: Colors.white70),
      ),
      TextSpan(text: text.substring(start + link.length)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      key: const Key('consent-page'),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
            child: ConstrainedBox(
              constraints:
                  BoxConstraints(minHeight: constraints.maxHeight - 32),
              child: IntrinsicHeight(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Spacer(),
                    const Icon(Icons.play_circle_fill,
                        color: kAccent, size: 64),
                    const SizedBox(height: 12),
                    Text(l10n.appTitle,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            fontSize: 32, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 20),
                    Text(l10n.consentWelcome,
                        style: const TextStyle(
                            fontSize: 20, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 8),
                    Text(
                        consent.outdated
                            ? l10n.consentUpdatedIntro
                            : (hasCoinFeatures
                                ? l10n.consentIntro
                                : l10n.consentReaderIntro),
                        key: const Key('consent-intro'),
                        style: const TextStyle(color: kMuted, height: 1.35)),
                    const SizedBox(height: 20),
                    _CheckRow(
                      key: const Key('consent-pd'),
                      value: _pd,
                      onChanged:
                          _busy ? null : (value) => setState(() => _pd = value),
                      label: _pdLabel(l10n),
                    ),
                    const SizedBox(height: 4),
                    _CheckRow(
                      key: const Key('consent-marketing'),
                      value: _marketing,
                      onChanged: _busy
                          ? null
                          : (value) => setState(() => _marketing = value),
                      label: TextSpan(text: l10n.consentMarketing),
                    ),
                    Wrap(
                      children: [
                        TextButton.icon(
                          key: const Key('consent-terms'),
                          onPressed: () => openLegalPage(termsUrl),
                          icon:
                              const Icon(Icons.description_outlined, size: 18),
                          label: Text(l10n.termsOfUse),
                          style: TextButton.styleFrom(
                              foregroundColor: Colors.white70),
                        ),
                        TextButton.icon(
                          key: const Key('consent-privacy'),
                          onPressed: () => openLegalPage(privacyUrl),
                          icon:
                              const Icon(Icons.privacy_tip_outlined, size: 18),
                          label: Text(l10n.privacyPolicy),
                          style: TextButton.styleFrom(
                              foregroundColor: Colors.white70),
                        ),
                      ],
                    ),
                    const Spacer(),
                    const SizedBox(height: 16),
                    if (!_pd)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(l10n.consentRequiredHint,
                            textAlign: TextAlign.center,
                            style:
                                const TextStyle(color: kMuted, fontSize: 12)),
                      ),
                    SizedBox(
                      height: 48,
                      child: FilledButton(
                        key: const Key('consent-continue'),
                        onPressed: _pd && !_busy ? _continue : null,
                        child: _busy
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2))
                            : Text(l10n.consentContinue,
                                style: const TextStyle(fontSize: 16)),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(l10n.ageConfirm16,
                        key: const Key('consent-age'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: kMuted, fontSize: 12)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// A checkbox with a label that may contain a link; tapping the label (not
// the link) toggles the box.
class _CheckRow extends StatelessWidget {
  const _CheckRow(
      {super.key,
      required this.value,
      required this.onChanged,
      required this.label});

  final bool value;
  final ValueChanged<bool>? onChanged;
  final InlineSpan label;

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onChanged == null ? null : () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Checkbox(
            value: value,
            onChanged: onChanged == null ? null : (v) => onChanged(v ?? false),
            activeColor: kAccent,
            side: const BorderSide(color: Colors.white54, width: 1.5),
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            visualDensity: VisualDensity.compact,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text.rich(label,
                  style: const TextStyle(fontSize: 15, height: 1.35)),
            ),
          ),
        ]),
      ),
    );
  }
}
