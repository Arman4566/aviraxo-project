import 'package:flutter/material.dart' hide Text;

import '../core/messenger.dart';
import '../data/repositories/purchase_repo.dart';
import '../l10n/gtext.dart';
import '../reports/export_sheet.dart';
import '../theme/gp_colors.dart';
import 'purchase_detail_screen.dart';
import 'purchase_form_screen.dart';

/// Supplier bills for a period, with totals, Excel/PDF export and a button to add one.
class PurchasesScreen extends StatefulWidget {
  const PurchasesScreen({super.key});
  @override
  State<PurchasesScreen> createState() => _PurchasesScreenState();
}

class _PurchasesScreenState extends State<PurchasesScreen> {
  final _repo = PurchaseRepo();
  late DateTime _from = DateTime(DateTime.now().year, DateTime.now().month, 1);
  late DateTime _to = DateTime.now();
  PurchaseList? _data;
  Object? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await _repo.list(from: _from, to: _to);
      if (mounted) setState(() => _data = d);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pick(bool from) async {
    final d = await showDatePicker(context: context, initialDate: from ? _from : _to, firstDate: DateTime(2020), lastDate: DateTime(2100));
    if (d == null) return;
    if (from) {
      _from = d;
      if (_from.isAfter(_to)) _to = _from;
    } else {
      _to = d;
      if (_from.isAfter(_to)) _from = _to;
    }
    await _load();
  }

  Future<void> _add() async {
    final p = await Navigator.push<Purchase>(context, MaterialPageRoute(builder: (_) => const PurchaseFormScreen()));
    if (p != null) {
      AppMessenger.info('Purchase saved');
      await _load();
    }
  }

  String _m(double v) => '₹${v.toStringAsFixed(2)}';
  String _d(DateTime d) => '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';

  @override
  Widget build(BuildContext context) {
    final data = _data;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Purchases'),
        actions: [ExportButton(spec: const ExportSpec('purchases', 'Purchase bills'))],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _add,
        backgroundColor: GPColors.primary,
        foregroundColor: GPColors.onPrimary,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add purchase'),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
          children: [
            Row(children: [
              Expanded(child: OutlinedButton(onPressed: () => _pick(true), child: Text('From ${_d(_from)}'))),
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton(onPressed: () => _pick(false), child: Text('To ${_d(_to)}'))),
            ]),
            const SizedBox(height: 12),
            if (_loading && data == null)
              const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
            else if (_error != null && data == null)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Column(children: [
                  Text('$_error'.replaceFirst('Exception: ', ''), textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  OutlinedButton(onPressed: _load, child: const Text('Try again')),
                ]),
              )
            else if (data != null) ...[
              Row(children: [
                Expanded(child: _stat('Total purchased', _m(data.total))),
                const SizedBox(width: 10),
                Expanded(child: _stat('Still to pay', _m(data.payable))),
              ]),
              const SizedBox(height: 12),
              if (data.purchases.isEmpty)
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(color: GPColors.tint, borderRadius: BorderRadius.circular(16), border: Border.all(color: GPColors.line)),
                  child: Text('No purchase bills in this period. Tap "Add purchase" to record stock you bought from a supplier.', style: TextStyle(color: GPColors.ink2)),
                ),
              for (final p in data.purchases)
                Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: GPColors.line)),
                  child: ListTile(
                    onTap: () async {
                      final changed = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => PurchaseDetailScreen(purchaseId: p.id)));
                      if (changed == true) await _load();
                    },
                    title: Text(p.supplierName.isEmpty ? 'Bill ${p.billNo}' : p.supplierName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800)),
                    subtitle: Text('Bill ${p.billNo} • ${_d(p.billDate)} • ${p.paymentStatus}'),
                    trailing: Text(_m(p.grandTotal), style: const TextStyle(fontWeight: FontWeight.w900)),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _stat(String label, String value) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: GPColors.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: GPColors.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: GPColors.ink2, fontSize: 12)),
          const SizedBox(height: 4),
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(value, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18))),
        ]),
      );
}
