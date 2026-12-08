import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:phim_ngan_ai/src/config.dart';
import 'package:phim_ngan_ai/src/service/account_service.dart';
import 'package:phim_ngan_ai/src/solutions/minidrama/utils/request.dart';

Logger _logger = Logger();

// consent_type values of record_consent() / get_my_consents()
const consentPdProcessing = 'pd_processing';
const consentMarketing = 'marketing';
const consentRecommendations = 'recommendations';

// document_version when /legal-versions.json could not be read
const unknownConsentVersion = 'unknown';

final _versionPattern = RegExp(r'^[A-Za-z0-9._-]{1,64}$');

enum ConsentStatus {
  // deciding on launch whether the consent screen comes first
  checking,
  // consent screen: no guest account may be created yet
  required,
  given,
}

// The latest record of one consent type of the signed-in account.
class ConsentRecord {
  ConsentRecord.fromJson(Map<String, dynamic> json)
      : type = json['consent_type'] as String,
        version = json['document_version'] as String? ?? '',
        granted = json['granted'] as bool? ?? false;

  final String type;
  final String version;
  final bool granted;
}

// A record_consent() call that has not reached the server yet (offline).
// [userId] is the account it belongs to; null = the account created right
// after the consent screen.
class _PendingConsent {
  _PendingConsent(this.type, this.version, this.granted, this.userId);

  _PendingConsent.fromJson(Map<String, dynamic> json)
      : type = json['type'] as String,
        version = json['version'] as String,
        granted = json['granted'] as bool,
        userId = json['user'] as String?;

  final String type;
  final String version;
  final bool granted;
  final String? userId;

  Map<String, dynamic> toJson() =>
      {'type': type, 'version': version, 'granted': granted, 'user': userId};
}

// Consent to the processing of personal data (152-FZ art. 9) and to
// newsletters. Even a guest account is personal data, so on first launch the
// consent screen comes before Supabase signInAnonymously. Every consent and
// withdrawal is recorded on the server (record_consent) with the version of
// the document the website publishes; records that cannot be sent wait in a
// small queue on the device and go out on the next start.
class _Consent extends ChangeNotifier {
  static const _givenKey = 'consent.pd_given';
  static const _versionKey = 'consent.pd_version';
  static const _pendingKey = 'consent.pending';
  static const _maxPending = 20;
  static const _versionTimeout = Duration(seconds: 3);
  static const _checkTimeout = Duration(seconds: 6);

  final recommendationsEnabled = ValueNotifier<bool>(true);
  final recommendationChanges = ValueNotifier<int>(0);
  SharedPreferences? _prefs;
  bool _given = false;
  // version of the consent document the viewer accepted on this device
  String? _acceptedVersion;
  // the website has published a new version of the consent text since the
  // account consented: the consent screen asks again, the account is kept
  bool _outdated = false;
  final List<_PendingConsent> _pending = [];
  ConsentStatus _status = ConsentStatus.checking;
  Future<void>? _starting;
  Future<void>? _flushing;
  String? _siteVersion;
  DateTime? _siteVersionAt;

  GoTrueClient get _auth => Supabase.instance.client.auth;

  ConsentStatus get status => _status;

  // consent to personal data processing was given on this device
  bool get given => _given;

  // the consent screen is shown again because the consent text has changed
  bool get outdated => _outdated;

  String get source => Platform.isIOS ? 'ios' : 'android';

  // Reads what this device remembers; called before the first frame.
  Future<void> load() async {
    try {
      final prefs = _prefs = await SharedPreferences.getInstance();
      _given = prefs.getBool(_givenKey) ?? false;
      _acceptedVersion = prefs.getString(_versionKey);
      _pending
        ..clear()
        ..addAll((prefs.getStringList(_pendingKey) ?? const [])
            .map((e) => _PendingConsent.fromJson(jsonDecode(e))));
    } catch (e) {
      _logger.e('load consent failed: $e');
    }
  }

  // Decides on launch whether the consent screen comes first; signs in
  // (anonymously when there is no account yet) only once consent is given.
  Future<void> start() => _starting ??= _start();

  // Integration tests: decides again as on the next launch of the app (what
  // the device remembers and what the server says).
  @visibleForTesting
  Future<void> debugRestart() async {
    _starting = null;
    _outdated = false;
    _siteVersion = null;
    _siteVersionAt = null;
    await load();
    _setStatus(ConsentStatus.checking);
    await start();
  }

  Future<void> _start() async {
    Map<String, ConsentRecord>? fetched;
    if (_auth.currentSession != null) {
      final results =
          await Future.wait<Object?>([_checkServer(), account.init()]);
      fetched = results[0] as Map<String, ConsentRecord>?;
    } else if (_given) {
      // consented before, but the guest account could not be created then
      // (offline) or the session is gone: account.init() makes a new guest
      // and records the consent for it (onAccountChanged)
      await account.init();
    }
    if (!_given || _outdated) {
      _setStatus(ConsentStatus.required);
      return;
    }
    await refreshRecommendations(consents: fetched);
    unawaited(flush());
    _setStatus(ConsentStatus.given);
  }

