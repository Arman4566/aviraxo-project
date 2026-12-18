import 'package:flutter/material.dart' hide Text;

import '../../core/money.dart';
import '../../data/models/app_settings.dart';
import '../../data/repositories/app_settings_repo.dart';
import '../../l10n/gtext.dart';
import '../../theme/gp_colors.dart';
import 'app_preferences_screen.dart';
import 'godowns_screen.dart';
import 'backup_screen.dart';
import 'multifirm_screen.dart';
import 'security_settings_screen.dart';
import '../../core/prefs.dart';
import '../../security/app_lock.dart';

/// General: display options (decimals, date format), the unsaved-changes warning and godown management.
class GeneralSettingsScreen extends StatelessWidget {
  const GeneralSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = AppSettingsRepo.I;
    return StreamBuilder<AppSettings>(
      stream: repo.watchSettings(),
      builder: (context, snap) {
        final s = snap.data;
        if (s == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
        final sample = DateTime(2026, 12, 17);
        return Scaffold(
          appBar: AppBar(title: const Text('General', style: TextStyle(fontWeight: FontWeight.w900))),
          body: ListView(padding: const EdgeInsets.all(16), children: [
            _head('Application'),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('App language & theme'),
              subtitle: Text(s.language),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AppPreferencesScreen())),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Business currency'),
              subtitle: Text(s.draft?.currency ?? 'INR'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Decimal places'),
              subtitle: Text('Amounts show like ${inrSample(s.decimalPlaces)}. Stored values are never rounded.'),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                  icon: const Icon(Icons.remove_circle_outline),
                  onPressed: s.decimalPlaces <= 0 ? null : () => repo.update((x) => x.decimalPlaces = s.decimalPlaces - 1),
                ),
                Text('${s.decimalPlaces}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
                IconButton(
                  icon: const Icon(Icons.add_circle_outline),
                  onPressed: s.decimalPlaces >= 2 ? null : () => repo.update((x) => x.decimalPlaces = s.decimalPlaces + 1),
                ),
              ]),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Date format'),
              trailing: DropdownButton<String>(
                value: DateFmt.options.contains(s.dateFormat) ? s.dateFormat : DateFmt.options.first,
                underline: const SizedBox.shrink(),
                items: [for (final o in DateFmt.options) DropdownMenuItem(value: o, child: Text('$o  (${DateFmt.format(sample, p: o)})'))],
                onChanged: (v) { if (v != null) repo.update((x) => x.dateFormat = v); },
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Change theme style'),
              trailing: ValueListenableBuilder<String>(
                valueListenable: AppPrefs.I.uiStyle,
                builder: (_, style, _) => DropdownButton<String>(
                  value: style,
                  underline: const SizedBox.shrink(),
                  items: const [
                    DropdownMenuItem(value: 'standard', child: Text('Standard')),
                    DropdownMenuItem(value: 'trending', child: Text('Trending')),
                    DropdownMenuItem(value: 'modern', child: Text('Modern')),
                  ],
                  onChanged: (v) { if (v != null) AppPrefs.I.setUiStyle(v); },
                ),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: s.warnUnsaved,
              onChanged: (v) => repo.update((x) => x.warnUnsaved = v),
              title: const Text('Show warning for unsaved changes'),
              subtitle: const Text('Asks before you leave a half-filled invoice'),
            ),
            const Divider(),
            _head('Security'),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.lock_outline_rounded),
              title: const Text('Passcode / Fingerprint'),
              subtitle: Text(AppLock.I.enabled ? 'On' : 'Off'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SecuritySettingsScreen())),
            ),
            const Divider(),
            _head('Multifirm'),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.storefront_outlined),
              title: const Text('Multifirm Settings'),
              subtitle: const Text('Switch firm or add a new one'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MultifirmScreen())),
            ),
            const Divider(),
            _head('Stock transfer between godowns'),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: s.godownManagement,
              onChanged: (v) => repo.update((x) => x.godownManagement = v),
              title: const Text('Godown management & stock transfer'),
              subtitle: const Text('Pick a godown on each sale and move stock between godowns'),
            ),
            if (s.godownManagement)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.warehouse_rounded),
                title: const Text('Manage godowns'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const GodownsScreen())),
              ),
            const Divider(),
            _head('Backup'),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.cloud_download_outlined),
              title: const Text('Backup Settings'),
              subtitle: const Text('Export a copy of all your data'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const BackupScreen())),
            ),
          ]),
        );
      },
    );
  }

  static Widget _head(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 6, top: 4),
        child: Text(t, style: TextStyle(fontWeight: FontWeight.w900, color: GPColors.primaryDeep)),
      );

  /// What 1,234.5 rupees looks like with [places] decimals (for the hint under the stepper).
  static String inrSample(int places) {
    final before = MoneyConfig.decimals;
    MoneyConfig.apply(places);
    final out = places == 0 ? inr(123457) : places == 1 ? inr(123450) : inr(123456);
    MoneyConfig.apply(before);
    return out;
  }
}
