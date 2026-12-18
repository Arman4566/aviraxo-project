import 'package:flutter/material.dart' hide Text;

import '../../data/models/app_settings.dart';
import '../../data/repositories/app_settings_repo.dart';
import '../../l10n/gtext.dart';
import '../../theme/gp_colors.dart';

/// Tax List: the GST percentages offered in the "Tax %" dropdown when adding an item to a sale.
class TaxListScreen extends StatelessWidget {
  const TaxListScreen({super.key});

  Future<void> _add(BuildContext context, AppSettings s) async {
    final c = TextEditingController();
    final v = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add tax rate'),
        content: TextField(controller: c, autofocus: true, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'GST %', suffixText: '%')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, int.tryParse(c.text.trim())), child: const Text('Add')),
        ],
      ),
    );
    c.dispose();
    if (v == null || v < 0 || v > 100 || s.taxRates.contains(v)) return;
    await AppSettingsRepo.I.update((x) => x.taxRates = ([...x.taxRates, v]..sort()));
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<AppSettings>(
      stream: AppSettingsRepo.I.watchSettings(),
      builder: (context, snap) {
        final s = snap.data;
        if (s == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
        return Scaffold(
          appBar: AppBar(
            title: const Text('Tax List', style: TextStyle(fontWeight: FontWeight.w900)),
            actions: [IconButton(icon: const Icon(Icons.add), onPressed: () => _add(context, s))],
          ),
          body: ListView(padding: const EdgeInsets.all(16), children: [
            Text('These rates appear in the Tax % dropdown on a sale item. An item starts with its own rate.', style: TextStyle(color: GPColors.ink2)),
            const SizedBox(height: 8),
            for (final r in s.taxRates)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('GST@$r%', style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text(r == 0 ? 'No tax' : 'CGST ${r / 2}% + SGST ${r / 2}%  /  IGST $r%'),
                trailing: IconButton(
                  icon: Icon(Icons.delete_outline, color: GPColors.danger),
                  onPressed: s.taxRates.length <= 1 ? null : () => AppSettingsRepo.I.update((x) => x.taxRates = x.taxRates.where((e) => e != r).toList()),
                ),
              ),
          ]),
        );
      },
    );
  }
}
