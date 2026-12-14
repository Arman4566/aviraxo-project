import 'package:flutter/material.dart' hide Text;

import '../data/models/item_entity.dart';
import '../data/models/party_entity.dart';
import '../data/repositories/inventory_repo.dart';
import '../data/repositories/party_repo.dart';
import '../data/repositories/purchase_repo.dart';
import '../l10n/auto_translate.dart';
import '../l10n/gtext.dart';
import '../theme/gp_colors.dart';

class _FormLine {
  _FormLine(PurchaseLine l)
      : line = l,
        qty = TextEditingController(text: _s(l.qty)),
        rate = TextEditingController(text: _s(l.rate)),
        disc = TextEditingController(text: l.discountValue == 0 ? '' : _s(l.discountValue));
  final PurchaseLine line;
  final TextEditingController qty, rate, disc;
  static String _s(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);
  double get q => double.tryParse(qty.text.trim()) ?? 0;
  double get r => double.tryParse(rate.text.trim()) ?? -1;
  double get d => double.tryParse(disc.text.trim()) ?? 0;
  double get taxable {
    final base = q * (r < 0 ? 0 : r);
    final da = line.discountIsPercent ? base * d.clamp(0, 100) / 100 : d.clamp(0, base).toDouble();
    return base - da;
  }

  void dispose() {
    qty.dispose();
    rate.dispose();
    disc.dispose();
  }
}

/// Add a supplier bill, or edit one. The server recalculates GST, moves stock and keeps a history of changes.
class PurchaseFormScreen extends StatefulWidget {
  const PurchaseFormScreen({super.key, this.existing});
  final Purchase? existing;

  @override
  State<PurchaseFormScreen> createState() => _PurchaseFormScreenState();
}

class _PurchaseFormScreenState extends State<PurchaseFormScreen> {
  final _repo = PurchaseRepo();
  final List<_FormLine> _lines = [];
  final _billNo = TextEditingController();
  final _notes = TextEditingController();
  final _supplierName = TextEditingController();
  final _paid = TextEditingController();
  DateTime _date = DateTime.now();
  PartyEntity? _supplier;
  bool _gst = false;
  bool _updatePrices = true;
  bool _saving = false;
  String? _error;
  List<PartyEntity> _suppliers = [];
  int? _supplierIdFromBill;
  bool _supplierTouched = false;

