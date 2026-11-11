import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:phim_ngan_ai/src/localization/l10n.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/theme.dart';

// A single flow handles both existing and new email accounts.
enum AccountSheetMode { login }

// The page a sign-in started from, while its sheet is open, when that page
// stays open after the account changes (the player on a locked episode).
// StartGate then closes only what lies above it; the page itself reloads
// what belongs to the new account. Null: StartGate goes back to the tabs.
Route<dynamic>? get pageKeptOnSignIn => _keptPage;
Route<dynamic>? _keptPage;

// Email + 6-digit code, or email + password for accounts that have one (the
// App Store review demo account). Returns true when the viewer is signed in
// with email; null when StartGate already closed the sheet because the
// account changed. [reason] replaces the subtitle, e.g. why a purchase needs
// a saved account. [keepPage]: see [pageKeptOnSignIn].
Future<bool?> showAccountSheet(BuildContext context, AccountSheetMode mode,
    {String? reason, bool keepPage = false}) async {
  final page = keepPage ? ModalRoute.of(context) : null;
  if (page != null) _keptPage = page;
  try {
    return await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      // a tall form (small phone, large text) stays below the status bar
      useSafeArea: true,
      backgroundColor: kSurface,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (context) => _AccountSheet(mode: mode, reason: reason),
    );
  } finally {
    if (page != null && identical(_keptPage, page)) _keptPage = null;
  }
}

class _AccountSheet extends StatefulWidget {
  const _AccountSheet({required this.mode, this.reason});

  final AccountSheetMode mode;
  final String? reason;

  @override
  State<_AccountSheet> createState() => _AccountSheetState();
}

class _AccountSheetState extends State<_AccountSheet> {
  // the server refuses a new code to the same address sooner than this
  static const _resendSeconds = 60;

  final _email = TextEditingController();
  final _code = TextEditingController();
  final _password = TextEditingController();
  bool _codeSent = false;
  bool _withPassword = false;
  bool _busy = false;
  String? _error;
  int _resendIn = 0;
  Timer? _resendTimer;

  String get _address => _email.text.trim().toLowerCase();

  bool get _validEmail =>
      RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(_address);

  @override
  void dispose() {
    _resendTimer?.cancel();
    _email.dispose();
    _code.dispose();
    _password.dispose();
    super.dispose();
  }