  // The account may have consented elsewhere (website, an older app
  // version) or withdrawn its consent there. A consent given to an older
  // version of the consent text than the website publishes now is asked for
  // again.
  Future<Map<String, ConsentRecord>?> _checkServer() async {
    await flush();
    final Map<String, ConsentRecord> consents;
    final ConsentRecord? pd;
    final String siteVersion;
    try {
      final results = await Future.wait<Object?>(
          [myConsents().timeout(_checkTimeout), currentVersion()]);
      consents = results[0] as Map<String, ConsentRecord>;
      pd = consents[consentPdProcessing];
      siteVersion = results[1] as String;
    } catch (e) {
      // offline: what this device remembers decides
      _logger.w('consent check failed: $e');
      return null;
    }
    if (pd?.granted == true) {
      _given = true;
      _acceptedVersion ??= pd!.version;
      _outdated = siteVersion != unknownConsentVersion &&
          pd!.version != siteVersion &&
          !_hasPending(consentPdProcessing, account.userId);
      await _save();
    } else if (!_hasPending(consentPdProcessing, account.userId)) {
      _given = false;
      await _save();
    }
    return consents;
  }

  // "Принять и продолжить" on the consent screen: creates the guest account
  // (or keeps the current one) and records the consents with the version of
  // the consent document published on the website right now.
  Future<void> accept({required bool marketing}) async {
    final results =
        await Future.wait<Object?>([account.init(), currentVersion()]);
    final version = results[1] as String;
    final userId = account.userId;
    // queued first, so nothing is lost when the app closes or is offline
    _enqueue(consentPdProcessing, version, true, userId);
    if (marketing) {
      _enqueue(consentMarketing, version, true, userId);
    }
    _given = true;
    _outdated = false;
    _acceptedVersion = version;
    await _save();
    await flush();
    _setStatus(ConsentStatus.given);
  }

  // Newsletters and special offers: recorded at once, a withdrawal takes
  // effect immediately. Returns false when it is still queued (offline).
  Future<bool> setMarketing(bool granted) async {
    final version = await currentVersion();
    final userId = account.userId;
    _enqueue(consentMarketing, version, granted, userId);
    await _save();
    await flush();
    return !_hasPending(consentMarketing, userId);
  }

  Future<bool> recommendationsGranted(
      {Map<String, ConsentRecord>? consents}) async {
    final userId = account.userId;
    final queued = _pending.lastWhereOrNull((p) =>
        p.type == consentRecommendations &&
        (p.userId == null || p.userId == userId));
    return queued?.granted ??
        (consents ?? await myConsents())[consentRecommendations]?.granted ??
        true;
  }

  Future<void> refreshRecommendations(
      {Map<String, ConsentRecord>? consents}) async {
    final owner = account.userId;
    final cached = _prefs?.getBool('consent.recommendations.$owner');
    if (cached != null) recommendationsEnabled.value = cached;
    try {
      final value = await recommendationsGranted(consents: consents)
          .timeout(_checkTimeout);
      if (owner == account.userId && recommendationsEnabled.value != value) {
        recommendationsEnabled.value = value;
        recommendationChanges.value++;
      }
      if (owner == account.userId && owner != null) {
        await _prefs?.setBool('consent.recommendations.$owner', value);
      }
    } catch (_) {
      final queued = _pending.lastWhereOrNull(
          (p) => p.type == consentRecommendations && p.userId == owner);
      if (queued != null) recommendationsEnabled.value = queued.granted;
    }
  }

  Future<bool> setRecommendations(bool granted) async {
    final userId = account.userId;
    // Queue immediately with a known version, even while version lookup is offline.
    _enqueue(
        consentRecommendations,
        _siteVersion ?? _acceptedVersion ?? unknownConsentVersion,
        granted,
        userId);
    recommendationsEnabled.value = granted;
    recommendationChanges.value++;
    if (userId != null) {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      await prefs.setBool('consent.recommendations.$userId', granted);
    }
    await _save();
    await flush().timeout(_checkTimeout, onTimeout: () {});
    // Refresh again once server ordering has changed, including the feed cache.
    recommendationChanges.value++;
    return !_hasPending(consentRecommendations, userId);
  }

  // The current newsletter choice of the account, including a change that
  // is still queued.
  Future<bool> marketingGranted() async {
    final userId = account.userId;
    final queued = _pending.lastWhereOrNull((p) =>
        p.type == consentMarketing && (p.userId == null || p.userId == userId));
    if (queued != null) {
      return queued.granted;
    }
    return (await myConsents())[consentMarketing]?.granted ?? false;
  }

  // Withdrawal of the consent to personal data processing: the service
  // cannot work without it. The withdrawal is recorded first (the record is
  // kept as evidence), then this session ends and the app goes back to the
  // consent screen. It does not delete the account. Throws when offline.
  Future<void> withdraw() async {
    final userId = account.userId;
    final version = await currentVersion();
    await flush();
    await _record(consentPdProcessing, version, false);
    await _auth.signOut(scope: SignOutScope.local);
    _pending.removeWhere((p) => p.userId == null || p.userId == userId);
    _given = false;
    _outdated = false;
    _acceptedVersion = null;
    await _save();
    _setStatus(ConsentStatus.required);
  }

