import 'package:flutter/material.dart' hide Text;

import '../core/messenger.dart';
import '../data/models/invoice_entity.dart';
import '../data/repositories/invoice_repo.dart';
import '../l10n/auto_translate.dart';
import '../l10n/gtext.dart';
import '../theme/gp_colors.dart';

/// Edit a saved invoice: quantities, rates, discounts, dates, notes and GST on/off.
/// The server redoes every calculation, adjusts stock and the customer's balance, and records who changed what.
class InvoiceEditScreen extends StatefulWidget {
  const InvoiceEditScreen({super.key, required this.invoice});
  final InvoiceEntity invoice;

  @override
  State<InvoiceEditScreen> createState() => _InvoiceEditScreenState();
}

class _EditLine {
  _EditLine(InvoiceLineEntity l)
      : src = l,
        qty = TextEditingController(text: '${l.qty}'),
        rate = TextEditingController(text: _num(l.rate)),
        disc = TextEditingController(text: l.discountValue == 0 ? '' : _num(l.discountValue)),
        pct = l.discountIsPercent;
  final InvoiceLineEntity src;
  final TextEditingController qty, rate, disc;
  bool pct;

  static String _num(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  int get q => int.tryParse(qty.text.trim()) ?? 0;
  double get r => double.tryParse(rate.text.trim()) ?? -1;
  double get d => double.tryParse(disc.text.trim()) ?? 0;

  double get base => q * (r < 0 ? 0 : r);
  double get discAmt => pct ? base * (d.clamp(0, 100)) / 100 : d.clamp(0, base).toDouble();
  double get taxable => base - discAmt;

  void dispose() {
    qty.dispose();
    rate.dispose();
    disc.dispose();
  }
}

class _InvoiceEditScreenState extends State<InvoiceEditScreen> {
  late final List<_EditLine> _lines = widget.invoice.lines.map(_EditLine.new).toList();
  late DateTime _date = widget.invoice.date;
  late DateTime? _due = widget.invoice.dueDateMs == null ? null : DateTime.fromMillisecondsSinceEpoch(widget.invoice.dueDateMs!);
  late bool _gst = widget.invoice.gstEnabled;
  late final TextEditingController _notes = TextEditingController(text: widget.invoice.notes);
  late final TextEditingController _terms = TextEditingController(text: widget.invoice.terms);
  late String _method = widget.invoice.paymentMethod;
  bool _saving = false;
  String? _error;

  static const _methods = ['Cash', 'UPI', 'Card', 'Bank', 'Credit'];

  @override
  void dispose() {
    for (final l in _lines) {
      l.dispose();
    }
    _notes.dispose();
    _terms.dispose();
    super.dispose();
  }

  String _d(DateTime d) => '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';
  String _m(double v) => '₹${v.toStringAsFixed(2)}';

  double get _estimate {
    double t = 0;
    for (final l in _lines) {
      t += l.taxable * (1 + (_gst ? l.src.gstSlab / 100 : 0));
    }
    return t;
  }

  String? _validate() {
    if (_lines.isEmpty) return 'An invoice needs at least one item';
    for (final l in _lines) {
      if (l.q <= 0) return 'Quantity for "${l.src.name}" must be 1 or more';
      if (l.r < 0) return 'Enter a valid rate for "${l.src.name}"';
      if (l.pct && l.d > 100) return 'Discount for "${l.src.name}" cannot be more than 100%';
    }
    return null;
  }

