import 'package:flutter/material.dart' hide Text;
import '../../l10n/gtext.dart';
import '../../theme/gp_colors.dart';
import '../models/party_model.dart';

/// What the Parties list is narrowed down to.
/// Customers / Suppliers: tick one or both to show those kinds of party (someone who is both counts for either).
/// With Dues and GST Registered each narrow the list further.
class PartyFilters {
  const PartyFilters({this.customers = false, this.suppliers = false, this.withDues = false, this.gstRegistered = false});
  final bool customers, suppliers, withDues, gstRegistered;

  bool get isActive => customers || suppliers || withDues || gstRegistered;
  int get count => [customers, suppliers, withDues, gstRegistered].where((v) => v).length;

  bool matches(PartyModel p) {
    if (customers || suppliers) {
      final isCustomer = p.type == PartyType.customer || p.type == PartyType.both;
      final isSupplier = p.type == PartyType.supplier || p.type == PartyType.both;
      if (!((customers && isCustomer) || (suppliers && isSupplier))) return false;
    }
    if (withDues && !p.hasDue) return false;
    if (gstRegistered && !(p.gstRegistered || p.gstin.trim().isNotEmpty)) return false;
    return true;
  }
}

class PartyFiltersSheet extends StatefulWidget {
  const PartyFiltersSheet({super.key, required this.initial});
  final PartyFilters initial;

  @override
  State<PartyFiltersSheet> createState() => _PartyFiltersSheetState();
}

class _PartyFiltersSheetState extends State<PartyFiltersSheet> {
  late bool _customers = widget.initial.customers;
  late bool _suppliers = widget.initial.suppliers;
  late bool _dues = widget.initial.withDues;
  late bool _gst = widget.initial.gstRegistered;

  PartyFilters get _value => PartyFilters(customers: _customers, suppliers: _suppliers, withDues: _dues, gstRegistered: _gst);

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Expanded(child: Text("Filters", style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16))),
            TextButton(
              onPressed: _value.isActive
                  ? () => setState(() {
                        _customers = _suppliers = _dues = _gst = false;
                      })
                  : null,
              child: const Text("Clear"),
            ),
          ]),
          const SizedBox(height: 8),
          Wrap(spacing: 10, runSpacing: 10, children: [
            _chip("Customers", _customers, (v) => _customers = v),
            _chip("Suppliers", _suppliers, (v) => _suppliers = v),
            _chip("With Dues", _dues, (v) => _dues = v),
            _chip("GST Registered", _gst, (v) => _gst = v),
          ]),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: GPColors.primary, foregroundColor: GPColors.onPrimary, elevation: 0),
              onPressed: () => Navigator.pop(context, _value),
              child: const Text("Apply", style: TextStyle(fontWeight: FontWeight.w900)),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _chip(String text, bool selected, void Function(bool) set) {
    return FilterChip(
      label: Text(text),
      selected: selected,
      showCheckmark: true,
      onSelected: (v) => setState(() => set(v)),
    );
  }
}