  // Another account on this device: a new guest (signed out, deleted, or the
  // old session was lost), or signed in to an existing account. The viewer
  // already consented here, so the consent is recorded for that account too,
  // unless it was withdrawn for that account (on the website): then the
  // consent screen asks again. Does nothing before the first consent (the
  // consent screen records it itself).
  Future<void> onAccountChanged({bool newGuest = false}) async {
    final userId = account.userId;
    recommendationsEnabled.value = true;
    await refreshRecommendations();
    recommendationChanges.value++;
    if (!_given || userId == null) {
      return;
    }
    if (!newGuest) {
      try {
        final pd = (await myConsents())[consentPdProcessing];
        if (pd != null) {
          if (!pd.granted) {
            _given = false;
            await _save();
            _setStatus(ConsentStatus.required);
          }
          return;
        }
      } catch (e) {
        // checked again on the next start
        _logger.w('consent check failed: $e');
        return;
      }
    }
    // a consent queued offline before the account existed goes to it anyway
    if (!_hasPending(consentPdProcessing, userId)) {
      _enqueue(consentPdProcessing, _acceptedVersion ?? unknownConsentVersion,
          true, userId);
      await _save();
    }
    await flush();
  }

  // Latest record per consent type of the signed-in account.
  Future<Map<String, ConsentRecord>> myConsents() async {
    final res = await Request.rpc('get_my_consents');
    return {
      if (res is List)
        for (final e in res.cast<Map<String, dynamic>>())
          e['consent_type'] as String: ConsentRecord.fromJson(e),
    };
  }

  // "consent".version of the website's /legal-versions.json, read with a
  // short timeout; 'unknown' when it cannot be read. Never blocks for long.
  Future<String> currentVersion() async {
    final cached = _siteVersion;
    final at = _siteVersionAt;
    if (cached != null &&
        at != null &&
        DateTime.now().difference(at) < const Duration(minutes: 10)) {
      return cached;
    }
    final client = HttpClient()..connectionTimeout = _versionTimeout;
    try {
      final version = await () async {
        final req = await client.getUrl(Uri.parse(legalVersionsUrl));
        final res = await req.close();
        if (res.statusCode != HttpStatus.ok) {
          await res.drain<void>();
          return null;
        }
        final json = jsonDecode(await res.transform(utf8.decoder).join());
        final consent = json is Map ? json['consent'] : null;
        return consent is Map ? consent['version'] : null;
      }()
          .timeout(_versionTimeout);
      if (version is String && _versionPattern.hasMatch(version)) {
        _siteVersion = version;
        _siteVersionAt = DateTime.now();
        return version;
      }
    } catch (e) {
      _logger.w('legal versions not available: $e');
    } finally {
      client.close(force: true);
    }
    return unknownConsentVersion;
  }

  // Sends the queued records of the signed-in account, oldest first, and
  // stops at the first one that fails (order matters for on/off changes).
  Future<void> flush() =>
      _flushing ??= _flush().whenComplete(() => _flushing = null);

  Future<void> _flush() async {
    final userId = account.userId;
    if (userId == null || _pending.isEmpty) {
      return;
    }
    for (final item in List.of(_pending)) {
      if (item.userId != null && item.userId != userId) {
        // another account of this device: sent when it signs in again
        continue;
      }
      try {
        await _record(item.type, item.version, item.granted);
        _pending.remove(item);
      } on PostgrestException catch (e) {
        if (e.message.contains('BAD_')) {
          // can never be accepted
          _logger.e('consent dropped: ${e.message}');
          _pending.remove(item);
          continue;
        }
        // TOO_MANY_REQUESTS and the like: next start
        _logger.w('record consent failed: ${e.message}');
        break;
      } catch (e) {
        _logger.w('record consent failed: $e');
        break;
      }
    }
    await _save();
  }

  Future<void> _record(String type, String version, bool granted) =>
      Request.rpc('record_consent', {
        'p_type': type,
        'p_version': version,
        'p_source': source,
        'p_granted': granted,
      });

  bool _hasPending(String type, String? userId) => _pending
      .any((p) => p.type == type && (p.userId == null || p.userId == userId));

  void _enqueue(String type, String version, bool granted, String? userId) {
    _pending.add(_PendingConsent(type, version, granted, userId));
    while (_pending.length > _maxPending) {
      _pending.removeAt(0);
    }
  }

  Future<void> _save() async {
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      await prefs.setBool(_givenKey, _given);
      final version = _acceptedVersion;
      if (version == null) {
        await prefs.remove(_versionKey);
      } else {
        await prefs.setString(_versionKey, version);
      }
      await prefs.setStringList(
          _pendingKey, _pending.map((p) => jsonEncode(p.toJson())).toList());
    } catch (e) {
      _logger.e('save consent failed: $e');
    }
  }

  void _setStatus(ConsentStatus status) {
    if (_status != status) {
      _status = status;
      notifyListeners();
    }
  }
}

final consent = _Consent();
