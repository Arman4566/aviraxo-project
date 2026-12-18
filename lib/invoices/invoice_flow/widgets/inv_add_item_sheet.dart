import 'package:flutter/material.dart' hide Text;
import '../../../l10n/auto_translate.dart';
import '../../../l10n/gtext.dart';
import '../../../widgets/barcode_scanner_page.dart';
import '../../../core/messenger.dart';
import '../../../models/onboarding_data.dart';
import '../../../theme/gp_colors.dart';
import '../../../core/money.dart';
import '../../../data/models/app_settings.dart';

import '../../../data/models/item_entity.dart';
import '../../../data/repositories/inventory_repo.dart';

import '../../../inventory/models/inventory_item.dart';
import '../../../inventory/screens/add_edit_item_flow.dart';

import '../models/invoice_draft.dart';

class InvAddItemSheet extends StatefulWidget {
  final OnboardingData onboarding;
  final bool gstEnabled;

  /// Settings (Additional CESS switch ...). Null = defaults.
  final AppSettings? prefs;

  const InvAddItemSheet({
    super.key,
    required this.onboarding,
    required this.gstEnabled,
    this.prefs,
  });

  @override
  State<InvAddItemSheet> createState() => _InvAddItemSheetState();
}

class _InvAddItemSheetState extends State<InvAddItemSheet> {
  final _repo = InventoryRepo();
  final _search = TextEditingController();

  int? _selectedId;

  int _qty = 1;
  double _rate = 0;
  final _rateCtl = TextEditingController();
  bool _discPercent = true;
  double _discVal = 0;

  // Vyapar-style details
  bool _inclusive = false; // rate typed "with tax"
  final _mrpCtl = TextEditingController();
  final _batchCtl = TextEditingController();
  final _modelCtl = TextEditingController();
  final _sizeCtl = TextEditingController();
  final _cessRateCtl = TextEditingController();
  final _addCessCtl = TextEditingController();
  DateTime? _mfg;
  DateTime? _exp;

  // Discount: % and ₹ are shown together and stay linked (typing one fills the other)
  final _discPctCtl = TextEditingController();
  final _discAmtCtl = TextEditingController();

  // Tax % picked in the dropdown (null = the item's own GST rate)
  int? _slabOverride;

  double get _base => _qty * _rate;

  /// After qty, rate or either discount field changed: refresh the other discount field.
  void _syncDisc({bool fromPct = false, bool fromAmt = false}) {
    if (fromAmt) {
      _discPercent = false;
      _discVal = double.tryParse(_discAmtCtl.text.trim()) ?? 0;
      _discPctCtl.text = (_discVal > 0 && _base > 0) ? (_discVal * 100 / _base).toStringAsFixed(2) : '';
    } else {
      if (fromPct) {
        _discPercent = true;
        _discVal = double.tryParse(_discPctCtl.text.trim()) ?? 0;
      }
      if (_discPercent) {
        _discAmtCtl.text = (_discVal > 0 && _base > 0) ? (_base * _discVal / 100).toStringAsFixed(2) : '';
      } else if (_base > 0) {
        _discPctCtl.text = _discVal > 0 ? (_discVal * 100 / _base).toStringAsFixed(2) : '';
      }
    }
  }

  bool get _cessOn => widget.gstEnabled && (widget.prefs?.additionalCess ?? true);

  double _num(TextEditingController c) => double.tryParse(c.text.trim()) ?? 0;

