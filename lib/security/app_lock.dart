import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Passcode + fingerprint lock (Settings > Security). The 4-digit passcode is stored only as a salted, repeatedly
/// hashed value on this device; it never goes to the server. Signing out ("Forgot passcode") removes the lock.
class AppLock extends ChangeNotifier {
  AppLock._();
  static final AppLock I = AppLock._();

  static const _kHash = 'lock_hash';
  static const _kSalt = 'lock_salt';
  static const _kBio = 'lock_bio';
  static const _kAfter = 'lock_after_sec';

  bool enabled = false;
  bool biometric = false;
  int lockAfterSec = 0; // 0 = lock as soon as the app goes to the background
  bool locked = false;

  /// True while the system fingerprint sheet is open: it pauses the app, which must not count as "left the app".
  bool busy = false;

  String? _hash;
  String? _salt;
  DateTime? _pausedAt;
  int _fails = 0;
  DateTime? _blockedUntil;
  final _auth = LocalAuthentication();

  static Future<void> init() async {
    final sp = await SharedPreferences.getInstance();
    I._hash = sp.getString(_kHash);
    I._salt = sp.getString(_kSalt);
    I.enabled = I._hash != null && I._salt != null;
    I.biometric = I.enabled && (sp.getBool(_kBio) ?? false);
    I.lockAfterSec = sp.getInt(_kAfter) ?? 0;
    I.locked = I.enabled; // a cold start always asks
  }

  static String _digest(String salt, String pin) {
    List<int> d = utf8.encode('$salt:$pin');
    for (var i = 0; i < 20000; i++) {
      d = sha256.convert(d).bytes;
    }
    return base64Encode(d);
  }

  static String _newSalt() {
    final r = Random.secure();
    return base64Encode(List<int>.generate(16, (_) => r.nextInt(256)));
  }

  /// Seconds left of the lock-out after too many wrong attempts (0 = may try).
  int get blockedSeconds {
    final b = _blockedUntil;
    if (b == null) return 0;
    final s = b.difference(DateTime.now()).inSeconds + 1;
    return s > 0 ? s : 0;
  }

  /// Checks a passcode. 5 wrong tries in a row block further tries for 30 seconds.
  bool check(String pin) {
    if (!enabled || blockedSeconds > 0) return false;
    final ok = _digest(_salt!, pin) == _hash;
    if (ok) {
      _fails = 0;
    } else if (++_fails >= 5) {
      _fails = 0;
      _blockedUntil = DateTime.now().add(const Duration(seconds: 30));
    }
    return ok;
  }

  Future<void> setPin(String pin) async {
    final sp = await SharedPreferences.getInstance();
    _salt = _newSalt();
    _hash = _digest(_salt!, pin);
    await sp.setString(_kSalt, _salt!);
    await sp.setString(_kHash, _hash!);
    enabled = true;
    notifyListeners();
  }

  /// Removes the passcode and fingerprint lock.
  Future<void> disable() async {
    final sp = await SharedPreferences.getInstance();
    await sp.remove(_kHash);
    await sp.remove(_kSalt);
    await sp.remove(_kBio);
    _hash = null;
    _salt = null;
    enabled = false;
    biometric = false;
    locked = false;
    notifyListeners();
  }

  Future<void> setLockAfter(int sec) async {
    lockAfterSec = sec;
    (await SharedPreferences.getInstance()).setInt(_kAfter, sec);
    notifyListeners();
  }

  Future<bool> biometricsAvailable() async {
    try {
      return await _auth.isDeviceSupported() && await _auth.canCheckBiometrics;
    } catch (_) {
      return false;
    }
  }

  Future<void> setBiometric(bool on) async {
    if (on) {
      // prove it works (and that a fingerprint is enrolled) before turning it on
      if (!await authenticateBiometric(reason: 'Confirm to turn on fingerprint unlock')) return;
    }
    biometric = on;
    (await SharedPreferences.getInstance()).setBool(_kBio, on);
    notifyListeners();
  }

  Future<bool> authenticateBiometric({String reason = 'Unlock Aviraxo'}) async {
    busy = true;
    try {
      return await _auth.authenticate(
        localizedReason: reason,
        options: const AuthenticationOptions(biometricOnly: true, stickyAuth: true),
      );
    } catch (_) {
      return false;
    } finally {
      busy = false;
    }
  }

  void unlock() {
    locked = false;
    _pausedAt = null;
    notifyListeners();
  }

  void onPaused() {
    if (enabled && !locked && !busy) _pausedAt = DateTime.now();
  }

  void onResumed() {
    final p = _pausedAt;
    _pausedAt = null;
    if (!enabled || locked || p == null) return;
    if (DateTime.now().difference(p).inSeconds >= lockAfterSec) {
      locked = true;
      notifyListeners();
    }
  }
}
