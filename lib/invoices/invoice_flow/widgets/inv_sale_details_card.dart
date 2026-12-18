import 'package:flutter/material.dart' hide Text;

import '../../../core/money.dart';
import '../../../data/models/app_settings.dart';
import '../../../data/repositories/godown_repo.dart';
import '../../../l10n/gtext.dart';
import '../../../theme/gp_colors.dart';
import '../models/invoice_draft.dart';

/// Vyapar-style "Sale" header: Credit / Cash toggle, payment terms + due date, godown, E-Way bill, reverse charge, TCS / TDS.
/// Every row follows a switch in Settings > Taxes & GST / General, so a business only sees what it turned on.
class InvSaleDetailsCard extends StatefulWidget {
  final InvoiceDraft draft;
  final AppSettings prefs;
  final bool gstEnabled;
  final VoidCallback onChanged;

  const InvSaleDetailsCard({super.key, required this.draft, required this.prefs, required this.gstEnabled, required this.onChanged});

  @override
  State<InvSaleDetailsCard> createState() => _InvSaleDetailsCardState();
}

class _InvSaleDetailsCardState extends State<InvSaleDetailsCard> {
  late final _eway = TextEditingController(text: widget.draft.eWayBillNo);
  late final _tcs = TextEditingController(text: widget.draft.tcsRate == 0 ? '' : '${widget.draft.tcsRate}');
  late final _tds = TextEditingController(text: widget.draft.tdsRate == 0 ? '' : '${widget.draft.tdsRate}');
  List<Godown> _godowns = [];

  InvoiceDraft get d => widget.draft;
  bool get _credit => d.paymentMethod == 'Credit';

  @override
  void initState() {
    super.initState();
    if (widget.prefs.godownManagement) {
      GodownRepo().list().then((g) {
        if (!mounted) return;
        setState(() {
          _godowns = g;
          if (d.godownId == null && g.isNotEmpty) {
            final main = g.firstWhere((x) => x.isDefault, orElse: () => g.first);
            d.godownId = main.id;
            d.godownName = main.name;
          }
        });
        widget.onChanged();
      }).catchError((_) {});
    }
  }

  @override
  void dispose() {
    _eway.dispose();
    _tcs.dispose();
    _tds.dispose();
    super.dispose();
  }

  void _setMethod(String m) {
    setState(() {
      d.paymentMethod = m;
      if (m != 'Credit') d.dueDate = null;
    });
    widget.onChanged();
  }

  Future<void> _pickDue() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: d.dueDate ?? d.termDueDate ?? d.date,
      firstDate: d.date,
      lastDate: d.date.add(const Duration(days: 3650)),
    );
    if (picked != null) {
      setState(() => d.dueDate = picked);
      widget.onChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.prefs;
    final due = d.dueDate ?? d.termDueDate;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: GPColors.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: GPColors.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Expanded(child: Text('Sale details', style: TextStyle(fontWeight: FontWeight.w900))),
          SegmentedButton<String>(
            showSelectedIcon: false,
            segments: const [ButtonSegment(value: 'Credit', label: Text('Credit')), ButtonSegment(value: 'Cash', label: Text('Cash'))],
            selected: {_credit ? 'Credit' : 'Cash'},
            onSelectionChanged: (v) => _setMethod(v.first),
          ),
        ]),
        if (!_credit) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 8, children: [
            for (final m in const ['Cash', 'UPI', 'Card', 'Bank'])
              ChoiceChip(label: Text(m), selected: d.paymentMethod == m, onSelected: (_) => _setMethod(m)),
          ]),
        ],
        if (_credit) ...[
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: d.paymentTerms,
                decoration: const InputDecoration(labelText: 'Pmt. Terms'),
                items: [for (final t in InvoiceDraft.termOptions) DropdownMenuItem(value: t, child: Text(t))],
                onChanged: (v) {
                  if (v == null) return;
                  setState(() { d.paymentTerms = v; d.dueDate = null; });
                  widget.onChanged();
                },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: InkWell(
                onTap: _pickDue,
                child: InputDecorator(
                  decoration: const InputDecoration(labelText: 'Due On', suffixIcon: Icon(Icons.calendar_month_rounded)),
                  child: Text(due == null ? 'Not set' : DateFmt.format(due)),
                ),
              ),
            ),
          ]),
        ],
        if (p.godownManagement && _godowns.isNotEmpty) ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            initialValue: d.godownId,
            decoration: const InputDecoration(labelText: 'Godown Name'),
            items: [for (final g in _godowns) DropdownMenuItem(value: g.id, child: Text(g.name))],
            onChanged: (v) {
              if (v == null) return;
              setState(() {
                d.godownId = v;
                d.godownName = _godowns.firstWhere((g) => g.id == v).name;
              });
              widget.onChanged();
            },
          ),
        ],
        if (p.eWayBill && widget.gstEnabled) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _eway,
            keyboardType: TextInputType.number,
            maxLength: 12,
            decoration: const InputDecoration(labelText: 'E-Way Bill No.', counterText: ''),
            onChanged: (v) { d.eWayBillNo = v.trim(); },
          ),
        ],
        if (p.reverseCharge && widget.gstEnabled)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: d.reverseCharge,
            onChanged: (v) { setState(() => d.reverseCharge = v); widget.onChanged(); },
            title: const Text('Reverse charge'),
            subtitle: const Text('Buyer pays the GST'),
          ),
        if (p.enableTcs || p.enableTds) ...[
          const SizedBox(height: 12),
          Row(children: [
            if (p.enableTcs)
              Expanded(
                child: TextField(
                  controller: _tcs,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'TCS %', helperText: 'added to total'),
                  onChanged: (v) { d.tcsRate = (double.tryParse(v) ?? 0).clamp(0, 100).toDouble(); widget.onChanged(); },
                ),
              ),
            if (p.enableTcs && p.enableTds) const SizedBox(width: 10),
            if (p.enableTds)
              Expanded(
                child: TextField(
                  controller: _tds,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'TDS %', helperText: 'deducted from total'),
                  onChanged: (v) { d.tdsRate = (double.tryParse(v) ?? 0).clamp(0, 100).toDouble(); widget.onChanged(); },
                ),
              ),
          ]),
        ],
      ]),
    );
  }
}