  bool get _editing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final p = widget.existing;
    if (p != null) {
      _billNo.text = p.billNo;
      _notes.text = p.notes;
      _supplierName.text = p.supplierName;
      _date = p.billDate;
      _gst = p.gstEnabled;
      _supplierIdFromBill = p.supplierId;
      for (final l in p.lines) {
        _lines.add(_FormLine(PurchaseLine(
          itemId: l.itemId, name: l.name, unit: l.unit, hsn: l.hsn, gstSlab: l.gstSlab, qty: l.qty, rate: l.rate,
          discountIsPercent: l.discountIsPercent, discountValue: l.discountValue,
        )));
      }
    }
    _loadSuppliers();
  }

  Future<void> _loadSuppliers() async {
    try {
      final all = await PartyRepo().watchAll().first;
      final s = all.where((p) => p.type == 'supplier' || p.type == 'both').toList();
      if (!mounted) return;
      setState(() {
        _suppliers = s;
        if (_supplierIdFromBill != null) {
          for (final p in s) {
            if (p.id == _supplierIdFromBill) _supplier = p;
          }
        }
      });
    } catch (_) {
      // The supplier can still be typed in by name.
    }
  }

  @override
  void dispose() {
    for (final l in _lines) {
      l.dispose();
    }
    _billNo.dispose();
    _notes.dispose();
    _supplierName.dispose();
    _paid.dispose();
    super.dispose();
  }

  String _m(double v) => '₹${v.toStringAsFixed(2)}';
  String _d(DateTime d) => '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';

  double get _estimate {
    double t = 0;
    for (final l in _lines) {
      t += l.taxable * (1 + (_gst ? l.line.gstSlab / 100 : 0));
    }
    return t;
  }

  Future<void> _addItem() async {
    final items = await InventoryRepo().getAll();
    if (!mounted) return;
    final picked = await showModalBottomSheet<ItemEntity>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ItemPicker(items: items),
    );
    if (picked == null || !mounted) return;
    setState(() => _lines.add(_FormLine(PurchaseLine(
          itemId: picked.id, name: picked.name, unit: picked.unit, hsn: picked.hsn,
          gstSlab: picked.gstRate.toDouble(), qty: 1, rate: picked.purchasePrice,
        ))));
  }

  String? _validate() {
    if (_billNo.text.trim().isEmpty) return 'Enter the supplier\'s bill number';
    if (_lines.isEmpty) return 'Add at least one item';
    for (final l in _lines) {
      if (l.q <= 0) return 'Quantity for "${l.line.name}" must be more than 0';
      if (l.r < 0) return 'Enter the rate for "${l.line.name}"';
    }
    if (!_editing) {
      final paid = double.tryParse(_paid.text.trim()) ?? 0;
      if (paid < 0) return 'Amount paid cannot be negative';
      if (paid > _estimate + 0.01) return 'Amount paid is more than the bill total';
    }
    return null;
  }

  Future<void> _save() async {
    if (_saving) return;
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
      final lines = [
        for (final l in _lines)
          PurchaseLine(
            itemId: l.line.itemId, name: l.line.name, unit: l.line.unit, hsn: l.line.hsn, gstSlab: l.line.gstSlab,
            qty: l.q, rate: l.r, discountIsPercent: l.line.discountIsPercent, discountValue: l.d,
          ),
      ];
      final name = _supplier?.name ?? _supplierName.text.trim();
      final supplierId = _supplier?.id ?? (_supplierTouched ? null : _supplierIdFromBill);
      final Purchase saved;
      if (_editing) {
        saved = await _repo.update(widget.existing!.id,
            billNo: _billNo.text.trim(), billDate: _date, supplierId: supplierId, supplierName: name,
            gst: _gst, notes: _notes.text.trim(), lines: lines, updatePrices: _updatePrices);
      } else {
        saved = await _repo.create(
            billNo: _billNo.text.trim(), billDate: _date, supplierId: supplierId, supplierName: name,
            gst: _gst, notes: _notes.text.trim(), paid: double.tryParse(_paid.text.trim()) ?? 0,
            lines: lines, updatePrices: _updatePrices);
      }
      nav.pop(saved);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _card(Widget child) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: GPColors.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: GPColors.line)),
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(title: Text(_editing ? 'Edit purchase' : 'Add purchase')),
        body: SafeArea(
          child: Column(children: [
            Expanded(
              child: ListView(padding: const EdgeInsets.all(16), children: [
                _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Supplier', style: TextStyle(fontWeight: FontWeight.w900)),
                  const SizedBox(height: 8),
                  if (_suppliers.isNotEmpty)
                    DropdownButtonFormField<int?>(
                      key: ValueKey(_supplier?.id),
                      initialValue: _supplier?.id,
                      isExpanded: true,
                      decoration: InputDecoration(labelText: trs('Choose from your suppliers')),
                      items: [
                        const DropdownMenuItem<int?>(value: null, child: Text('— Not listed / one-time supplier —')),
                        for (final s in _suppliers) DropdownMenuItem<int?>(value: s.id, child: Text(s.name, overflow: TextOverflow.ellipsis)),
                      ],
                      onChanged: _saving
                          ? null
                          : (v) => setState(() {
                                _supplierTouched = true;
                                _supplier = v == null ? null : _suppliers.firstWhere((s) => s.id == v);
                              }),
                    ),
                  if (_supplier == null) ...[
                    const SizedBox(height: 10),
                    TextField(controller: _supplierName, enabled: !_saving, decoration: InputDecoration(labelText: trs('Supplier name'))),
                  ],
                  const SizedBox(height: 10),
                  TextField(controller: _billNo, enabled: !_saving, decoration: InputDecoration(labelText: trs('Supplier bill number *'))),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: _saving
                        ? null
                        : () async {
                            final p = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(2020), lastDate: DateTime(2100));
                            if (p != null && mounted) setState(() => _date = p);
                          },
                    icon: const Icon(Icons.event_rounded, size: 18),
                    label: Text('Bill date ${_d(_date)}'),
                  ),
                ])),
                _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    const Expanded(child: Text('Items', style: TextStyle(fontWeight: FontWeight.w900))),
                    TextButton.icon(onPressed: _saving ? null : _addItem, icon: const Icon(Icons.add_rounded), label: const Text('Add item')),
                  ]),
                  if (_lines.isEmpty) Text('No items yet. Quantities are in pieces; the rate is per piece.', style: TextStyle(color: GPColors.ink2)),
                  for (var i = 0; i < _lines.length; i++) _lineEditor(i),
                ])),
                _card(Column(children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Bill includes GST'),
                    value: _gst,
                    onChanged: _saving ? null : (v) => setState(() => _gst = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Update item purchase prices'),
                    subtitle: const Text('Sets each item\'s cost to this bill\'s rate'),
                    value: _updatePrices,
                    onChanged: _saving ? null : (v) => setState(() => _updatePrices = v),
                  ),
                  if (!_editing)
                    TextField(
                      controller: _paid,
                      enabled: !_saving,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(labelText: trs('Amount paid now (₹)'), helperText: trs('Leave empty if unpaid')),
                    ),
                  const SizedBox(height: 10),
                  TextField(controller: _notes, enabled: !_saving, maxLines: 2, decoration: InputDecoration(labelText: trs('Notes'))),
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
              ]),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              decoration: BoxDecoration(color: GPColors.surface, border: Border(top: BorderSide(color: GPColors.line))),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text('Estimated total', style: TextStyle(color: GPColors.ink2, fontSize: 12)),
                    FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(_m(_estimate), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18))),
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
                    icon: _saving ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.check_rounded),
                    label: Text(_saving ? 'Saving…' : 'Save', style: const TextStyle(fontWeight: FontWeight.w900)),
                  ),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _lineEditor(int i) {
    final l = _lines[i];
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: GPColors.tint, borderRadius: BorderRadius.circular(14), border: Border.all(color: GPColors.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(l.line.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800))),
          IconButton(
            tooltip: 'Remove item',
            visualDensity: VisualDensity.compact,
            onPressed: _saving ? null : () => setState(() => _lines.removeAt(i).dispose()),
            icon: const Icon(Icons.delete_outline_rounded, size: 20),
          ),
        ]),
        Row(children: [
          Expanded(
            child: TextField(
              controller: l.qty,
              enabled: !_saving,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: trs('Qty (pcs)'), isDense: true),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: l.rate,
              enabled: !_saving,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: trs('Rate/pc (₹)'), isDense: true),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: l.disc,
              enabled: !_saving,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: trs(l.line.discountIsPercent ? 'Disc %' : 'Disc ₹'), isDense: true),
            ),
          ),
        ]),
        if (_gst && l.line.gstSlab > 0)
          Padding(padding: const EdgeInsets.only(top: 4), child: Text('GST ${l.line.gstSlab.toStringAsFixed(0)}%', style: TextStyle(color: GPColors.ink2, fontSize: 12))),
      ]),
    );
  }
}

class _ItemPicker extends StatefulWidget {
  const _ItemPicker({required this.items});
  final List<ItemEntity> items;
  @override
  State<_ItemPicker> createState() => _ItemPickerState();
}

class _ItemPickerState extends State<_ItemPicker> {
  String _q = '';
  @override
  Widget build(BuildContext context) {
    final list = widget.items.where((i) => i.name.toLowerCase().contains(_q.toLowerCase())).toList();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.7,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              autofocus: true,
              onChanged: (v) => setState(() => _q = v),
              decoration: InputDecoration(prefixIcon: const Icon(Icons.search_rounded), hintText: trs('Search items')),
            ),
          ),
          Expanded(
            child: list.isEmpty
                ? Center(child: Text(widget.items.isEmpty ? 'Add items in Inventory first.' : 'No matching items.'))
                : ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (_, i) => ListTile(
                      title: Text(list[i].name),
                      subtitle: Text('Cost ₹${list[i].purchasePrice.toStringAsFixed(2)} • ${list[i].unit}'),
                      onTap: () => Navigator.pop(context, list[i]),
                    ),
                  ),
          ),
        ]),
      ),
    );
  }
}
