import 'package:flutter/material.dart' hide Text;

import '../../auth/auth_gate.dart';
import '../../core/api_client.dart';
import '../../core/messenger.dart';
import '../../core/prefs.dart';
import '../../l10n/gtext.dart';
import '../../theme/gp_colors.dart';

/// Multifirm: one login, several businesses. Pick the firm you are working in, or add a new one.
/// Every request carries the chosen firm (X-Business-Id), so each firm keeps its own parties, items and invoices.
class MultifirmScreen extends StatefulWidget {
  const MultifirmScreen({super.key});

  @override
  State<MultifirmScreen> createState() => _MultifirmScreenState();
}

class _MultifirmScreenState extends State<MultifirmScreen> {
  List<Map<String, dynamic>>? _firms;
  String? _currentId;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final me = await ApiClient.I.get('/me');
      final list = ((me['businesses'] as List?) ?? const []).cast<Map<String, dynamic>>();
      final cur = (me['business'] as Map<String, dynamic>?)?['id'] as String?;
      if (mounted) setState(() { _firms = list; _currentId = cur; _error = null; });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    }
  }

  /// Restarts the signed-in flow so every screen reloads for the chosen firm.
  Future<void> _switchTo(String id) async {
    await AppPrefs.I.setBusinessId(id);
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const AuthGate()), (_) => false);
  }

  Future<void> _add() async {
    final c = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add new firm'),
        content: TextField(controller: c, autofocus: true, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Firm name')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Create')),
        ],
      ),
    );
    c.dispose();
    if (name == null || name.isEmpty) return;
    try {
      final r = await ApiClient.I.post('/business/new', {'name': name});
      final id = (r['business'] as Map<String, dynamic>)['id'] as String;
      await _switchTo(id);
    } catch (e) {
      AppMessenger.error(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final firms = _firms;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Multifirm', style: TextStyle(fontWeight: FontWeight.w900)),
        actions: [IconButton(tooltip: 'Add firm', icon: const Icon(Icons.add_business_rounded), onPressed: _add)],
      ),
      body: firms == null
          ? Center(child: _error == null ? const CircularProgressIndicator() : Padding(padding: const EdgeInsets.all(24), child: Text(_error!)))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.all(16), children: [
                Text('Switch between your businesses. Each firm has its own parties, items, invoices and settings.', style: TextStyle(color: GPColors.ink2)),
                const SizedBox(height: 12),
                for (final f in firms)
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: GPColors.surface,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: f['id'] == _currentId ? GPColors.primary : GPColors.line, width: f['id'] == _currentId ? 2 : 1),
                    ),
                    child: ListTile(
                      leading: Icon(Icons.storefront_rounded, color: GPColors.primary),
                      title: Text('${f['name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w900)),
                      subtitle: Text('${f['role'] ?? ''}${(f['gstin'] ?? '').toString().isEmpty ? '' : '  •  GSTIN ${f['gstin']}'}'),
                      trailing: f['id'] == _currentId
                          ? Icon(Icons.check_circle_rounded, color: GPColors.success)
                          : const Icon(Icons.chevron_right),
                      onTap: f['id'] == _currentId ? null : () => _switchTo(f['id'] as String),
                    ),
                  ),
                const SizedBox(height: 8),
                OutlinedButton.icon(onPressed: _add, icon: const Icon(Icons.add), label: const Text('Add new firm')),
              ]),
            ),
    );
  }
}
