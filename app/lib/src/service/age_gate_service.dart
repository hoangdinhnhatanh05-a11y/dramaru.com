import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:phim_ngan_ai/src/config.dart';

// 18+ dramas on this device (436-ФЗ):
// - confirmed: the viewer said «Мне исполнилось 18 лет» once; 18+ dramas
//   then open without asking again;
// - showAdult: they also chose «Показывать сериалы 18+», so the home tabs,
//   genres and search list 18+ dramas (p_include_adult). Off by default.
// On iOS neither applies: adultContentAvailable is false (App Store 16+).
class AgeGateService extends ChangeNotifier {
  static const _confirmedKey = 'adult_confirmed';
  static const _showKey = 'show_adult';

  bool? _confirmed;
  bool _showAdult = false;
  bool _loaded = false;

  bool get showAdult => adultContentAvailable && _showAdult;

  Future<void> _load() async {
    if (_loaded) {
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      _confirmed = prefs.getBool(_confirmedKey) ?? false;
      _showAdult = (prefs.getBool(_showKey) ?? false) && _confirmed!;
    } catch (_) {
      _confirmed ??= false;
    }
    _loaded = true;
  }

  // whether lists should include 18+ dramas, read before the first request
  Future<bool> includeAdult() async {
    await _load();
    return adultContentAvailable && _showAdult;
  }

  Future<bool> isConfirmed() async {
    await _load();
    return _confirmed ?? false;
  }

  Future<void> confirm() async {
    await _load();
    _confirmed = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_confirmedKey, true);
    } catch (_) {
      // kept for this run only
    }
  }

  // turning it on needs confirm() first (the caller asks the question)
  Future<void> setShowAdult(bool show) async {
    await _load();
    _showAdult = show && (_confirmed ?? false);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_showKey, _showAdult);
    } catch (_) {}
    notifyListeners();
  }

  // tests start from a device that never confirmed
  Future<void> reset() async {
    _confirmed = false;
    _showAdult = false;
    _loaded = true;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_confirmedKey);
    await prefs.remove(_showKey);
    notifyListeners();
  }
}

final ageGate = AgeGateService();
