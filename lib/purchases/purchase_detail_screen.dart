import 'package:flutter/material.dart' hide Text;

import '../core/messenger.dart';
import '../data/repositories/purchase_repo.dart';
import '../l10n/auto_translate.dart';
import '../l10n/gtext.dart';
import '../theme/gp_colors.dart';
import 'purchase_form_screen.dart';

/// One supplier bill: who it came from, items, totals, payments and the change history.
class PurchaseDetailScreen extends StatefulWidget {
  const PurchaseDetailScreen({super.key, required this.purchaseId});
  final int purchaseId;
  @override
  State<PurchaseDetailScreen> createState() => _PurchaseDetailScreenState();
}

class _PurchaseDetailScreenState extends State<PurchaseDetailScreen> {
  final _repo = PurchaseRepo();
  Purchase? _p;
  bool _loading = true;
  bool _busy = false;
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final p = await _repo.get(widget.purchaseId);
      if (mounted) setState(() => _p = p);
    } catch (e) {
      AppMessenger.error(e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _m(double v) => '₹${v.toStringAsFixed(2)}';
  String _d(DateTime d) => '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';

  Future<void> _edit() async {
    final updated = await Navigator.push<Purchase>(context, MaterialPageRoute(builder: (_) => PurchaseFormScreen(existing: _p)));
    if (updated != null && mounted) {
      _changed = true;
      AppMessenger.info('Purchase updated');
      await _load();
    }
  }

  Future<void> _pay() async {
    final p = _p!;
    final c = TextEditingController(text: p.balanceDue.toStringAsFixed(2));
    final amount = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Record payment to supplier'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: trs('Amount (₹)'), helperText: 'Due ${_m(p.balanceDue)}'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, double.tryParse(c.text.trim())), child: const Text('Save')),
        ],
      ),
    );
    c.dispose();
    if (amount == null || amount <= 0) return;
    if (amount > p.balanceDue + 0.005) {
      AppMessenger.error('That is more than the ${_m(p.balanceDue)} still due');
      return;
    }
    setState(() => _busy = true);
    try {
      final u = await _repo.pay(p.id, amount);
      _changed = true;
      if (mounted) setState(() => _p = u);
      await _load();
    } catch (e) {
      AppMessenger.error(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancel() async {
    final reason = TextEditingController();
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel this purchase?'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('The stock received on this bill is taken out of inventory again.'),
          const SizedBox(height: 12),
          TextField(controller: reason, decoration: InputDecoration(labelText: trs('Reason (required)'))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep purchase')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), style: TextButton.styleFrom(foregroundColor: GPColors.danger), child: const Text('Cancel purchase')),
        ],
      ),
    );
    final text = reason.text.trim();
    reason.dispose();
    if (go != true) return;
    if (text.length < 3) {
      AppMessenger.error('Please enter a reason (at least 3 characters)');
      return;
    }
    setState(() => _busy = true);
    try {
      final u = await _repo.cancel(widget.purchaseId, text);
      _changed = true;
      if (mounted) setState(() => _p = u);
    } catch (e) {
      AppMessenger.error(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _card(Widget child) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: GPColors.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: GPColors.line)),
        child: child,
      );

  Widget _row(String a, String b, {bool bold = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Expanded(child: Text(a, style: TextStyle(fontWeight: bold ? FontWeight.w900 : FontWeight.w500))),
          Text(b, style: TextStyle(fontWeight: bold ? FontWeight.w900 : FontWeight.w600)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final p = _p;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _changed);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(p == null ? 'Purchase' : 'Bill ${p.billNo}')),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : p == null
                ? const Center(child: Text('Purchase not found'))
                : RefreshIndicator(onRefresh: _load, child: _body(p)),
      ),
    );
  }

  Widget _body(Purchase p) {
    final status = p.isCancelled ? 'CANCELLED' : p.paymentStatus.toUpperCase();
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [
        _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('Bill ${p.billNo}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18))),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(color: GPColors.tint, borderRadius: BorderRadius.circular(999)),
              child: Text(status, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 12)),
            ),
          ]),
          const SizedBox(height: 8),
          Text('Supplier', style: TextStyle(color: GPColors.ink2, fontSize: 12)),
          Text(p.supplierName.isEmpty ? 'Not recorded' : p.supplierName, style: const TextStyle(fontWeight: FontWeight.w800)),
          if (p.supplierPhone.isNotEmpty) Text(p.supplierPhone, style: TextStyle(color: GPColors.ink2)),
          if (p.supplierGstin.isNotEmpty) Text('GSTIN ${p.supplierGstin}', style: TextStyle(color: GPColors.ink2)),
          const SizedBox(height: 6),
          Text('Bill date ${_d(p.billDate)}', style: TextStyle(color: GPColors.ink2)),
          if (p.notes.isNotEmpty) Text('Notes: ${p.notes}', style: TextStyle(color: GPColors.ink2)),
          if (p.isCancelled) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Cancelled: ${p.cancelReason}', style: TextStyle(color: GPColors.danger))),
        ])),
        _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Items', style: TextStyle(fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          for (final l in p.lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text('${l.qty.toStringAsFixed(l.qty == l.qty.roundToDouble() ? 0 : 2)} pcs × ${_m(l.rate)}${l.gstSlab > 0 && p.gstEnabled ? ' • GST ${l.gstSlab.toStringAsFixed(0)}%' : ''}',
                        style: TextStyle(color: GPColors.ink2, fontSize: 12)),
                  ]),
                ),
                Text(_m(l.lineTotal), style: const TextStyle(fontWeight: FontWeight.w700)),
              ]),
            ),
        ])),
        _card(Column(children: [
          _row('Subtotal', _m(p.subtotal)),
          if (p.discountTotal > 0) _row('Discount', '- ${_m(p.discountTotal)}'),
          if (p.gstEnabled && p.isInterstate) _row('IGST', _m(p.igst)),
          if (p.gstEnabled && !p.isInterstate) ...[_row('CGST', _m(p.cgst)), _row('SGST', _m(p.sgst))],
          const Divider(),
          _row('Bill total', _m(p.grandTotal), bold: true),
          _row('Paid', _m(p.amountPaid)),
          _row('Still to pay', _m(p.balanceDue), bold: true),
        ])),
        if (p.history.isNotEmpty)
          _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('History', style: TextStyle(fontWeight: FontWeight.w900)),
            const SizedBox(height: 6),
            for (final h in p.history)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text('${_d(h.at)} • ${h.action}${h.by.isEmpty ? '' : ' by ${h.by}'}', style: TextStyle(color: GPColors.ink2, fontSize: 13)),
              ),
          ])),
        if (!p.isCancelled) ...[
          if (p.balanceDue > 0.005)
            SizedBox(
              height: 50,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: GPColors.primary, foregroundColor: GPColors.onPrimary, elevation: 0),
                onPressed: _busy ? null : _pay,
                icon: const Icon(Icons.payments_rounded),
                label: const Text('Record payment', style: TextStyle(fontWeight: FontWeight.w900)),
              ),
            ),
          const SizedBox(height: 8),
          OutlinedButton.icon(onPressed: _busy ? null : _edit, icon: const Icon(Icons.edit_rounded), label: const Text('Edit purchase')),
          const SizedBox(height: 24),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: _busy ? null : _cancel,
              icon: const Icon(Icons.block_rounded, size: 18),
              label: const Text('Cancel purchase'),
              style: OutlinedButton.styleFrom(foregroundColor: GPColors.ink2, minimumSize: const Size(0, 44)),
            ),
          ),
        ] else
          Text('This purchase is cancelled and locked. Enter a new bill if you need to record it again.', style: TextStyle(color: GPColors.ink2, fontSize: 12)),
        const SizedBox(height: 24),
      ],
    );
  }
}
