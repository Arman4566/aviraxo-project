import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../l10n/gtext.dart';
import '../theme/gp_colors.dart';
import 'app_lock.dart';

/// Full-screen passcode pad shown over the app while it is locked.
class LockScreen extends StatefulWidget {
  const LockScreen({super.key});

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  String _pin = '';
  String? _msg;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    if (AppLock.I.biometric) WidgetsBinding.instance.addPostFrameCallback((_) => _bio());
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _bio() async {
    if (await AppLock.I.authenticateBiometric()) AppLock.I.unlock();
  }

  void _digit(String d) {
    if (AppLock.I.blockedSeconds > 0 || _pin.length >= 4) return;
    HapticFeedback.selectionClick();
    setState(() { _pin += d; _msg = null; });
    if (_pin.length == 4) _submit();
  }

  void _submit() {
    if (AppLock.I.check(_pin)) {
      AppLock.I.unlock();
      return;
    }
    final wait = AppLock.I.blockedSeconds;
    setState(() {
      _pin = '';
      _msg = wait > 0 ? 'Too many wrong tries. Wait $wait s.' : 'Wrong passcode';
    });
    if (wait > 0) {
      _tick?.cancel();
      _tick = Timer.periodic(const Duration(seconds: 1), (t) {
        final w = AppLock.I.blockedSeconds;
        if (!mounted || w <= 0) {
          t.cancel();
          if (mounted) setState(() => _msg = null);
        } else {
          setState(() => _msg = 'Too many wrong tries. Wait $w s.');
        }
      });
    }
  }

  Future<void> _forgot() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Forgot passcode?'),
        content: const Text('You will be signed out and the passcode lock removed. Sign in again to continue; your data stays on the server.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sign out')),
        ],
      ),
    );
    if (ok != true) return;
    await AppLock.I.disable();
    await AuthService.I.signOut();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: GPColors.bg,
        body: SafeArea(
          child: Column(children: [
            const Spacer(flex: 2),
            Icon(Icons.lock_rounded, size: 44, color: GPColors.primary),
            const SizedBox(height: 12),
            const Text('Enter passcode', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 20)),
            const SizedBox(height: 18),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (var i = 0; i < 4; i++)
                Container(
                  width: 16,
                  height: 16,
                  margin: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i < _pin.length ? GPColors.primary : Colors.transparent,
                    border: Border.all(color: GPColors.primary, width: 2),
                  ),
                ),
            ]),
            SizedBox(height: 28, child: Center(child: Text(_msg ?? '', style: TextStyle(color: GPColors.danger, fontWeight: FontWeight.w700)))),
            const Spacer(),
            for (final row in const [['1', '2', '3'], ['4', '5', '6'], ['7', '8', '9']])
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [for (final d in row) _key(d)]),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              AppLock.I.biometric
                  ? _iconKey(Icons.fingerprint_rounded, _bio)
                  : const SizedBox(width: 96, height: 72),
              _key('0'),
              _iconKey(Icons.backspace_outlined, () => setState(() { if (_pin.isNotEmpty) _pin = _pin.substring(0, _pin.length - 1); })),
            ]),
            const SizedBox(height: 8),
            TextButton(onPressed: _forgot, child: const Text('Forgot passcode?')),
            const Spacer(),
          ]),
        ),
      ),
    );
  }

  Widget _key(String d) => SizedBox(
        width: 96,
        height: 72,
        child: TextButton(
          onPressed: () => _digit(d),
          child: Text(d, style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: GPColors.ink)),
        ),
      );

  Widget _iconKey(IconData i, VoidCallback f) => SizedBox(
        width: 96,
        height: 72,
        child: IconButton(onPressed: f, icon: Icon(i, size: 28, color: GPColors.ink2)),
      );
}