  Future<void> _pickDate(bool mfg) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: (mfg ? _mfg : _exp) ?? now,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null) setState(() => mfg ? _mfg = picked : _exp = picked);
  }

  /// 376.42 stays 376.42; 100.0 shows as 100 (the old code rounded every rate to whole rupees).
  String _fmtRate(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  /// The line as it would be added right now (also used for the live "Totals & Taxes" block).
  InvoiceLine? _buildLine(ItemEntity? it) {
    if (it == null) return null;
    return InvoiceLine(
      item: _toCatalog(it),
      qty: _qty,
      rate: _rate,
      discountIsPercent: _discPercent,
      discountValue: _discVal,
      gstSlab: !widget.gstEnabled ? 0 : (_slabOverride ?? (it.gstEnabled ? it.gstRate : 0)),
      taxInclusive: _inclusive,
      mrp: _num(_mrpCtl),
      batchNo: _batchCtl.text.trim(),
      mfgDate: _mfg,
      expDate: _exp,
      modelNo: _modelCtl.text.trim(),
      size: _sizeCtl.text.trim(),
      cessRate: _cessOn ? _num(_cessRateCtl).clamp(0, 100).toDouble() : 0,
      additionalCess: _cessOn ? _num(_addCessCtl) : 0,
    );
  }

  void _resetDetails(ItemEntity e) {
    _inclusive = false;
    _slabOverride = null;
    _discPctCtl.clear();
    _discAmtCtl.clear();
    _mrpCtl.text = e.mrp > 0 ? e.mrp.toStringAsFixed(2) : '';
    _batchCtl.clear();
    _modelCtl.clear();
    _sizeCtl.clear();
    _cessRateCtl.clear();
    _addCessCtl.clear();
    _mfg = null;
    _exp = null;
  }

  bool get _stockEnabled {
    final bt = (widget.onboarding.businessType ?? "").toLowerCase();
    return bt != "services";
  }

  @override
  void dispose() {
    _search.dispose();
    _rateCtl.dispose();
    _mrpCtl.dispose();
    _batchCtl.dispose();
    _modelCtl.dispose();
    _sizeCtl.dispose();
    _cessRateCtl.dispose();
    _addCessCtl.dispose();
    _discPctCtl.dispose();
    _discAmtCtl.dispose();
    super.dispose();
  }

  CatalogItem _toCatalog(ItemEntity e) {
    return CatalogItem(
      itemId: e.id, // lets the server reduce this item's stock when the invoice is saved
      name: e.name,
      unit: e.unit,
      rate: e.sellingPrice,
      gstSlab: e.gstEnabled ? e.gstRate : 0,
      hsn: e.hsn,
      mrp: e.mrp,
    );
  }

  /// Scan a barcode: fills the search box and, when exactly one item matches, selects it so only quantity is left to enter.
  Future<void> _scan() async {
    final code = await scanBarcode(context);
    if (code == null || !mounted) return;
    final all = await _repo.getAll();
    final hits = all.where((i) => i.barcode.trim() == code || i.sku.trim().toLowerCase() == code.toLowerCase()).toList();
    if (!mounted) return;
    setState(() => _search.text = code);
    if (hits.length == 1) {
      _pick(hits.first);
    } else if (hits.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("No item has barcode $code. Add it with New Item.")));
    }
  }

  void _pick(ItemEntity e) {
    setState(() {
      _selectedId = e.id;
      _qty = 1;
      _rate = e.sellingPrice;
      _rateCtl.text = _fmtRate(_rate);
      _discPercent = true;
      _discVal = 0;
      _resetDetails(e);
    });
  }

  Future<void> _openNewItem() async {
    // open inventory add/edit flow
    final created = await Navigator.push<InventoryItem>(
      context,
      MaterialPageRoute(
        builder: (_) => AddEditItemFlow(
          gstEnabled: widget.onboarding.gstRegistered == true,
          stockEnabled: _stockEnabled,
          initial: null,
        ),
      ),
    );

    if (created == null) return;

    // Save it on the server
    int newId;
    try {
      newId = await _repo.upsert(created);
    } catch (e) {
      AppMessenger.error(e);
      return;
    }

    // Auto-select newly created item and scroll search clear
    if (!mounted) return;
    setState(() {
      _search.text = "";
      _selectedId = newId;
      _qty = 1;
      _rate = created.sellingPrice;
      _rateCtl.text = _fmtRate(_rate);
      _discPercent = true;
      _discVal = 0;
    });

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text("Item saved to inventory")),
    );
  }

  Widget _dateField(String label, DateTime? v, VoidCallback onTap, VoidCallback onClear) {
    return InkWell(
      onTap: onTap,
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          suffixIcon: v == null
              ? const Icon(Icons.calendar_month_rounded)
              : IconButton(icon: const Icon(Icons.close_rounded), onPressed: onClear),
        ),
        child: Text(v == null ? "" : DateFmt.format(v)),
      ),
    );
  }

  /// Totals & Taxes block: Subtotal, Discount, Tax, Additional CESS, Total Amount for this line.
  Widget _totals(InvoiceLine l) {
    final gst = widget.gstEnabled;
    Widget row(String a, String b, {bool bold = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            Expanded(child: Text(a, style: TextStyle(fontWeight: bold ? FontWeight.w900 : FontWeight.w700))),
            Text(b, style: TextStyle(fontWeight: bold ? FontWeight.w900 : FontWeight.w700, fontSize: bold ? 16 : 14)),
          ]),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text("Totals & Taxes", style: TextStyle(fontWeight: FontWeight.w900)),
      const SizedBox(height: 6),
      row("Subtotal (Rate x Qty)", inr(toPaise(l.subtotalExTax(gst)))),
      row("Discount", "- ${inr(toPaise(l.discountExTax(gst)))}"),
      if (gst) row("Tax ${l.gstSlab}%", inr(toPaise(l.taxFor(gst)))),
      if (_cessOn && l.cessFor(gst) > 0) row("Additional CESS", inr(toPaise(l.cessFor(gst)))),
      row("Total Amount", inr(toPaise(l.totalFor(gst))), bold: true),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<ItemEntity>>(
      stream: _repo.watchAll(),
      builder: (context, snap) {
        final all = snap.data ?? [];

        final q = _search.text.trim().toLowerCase();
        final items = all.where((it) {
          if (q.isEmpty) return true;
          final phoneSafe = q.replaceAll(" ", "");
          return it.nameLower.contains(q) ||
              it.skuLower.contains(q) ||
              (it.barcode.replaceAll(" ", "").contains(phoneSafe));
        }).toList();

        final selected = _selectedId == null
            ? null
            : all.where((e) => e.id == _selectedId).cast<ItemEntity?>().firstOrNull;

        return Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            14,
            16,
            16 + MediaQuery.of(context).viewInsets.bottom,
          ),
          child: SingleChildScrollView(
           keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
           child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(width: 46, height: 5, decoration: BoxDecoration(color: GPColors.line, borderRadius: BorderRadius.circular(999))),
              const SizedBox(height: 12),

              Row(
                children: [
                  const Expanded(
                    child: Text("Add Item", style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
                  ),
                  TextButton(
                    onPressed: _openNewItem,
                    child: Text("➕ New Item", style: TextStyle(fontWeight: FontWeight.w900, color: GPColors.primaryDeep)),
                  ),
                ],
              ),

              const SizedBox(height: 10),
              TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: trs("Search item name / SKU / barcode"),
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: IconButton(
                    tooltip: trs("Scan barcode"),
                    icon: const Icon(Icons.qr_code_scanner_rounded),
                    onPressed: _scan,
                  ),
                ),
              ),
              const SizedBox(height: 12),

              if (items.isEmpty) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: GPColors.tint,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: GPColors.line),
                  ),
                  child: Text(
                    "No items found in inventory.\nTap “New Item” to add one.",
                    style: TextStyle(color: GPColors.ink2, fontWeight: FontWeight.w700),
                  ),
                ),
              ] else ...[
                SizedBox(
                  height: 160,
                  child: ListView.separated(
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (_, i) {
                      final it = items[i];
                      final isSelected = _selectedId == it.id;

                      return InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => _pick(it),
                        child: Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: isSelected ? GPColors.tint : GPColors.surface,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: isSelected ? GPColors.primary : GPColors.line),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: GPColors.primary.withValues(alpha: 0.18),
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Icon(Icons.inventory_2_rounded, color: GPColors.ink, size: 18),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(it.name, style: const TextStyle(fontWeight: FontWeight.w900)),
                                    const SizedBox(height: 4),
                                    Text(
                                      "₹${it.sellingPrice.toStringAsFixed(0)} • ${it.unit}"
                                          "${it.gstEnabled ? " • GST ${it.gstRate}%" : " • Non-GST"}",
                                      style: TextStyle(color: GPColors.ink2),
                                    ),
                                  ],
                                ),
                              ),
                              if (isSelected) const Icon(Icons.check_circle_rounded, color: GPColors.success),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],

              const SizedBox(height: 12),

              if (selected != null) ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: GPColors.tint,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: GPColors.line),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(child: Text(selected.name, style: const TextStyle(fontWeight: FontWeight.w900))),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: GPColors.surface,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: GPColors.line),
                            ),
                            child: Text(selected.unit, style: const TextStyle(fontWeight: FontWeight.w900)),
                          )
                        ],
                      ),
                      const SizedBox(height: 12),

                      Row(
                        children: [
                          Expanded(child: _QtyStepper(qty: _qty, onChanged: (v) => setState(() { _qty = v; _syncDisc(); }))),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              onChanged: (v) => setState(() { _rate = double.tryParse(v) ?? _rate; _syncDisc(); }),
                              controller: _rateCtl,
                              decoration: InputDecoration(
                                hintText: trs("Rate"),
                                prefixIcon: Icon(Icons.currency_rupee_rounded),
                              ),
                            ),
                          ),
                        ],
                      ),

                      if (widget.gstEnabled && selected.gstEnabled)
                        SwitchListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          value: _inclusive,
                          onChanged: (v) => setState(() => _inclusive = v),
                          title: const Text("Rate includes tax (With Tax)"),
                        ),

                      const SizedBox(height: 10),

                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _discPctCtl,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              onChanged: (_) => setState(() => _syncDisc(fromPct: true)),
                              decoration: const InputDecoration(labelText: "Discount %", prefixIcon: Icon(Icons.discount_rounded)),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: _discAmtCtl,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              onChanged: (_) => setState(() => _syncDisc(fromAmt: true)),
                              decoration: const InputDecoration(labelText: "Discount", prefixText: "₹ "),
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 10),

                      // Tax % (from the Tax List in Settings)
                      if (widget.gstEnabled)
                        DropdownButtonFormField<int>(
                          key: ValueKey('tax-${selected.id}'),
                          initialValue: _slabOverride ?? (selected.gstEnabled ? selected.gstRate : 0),
                          decoration: const InputDecoration(labelText: "Tax %"),
                          items: [
                            for (final r in ({...(widget.prefs?.taxRates ?? const [0, 5, 12, 18, 28]), if (selected.gstEnabled) selected.gstRate}.toList()..sort()))
                              DropdownMenuItem(value: r, child: Text("GST@$r%")),
                          ],
                          onChanged: (v) => setState(() => _slabOverride = v),
                        )
                      else
                        Text("Non-GST invoice / item tax hidden", style: TextStyle(color: GPColors.ink2, fontWeight: FontWeight.w700)),

                      // Selected Batch Details (all optional)
                      Theme(
                        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                        child: ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          childrenPadding: const EdgeInsets.only(bottom: 8),
                          title: const Text("Batch details (optional)", style: TextStyle(fontWeight: FontWeight.w900)),
                          children: [
                            Row(children: [
                              Expanded(child: TextField(controller: _batchCtl, decoration: const InputDecoration(labelText: "Batch No."))),
                              const SizedBox(width: 10),
                              Expanded(
                                child: TextField(
                                  controller: _mrpCtl,
                                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                  decoration: const InputDecoration(labelText: "MRP", prefixText: "₹ "),
                                ),
                              ),
                            ]),
                            const SizedBox(height: 10),
                            Row(children: [
                              Expanded(child: _dateField("Mfg. Date", _mfg, () => _pickDate(true), () => setState(() => _mfg = null))),
                              const SizedBox(width: 10),
                              Expanded(child: _dateField("Exp. Date", _exp, () => _pickDate(false), () => setState(() => _exp = null))),
                            ]),
                            const SizedBox(height: 10),
                            Row(children: [
                              Expanded(child: TextField(controller: _modelCtl, decoration: const InputDecoration(labelText: "Model No."))),
                              const SizedBox(width: 10),
                              Expanded(child: TextField(controller: _sizeCtl, decoration: const InputDecoration(labelText: "Size"))),
                            ]),
                          ],
                        ),
                      ),

                      if (_cessOn) ...[
                        const SizedBox(height: 6),
                        Row(children: [
                          Expanded(
                            child: TextField(
                              controller: _cessRateCtl,
                              onChanged: (_) => setState(() {}),
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(labelText: "CESS %"),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: _addCessCtl,
                              onChanged: (_) => setState(() {}),
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(labelText: "Additional CESS", prefixText: "₹ "),
                            ),
                          ),
                        ]),
                      ],

                      const Divider(height: 24),
                      _totals(_buildLine(selected)!),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 12),

              SizedBox(
                height: 52,
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: GPColors.primary,
                    foregroundColor: GPColors.onPrimary,
                    elevation: 0,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                  onPressed: () {
                    final it = selected;
                    if (it == null) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Select an item first")));
                      return;
                    }

                    if (_mfg != null && _exp != null && _exp!.isBefore(_mfg!)) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Expiry date is before the manufacturing date")));
                      return;
                    }

                    Navigator.pop(context, _buildLine(it));
                  },
                  child: const Text("Add to invoice", style: TextStyle(fontWeight: FontWeight.w900)),
                ),
              ),
            ],
          ),
          ),
        );
      },
    );
  }
}

class _QtyStepper extends StatelessWidget {
  final int qty;
  final ValueChanged<int> onChanged;

  const _QtyStepper({required this.qty, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: GPColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: GPColors.line),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: () => onChanged((qty - 1).clamp(1, 999)),
            icon: const Icon(Icons.remove_rounded),
          ),
          Expanded(
            child: Text(
              "$qty",
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w900),
            ),
          ),
          IconButton(
            onPressed: () => onChanged((qty + 1).clamp(1, 999)),
            icon: const Icon(Icons.add_rounded),
          ),
        ],
      ),
    );
  }
}

/// Small helper (so we don’t need collection package)
extension _FirstOrNullExt<E> on Iterable<E> {
  E? get firstOrNull => isEmpty ? null : first;
}
