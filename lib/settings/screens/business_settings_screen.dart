import 'package:flutter/material.dart' hide Text;
import '../../l10n/auto_translate.dart';
import '../../l10n/gtext.dart';
import '../../core/messenger.dart';
import '../../data/repositories/app_settings_repo.dart';
import '../../models/onboarding_data.dart';
import '../../theme/gp_colors.dart';

/// One panel for the business profile: view every detail, tap Edit to change them in place, Save or Cancel.
class BusinessSettingsScreen extends StatefulWidget {
  final OnboardingData data;
  const BusinessSettingsScreen({super.key, required this.data});

  @override
  State<BusinessSettingsScreen> createState() => _BusinessSettingsScreenState();
}

class _BusinessSettingsScreenState extends State<BusinessSettingsScreen> {
  static final _gstinRe = RegExp(r'^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$');
  static const _types = ['Retailer', 'Wholesaler', 'Distributor', 'Manufacturer', 'Services'];
  static const _industries = [
    'Electronics', 'Mobile & Accessories', 'FMCG / Grocery', 'Garments & Clothing', 'Hardware & Tools',
    'Pharmacy / Medical', 'Agriculture', 'Stationery', 'Services / Consultancy', 'Other',
  ];
  static const _states = [
    'Andhra Pradesh', 'Arunachal Pradesh', 'Assam', 'Bihar', 'Chhattisgarh', 'Goa', 'Gujarat', 'Haryana',
    'Himachal Pradesh', 'Jharkhand', 'Karnataka', 'Kerala', 'Madhya Pradesh', 'Maharashtra', 'Manipur',
    'Meghalaya', 'Mizoram', 'Nagaland', 'Odisha', 'Punjab', 'Rajasthan', 'Sikkim', 'Tamil Nadu', 'Telangana',
    'Tripura', 'Uttar Pradesh', 'Uttarakhand', 'West Bengal', 'Delhi', 'Jammu and Kashmir', 'Ladakh',
    'Puducherry', 'Chandigarh', 'Andaman and Nicobar Islands', 'Dadra and Nagar Haveli and Daman and Diu',
    'Lakshadweep',
  ];

  OnboardingData get _d => widget.data;
  bool _editing = false;
  bool _saving = false;
  String? _error;

  final _name = TextEditingController();
  final _addr = TextEditingController();
  final _pin = TextEditingController();
  final _gstin = TextEditingController();
  String? _state;
  String? _type;
  String? _industry;

  @override
  void dispose() {
    for (final c in [_name, _addr, _pin, _gstin]) {
      c.dispose();
    }
    super.dispose();
  }

  void _startEdit() {
    _name.text = _d.businessName ?? '';
    _addr.text = _d.address ?? '';
    _pin.text = _d.pinCode ?? '';
    _gstin.text = _d.gstin ?? '';
    _state = (_d.state ?? '').isEmpty ? null : _d.state;
    _type = (_d.businessType ?? '').isEmpty ? null : _d.businessType;
    _industry = (_d.industry ?? '').isEmpty ? null : _d.industry;
    setState(() {
      _editing = true;
      _error = null;
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final g = _gstin.text.trim().toUpperCase();
    String? err;
    if (_name.text.trim().isEmpty) {
      err = 'Business name is required.';
    } else if (_pin.text.trim().isNotEmpty && !RegExp(r'^[0-9]{6}$').hasMatch(_pin.text.trim())) {
      err = 'PIN code must be 6 digits.';
    } else if (g.isNotEmpty && !_gstinRe.hasMatch(g)) {
      err = 'GSTIN does not look right. Example: 27ABCDE1234F1Z5';
    }
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await AppSettingsRepo.I.update((s) {
        final d = s.draft!;
        d.businessName = _name.text.trim();
        d.address = _addr.text.trim();
        d.pinCode = _pin.text.trim();
        d.state = _state;
        d.businessType = _type;
        d.industry = _industry;
        d.gstin = g.isEmpty ? null : g;
      });
      // Keep what this screen (and the screens that opened it) show in step with what was saved.
      _d.businessName = _name.text.trim();
      _d.address = _addr.text.trim();
      _d.pinCode = _pin.text.trim();
      _d.state = _state;
      _d.businessType = _type;
      _d.industry = _industry;
      _d.gstin = g.isEmpty ? null : g;
      if (!mounted) return;
      setState(() => _editing = false);
      AppMessenger.info('Business details saved');
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Business Details', style: TextStyle(fontWeight: FontWeight.w900)),
          actions: [
            if (!_editing) TextButton.icon(onPressed: _startEdit, icon: const Icon(Icons.edit_rounded, size: 18), label: const Text('Edit')),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: _editing ? _editForm() : _viewRows(),
        ),
      ),
    );
  }