  Future<void> _save() async {
    if (_saving) return; // blocks a double tap from saving twice
    final err = _validate();
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final nav = Navigator.of(context);
    try {
      final inv = widget.invoice;
      final updated = await InvoiceRepo().update(
        inv.id,
        date: _date,
        dueDate: _due,
        paymentMethod: _method,
        gstEnabled: _gst,
        notes: _notes.text.trim(),
        terms: _terms.text.trim(),
        cashCustomer: inv.cashCustomer,
        partyId: inv.cashCustomer ? null : inv.partyId,
        godownId: inv.godownId,
        paymentTerms: inv.paymentTerms,
        eWayBillNo: inv.eWayBillNo,
        reverseCharge: inv.reverseCharge,
        tcsRate: inv.tcsRate,
        tdsRate: inv.tdsRate,
        lines: [
          for (final l in _lines)
            InvoiceLineEntity()
              ..itemId = l.src.itemId
              ..name = l.src.name
              ..unit = l.src.unit
              ..hsn = l.src.hsn
              ..gstSlab = l.src.gstSlab
              ..qty = l.q
              ..rate = l.r
              ..discountIsPercent = l.pct
              ..discountValue = l.d
              // keep the batch / MRP / cess details the user cannot edit on this screen
              ..taxInclusive = l.src.taxInclusive
              ..mrp = l.src.mrp
              ..batchNo = l.src.batchNo
              ..mfgDate = l.src.mfgDate
              ..expDate = l.src.expDate
              ..modelNo = l.src.modelNo
              ..size = l.src.size
              ..cessRate = l.src.cessRate
              ..additionalCess = l.src.additionalCess,
        ],
      );
      AppMessenger.info('Invoice updated');
      nav.pop(updated);
    } catch (e) {
      // Show the server's reason right on the form so it is not missed.
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pick(bool due) async {
    final init = due ? (_due ?? _date) : _date;
    final p = await showDatePicker(
      context: context,
      initialDate: init,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (p != null && mounted) setState(() => due ? _due = p : _date = p);
  }

  Widget _card(Widget child) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: GPColors.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: GPColors.line),
        ),
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    final inv = widget.invoice;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(title: Text('Edit ${inv.invoiceNo}')),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(inv.cashCustomer ? 'Cash Customer' : (inv.partyName.isEmpty ? '—' : inv.partyName),
                          style: const TextStyle(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 4),
                      Text(
                        inv.amountPaid > 0
                            ? 'Already received ${_m(inv.amountPaid)}. The new total cannot be lower than this, and the customer cannot be changed.'
                            : 'Nothing received yet, so every field can be changed.',
                        style: TextStyle(color: GPColors.ink2, fontSize: 12),
                      ),
                    ])),
                    _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Items', style: TextStyle(fontWeight: FontWeight.w900)),
                      const SizedBox(height: 8),
                      for (var i = 0; i < _lines.length; i++) _lineEditor(i),
                    ])),
                    _card(Column(children: [
                      Row(children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _saving ? null : () => _pick(false),
                            icon: const Icon(Icons.event_rounded, size: 18),
                            label: Text('Date ${_d(_date)}'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _saving ? null : () => _pick(true),
                            icon: const Icon(Icons.schedule_rounded, size: 18),
                            label: Text(_due == null ? 'No due date' : 'Due ${_d(_due!)}'),
                          ),
                        ),
                      ]),
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String>(
                        key: ValueKey(_method),
                        initialValue: _methods.contains(_method) ? _method : _methods.first,
                        decoration: InputDecoration(labelText: trs('Payment method')),
                        items: [for (final m in _methods) DropdownMenuItem(value: m, child: Text(m))],
                        onChanged: _saving ? null : (v) => setState(() => _method = v ?? _method),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Charge GST'),
                        value: _gst,
                        onChanged: _saving ? null : (v) => setState(() => _gst = v),
                      ),
                      TextField(controller: _notes, maxLines: 2, decoration: InputDecoration(labelText: trs('Notes'))),
                      const SizedBox(height: 10),
                      TextField(controller: _terms, maxLines: 2, decoration: InputDecoration(labelText: trs('Terms'))),
                    ])),
                    if (_error != null)
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: GPColors.danger.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: GPColors.danger.withValues(alpha: 0.4)),
                        ),
                        child: Text(_error!, style: TextStyle(color: GPColors.danger, fontWeight: FontWeight.w700)),
                      ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                decoration: BoxDecoration(color: GPColors.surface, border: Border(top: BorderSide(color: GPColors.line))),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Text('Estimated total', style: TextStyle(color: GPColors.ink2, fontSize: 12)),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(_m(_estimate), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18)),
                      ),
                    ]),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    height: 48,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: GPColors.primary,
                        foregroundColor: GPColors.onPrimary,
                        elevation: 0,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      onPressed: _saving ? null : _save,
                      icon: _saving
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.check_rounded),
                      label: Text(_saving ? 'Saving…' : 'Save changes', style: const TextStyle(fontWeight: FontWeight.w900)),
                    ),
                  ),
                ]),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _lineEditor(int i) {
    final l = _lines[i];
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: GPColors.tint, borderRadius: BorderRadius.circular(14), border: Border.all(color: GPColors.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(l.src.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800))),
          if (_lines.length > 1)
            IconButton(
              tooltip: 'Remove item',
              visualDensity: VisualDensity.compact,
              onPressed: _saving
                  ? null
                  : () => setState(() {
                        _lines.removeAt(i).dispose();
                      }),
              icon: const Icon(Icons.delete_outline_rounded, size: 20),
            ),
        ]),
        const SizedBox(height: 6),
        Row(children: [
          Expanded(
            child: TextField(
              controller: l.qty,
              enabled: !_saving,
              keyboardType: TextInputType.number,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: trs('Qty (${l.src.unit})'), isDense: true),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: l.rate,
              enabled: !_saving,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: trs('Rate (₹)'), isDense: true),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: l.disc,
              enabled: !_saving,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: trs(l.pct ? 'Disc %' : 'Disc ₹'),
                isDense: true,
                suffixIcon: IconButton(
                  tooltip: 'Switch % / ₹',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                  onPressed: _saving ? null : () => setState(() => l.pct = !l.pct),
                ),
              ),
            ),
          ),
        ]),
        if (_gst && l.src.gstSlab > 0)
          Padding(padding: const EdgeInsets.only(top: 4), child: Text('GST ${l.src.gstSlab}%', style: TextStyle(color: GPColors.ink2, fontSize: 12))),
      ]),
    );
  }
}
