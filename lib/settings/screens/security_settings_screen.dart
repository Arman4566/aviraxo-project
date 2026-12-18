import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';

import '../../core/messenger.dart';
import '../../l10n/gtext.dart';
import '../../security/app_lock.dart';
import '../../theme/gp_colors.dart';

/// Security: passcode lock, fingerprint unlock and how soon the app locks again.
class SecuritySettingsScreen extends StatefulWidget {
  const SecuritySettingsScreen({super.key});

  @override
  State<SecuritySettingsScreen> createState() => _SecuritySettingsScreenState();
}

class _SecuritySettingsScreenState extends State<SecuritySettingsScreen> {
  bool _bioAvailable = false;

  @override
  void initState() {
    super.initState();
    AppLock.I.biometricsAvailable().then((v) { if (mounted) setState(() => _bioAvailable = v); });
  }

  /// Asks for a 4-digit passcode; null if cancelled.
  Future<String?> _askPin(String title, {String? hint}) async {
    final c = TextEditingController();
    final pin = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: c,
          autofocus: true,
          obscureText: true,
          keyboardType: TextInputType.number,
          maxLength: 4,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(hintText: hint ?? '4 digits', counterText: ''),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('OK')),
        ],
      ),
    );
    c.dispose();
    return pin;
  }

  /// New passcode typed twice. True when it was saved.
  Future<bool> _setNewPin() async {
    final a = await _askPin('Set passcode');
    if (a == null) return false;
    if (a.length != 4) { AppMessenger.info('The passcode must be 4 digits'); return false; }
    final b = await _askPin('Confirm passcode');
    if (b == null) return false;
    if (a != b) { AppMessenger.info('The two passcodes do not match'); return false; }
    await AppLock.I.setPin(a);
    return true;
  }

  Future<bool> _verifyCurrent() async {
    final p = await _askPin('Enter current passcode');
    if (p == null) return false;
    if (AppLock.I.check(p)) return true;
    final w = AppLock.I.blockedSeconds;
    AppMessenger.info(w > 0 ? 'Too many wrong tries. Wait $w s.' : 'Wrong passcode');
    return false;
  }

  Future<void> _togglePasscode(bool on) async {
    if (on) {
      await _setNewPin();
    } else if (await _verifyCurrent()) {
      await AppLock.I.disable();
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLock.I;
    return Scaffold(
      appBar: AppBar(title: const Text('Security', style: TextStyle(fontWeight: FontWeight.w900))),
      body: ListenableBuilder(
        listenable: l,
        builder: (context, _) => ListView(padding: const EdgeInsets.all(16), children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: l.enabled,
            onChanged: _togglePasscode,
            title: const Text('Passcode / Fingerprint'),
            subtitle: const Text('Ask for a 4-digit passcode (or your fingerprint) every time the app opens'),
          ),
          if (l.enabled) ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.password_rounded, color: GPColors.primary),
              title: const Text('Change passcode'),
              onTap: () async {
                if (await _verifyCurrent()) await _setNewPin();
              },
            ),
            if (_bioAvailable)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: l.biometric,
                onChanged: (v) => l.setBiometric(v),
                title: const Text('Unlock with fingerprint'),
                subtitle: const Text('The passcode still works if the fingerprint fails'),
              ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Lock app after'),
              trailing: DropdownButton<int>(
                value: const [0, 60, 300].contains(l.lockAfterSec) ? l.lockAfterSec : 0,
                underline: const SizedBox.shrink(),
                items: const [
                  DropdownMenuItem(value: 0, child: Text('Immediately')),
                  DropdownMenuItem(value: 60, child: Text('1 minute')),
                  DropdownMenuItem(value: 300, child: Text('5 minutes')),
                ],
                onChanged: (v) { if (v != null) l.setLockAfter(v); },
              ),
            ),
            const SizedBox(height: 8),
            Text('Forgot the passcode? Use "Forgot passcode?" on the lock screen: it signs you out, and your data stays safe on the server.',
                style: TextStyle(color: GPColors.ink2, fontSize: 12)),
          ],
        ]),
      ),
    );
  }
}