  List<Widget> _viewRows() => [
        _field('Business name', _d.businessName ?? ''),
        _field('Address', _d.address ?? '', hint: 'Optional. Printed on invoices.'),
        _field('State', _d.state ?? '', hint: 'Needed to split GST into CGST/SGST or IGST.'),
        _field('PIN code', _d.pinCode ?? '', hint: 'Optional.'),
        _field('GSTIN', _d.gstin ?? '', hint: 'Leave empty if not GST registered.'),
        _field('Business type', _d.businessType ?? ''),
        _field('Industry', _d.industry ?? ''),
        _field('Currency', 'INR (₹)', locked: true, hint: 'Fixed to Indian Rupee. Every report, GST figure and stored amount is in rupees, so it cannot be changed.'),
      ];

  Widget _field(String label, String value, {bool locked = false, String? hint}) {
    final empty = value.trim().isEmpty;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(border: Border.all(color: GPColors.line), borderRadius: BorderRadius.circular(16)),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            empty
                ? Text('Not added yet. Tap Edit to add it.', style: TextStyle(color: GPColors.ink2, fontStyle: FontStyle.italic))
                : Text(value, style: TextStyle(color: GPColors.ink2)),
            if (locked && hint != null)
              Padding(padding: const EdgeInsets.only(top: 4), child: Text(hint, style: TextStyle(color: GPColors.ink2, fontSize: 12))),
          ]),
        ),
        if (locked) const Tooltip(message: 'Locked', child: Icon(Icons.lock_outline_rounded, size: 18)),
      ]),
    );
  }

  List<Widget> _editForm() {
    Widget gap() => const SizedBox(height: 12);
    List<String> withCurrent(List<String> base, String? cur) => [if (cur != null && !base.contains(cur)) cur, ...base];
    return [
      TextField(controller: _name, enabled: !_saving, decoration: InputDecoration(labelText: trs('Business name *'))),
      gap(),
      TextField(controller: _addr, enabled: !_saving, maxLines: 2, decoration: InputDecoration(labelText: trs('Address'))),
      gap(),
      DropdownButtonFormField<String>(
        key: ValueKey('state-$_state'),
        initialValue: _state,
        isExpanded: true,
        decoration: InputDecoration(labelText: trs('State')),
        items: [for (final s in withCurrent(_states, _state)) DropdownMenuItem(value: s, child: Text(s))],
        onChanged: _saving ? null : (v) => setState(() => _state = v),
      ),
      gap(),
      TextField(
        controller: _pin,
        enabled: !_saving,
        keyboardType: TextInputType.number,
        maxLength: 6,
        decoration: InputDecoration(labelText: trs('PIN code'), counterText: ''),
      ),
      gap(),
      TextField(
        controller: _gstin,
        enabled: !_saving,
        textCapitalization: TextCapitalization.characters,
        decoration: InputDecoration(labelText: trs('GSTIN (optional)')),
      ),
      gap(),
      DropdownButtonFormField<String>(
        key: ValueKey('type-$_type'),
        initialValue: _type,
        isExpanded: true,
        decoration: InputDecoration(labelText: trs('Business type')),
        items: [for (final s in withCurrent(_types, _type)) DropdownMenuItem(value: s, child: Text(s))],
        onChanged: _saving ? null : (v) => setState(() => _type = v),
      ),
      gap(),
      DropdownButtonFormField<String>(
        key: ValueKey('ind-$_industry'),
        initialValue: _industry,
        isExpanded: true,
        decoration: InputDecoration(labelText: trs('Industry')),
        items: [for (final s in withCurrent(_industries, _industry)) DropdownMenuItem(value: s, child: Text(s))],
        onChanged: _saving ? null : (v) => setState(() => _industry = v),
      ),
      gap(),
      _field('Currency', 'INR (₹)', locked: true, hint: 'Fixed to Indian Rupee. Every report, GST figure and stored amount is in rupees, so it cannot be changed.'),
      if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(_error!, style: TextStyle(color: GPColors.danger, fontWeight: FontWeight.w700))),
      Row(children: [
        Expanded(child: OutlinedButton(onPressed: _saving ? null : () => setState(() => _editing = false), child: const Text('Cancel'))),
        const SizedBox(width: 10),
        Expanded(
          child: ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: GPColors.primary, foregroundColor: GPColors.onPrimary),
            onPressed: _saving ? null : _save,
            child: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Save'),
          ),
        ),
      ]),
    ];
  }
}