  void _startResendTimer() {
    _resendTimer?.cancel();
    setState(() => _resendIn = _resendSeconds);
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || _resendIn <= 1) {
        timer.cancel();
      }
      if (mounted) {
        setState(() => _resendIn = _resendIn > 0 ? _resendIn - 1 : 0);
      }
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  void _done(String message) {
    Fluttertoast.showToast(msg: message);
    // StartGate may already have popped this sheet on an identity change.
    // It stays mounted during the closing animation; another pop would then
    // remove home (or a newly opened route), leaving the viewer with no page.
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context, true);
    }
  }

  // Texts for the error codes GoTrue sends back.
  static String _authError(
      AppLocalizations l10n, AuthException e, String fallback) {
    if (e is AuthRetryableFetchException) {
      return l10n.authErrorNetwork;
    }
    return switch (e.code) {
      'user_not_found' => l10n.authErrorNoAccount,
      'otp_expired' => l10n.authErrorBadCode,
      'invalid_credentials' => l10n.authErrorBadCredentials,
      'email_not_confirmed' => l10n.authErrorEmailNotConfirmed,
      'email_address_invalid' || 'validation_failed' => l10n.authErrorBadEmail,
      'over_email_send_rate_limit' ||
      'over_request_rate_limit' =>
        l10n.authErrorRateLimit,
      _ => e.statusCode == '429' ? l10n.authErrorRateLimit : fallback,
    };
  }

  Future<void> _sendCode() async {
    final l10n = context.l10n;
    if (!_validEmail) {
      setState(() => _error = l10n.authErrorBadEmail);
      return;
    }
    await _run(() async {
      try {
        await account.sendLoginCode(_address);
        if (!mounted) return;
        _code.clear();
        setState(() => _codeSent = true);
        _startResendTimer();
      } on AuthException catch (e) {
        if (!mounted) return;
        setState(() => _error = _authError(l10n, e, l10n.authErrorSendFailed));
      } catch (e) {
        if (!mounted) return;
        setState(() => _error = l10n.authErrorNetwork);
      }
    });
  }

  Future<void> _verify() async {
    final l10n = context.l10n;
    final code = _code.text.trim();
    if (code.length != 6) {
      setState(() => _error = l10n.accountEnterCode);
      return;
    }
    await _run(() async {
      try {
        await account.verifyLoginCode(_address, code);
        _done(l10n.accountSignedIn);
      } on AuthException catch (e) {
        if (!mounted) return;
        setState(() => _error = _authError(l10n, e, l10n.authErrorBadCode));
      } catch (e) {
        if (!mounted) return;
        setState(() => _error = l10n.authErrorNetwork);
      }
    });
  }

  Future<void> _signInWithPassword() async {
    final l10n = context.l10n;
    if (!_validEmail) {
      setState(() => _error = l10n.authErrorBadEmail);
      return;
    }
    if (_password.text.isEmpty) {
      setState(() => _error = l10n.accountEnterPassword);
      return;
    }
    await _run(() async {
      try {
        await account.signInWithPassword(_address, _password.text);
        _done(l10n.accountSignedIn);
      } on AuthException catch (e) {
        if (!mounted) return;
        setState(
            () => _error = _authError(l10n, e, l10n.authErrorSignInFailed));
      } catch (e) {
        if (!mounted) return;
        setState(() => _error = l10n.authErrorNetwork);
      }
    });
  }

  void _changeEmail() {
    _resendTimer?.cancel();
    setState(() {
      _codeSent = false;
      _resendIn = 0;
      _error = null;
    });
  }

  void _togglePassword() {
    _resendTimer?.cancel();
    setState(() {
      _withPassword = !_withPassword;
      _codeSent = false;
      _resendIn = 0;
      _error = null;
    });
  }

  String _title(AppLocalizations l10n) {
    if (_withPassword) {
      return l10n.accountSheetTitlePassword;
    }
    return l10n.accountSheetTitleLogin;
  }

  String _subtitle(AppLocalizations l10n) {
    if (_withPassword) {
      return l10n.accountSheetSubtitlePassword;
    }
    return widget.reason ?? l10n.accountSheetSubtitleLogin;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final VoidCallback? submit = _busy
        ? null
        : (_withPassword
            ? _signInWithPassword
            : (_codeSent ? _verify : _sendCode));
    // Above the keyboard and scrollable: on a small phone or with large text
    // the form is taller than the space the keyboard leaves, and the button
    // must stay reachable (APP-11).
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_title(l10n),
                style:
                    const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            Text(_subtitle(l10n), style: const TextStyle(color: kMuted)),
            const SizedBox(height: 16),
            TextField(
              key: const Key('account-email'),
              controller: _email,
              enabled: !_codeSent,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              autofillHints: const [AutofillHints.email],
              textInputAction:
                  _withPassword ? TextInputAction.next : TextInputAction.done,
              onSubmitted: _withPassword ? null : (_) => submit?.call(),
              decoration: InputDecoration(
                  labelText: l10n.accountEmailLabel,
                  border: const OutlineInputBorder()),
            ),
            if (_withPassword) ...[
              const SizedBox(height: 12),
              TextField(
                key: const Key('account-password'),
                controller: _password,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                autofillHints: const [AutofillHints.password],
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => submit?.call(),
                decoration: InputDecoration(
                    labelText: l10n.accountPasswordLabel,
                    border: const OutlineInputBorder()),
              ),
            ],
            if (_codeSent) ...[
              const SizedBox(height: 12),
              TextField(
                key: const Key('account-code'),
                controller: _code,
                autofocus: true,
                keyboardType: TextInputType.number,
                maxLength: 6,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                autofillHints: const [AutofillHints.oneTimeCode],
                style: const TextStyle(fontSize: 20, letterSpacing: 6),
                // the 6th digit submits, also when the code is pasted
                onChanged: (value) {
                  if (value.length == 6 && !_busy) {
                    _verify();
                  }
                },
                decoration: InputDecoration(
                    labelText: l10n.accountCodeLabel,
                    helperText: l10n.accountCodeSentTo(_address),
                    border: const OutlineInputBorder()),
              ),
            ],
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error!, style: const TextStyle(color: kAccent)),
              ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: FilledButton(
                key: const Key('account-submit'),
                onPressed: submit,
                child: _busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(_withPassword
                        ? l10n.signIn
                        : (_codeSent
                            ? l10n.accountConfirm
                            : l10n.accountSendCode)),
              ),
            ),
            // the service is for viewers aged 16 and over
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: SizedBox(
                width: double.infinity,
                child: Text(l10n.ageConfirm16,
                    key: const Key('account-age-confirm'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: kMuted, fontSize: 12)),
              ),
            ),
            if (_codeSent)
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton(
                      key: const Key('account-resend'),
                      onPressed: _busy || _resendIn > 0 ? null : _sendCode,
                      child: Text(_resendIn > 0
                          ? l10n.accountResendIn(_resendIn)
                          : l10n.accountResend),
                    ),
                    TextButton(
                      onPressed: _busy ? null : _changeEmail,
                      child: Text(l10n.accountChangeEmail),
                    ),
                  ],
                ),
              ),
            // secondary option for accounts with a password (App Store review)
            Center(
              child: TextButton(
                onPressed: _busy ? null : _togglePassword,
                style: TextButton.styleFrom(foregroundColor: kMuted),
                child: Text(_withPassword
                    ? l10n.accountUseCode
                    : l10n.accountUsePassword),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
