import 'package:flutter/material.dart' hide Text;

import '../../core/messenger.dart';
import '../../data/models/party_entity.dart';
import '../../data/repositories/party_repo.dart';
import '../../l10n/auto_translate.dart';
import '../../l10n/gtext.dart';
import '../../theme/gp_colors.dart';

/// One panel for a buyer / seller: every detail is shown, and Edit turns the same panel into a form.
/// Save writes to the server; Cancel throws the changes away.
class PartyDetailsPanel extends StatefulWidget {
  const PartyDetailsPanel({super.key, required this.party, required this.onSaved});
  final PartyEntity party;
  final Future<void> Function() onSaved;

  @override
  State<PartyDetailsPanel> createState() => _PartyDetailsPanelState();
}

class _PartyDetailsPanelState extends State<PartyDetailsPanel> {
  static const _terms = ['Immediate', '7 days', '15 days', '30 days'];
  static const _types = {'customer': 'Customer', 'supplier': 'Supplier', 'both': 'Customer & Supplier'};

  bool _editing = false;
  bool _saving = false;
  String? _error;
  final _form = GlobalKey<FormState>();

  late final _name = TextEditingController();
  late final _phone = TextEditingController();
  late final _email = TextEditingController();
  late final _gstin = TextEditingController();
  late final _state = TextEditingController();
  late final _billing = TextEditingController();
  late final _shipping = TextEditingController();
  late final _credit = TextEditingController();
  late final _opening = TextEditingController();
  String _type = 'customer';
  String _term = 'Immediate';
  bool _toReceive = true;

  @override
  void dispose() {
    for (final c in [_name, _phone, _email, _gstin, _state, _billing, _shipping, _credit, _opening]) {
      c.dispose();
    }
    super.dispose();
  }

  String _n(double v) => v == 0 ? '' : (v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2));

  void _startEdit() {
    final p = widget.party;
    _name.text = p.name;
    _phone.text = p.phone;
    _email.text = p.email;
    _gstin.text = p.gstin;
    _state.text = p.state;
    _billing.text = p.billingAddress;
    _shipping.text = p.shippingAddress;
    _credit.text = _n(p.creditLimit);
    _opening.text = _n(p.openingBalance);
    _type = _types.containsKey(p.type) ? p.type : 'customer';
    _term = p.paymentTerm;
    _toReceive = p.toReceive;
    setState(() {
      _editing = true;
      _error = null;
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!(_form.currentState?.validate() ?? false)) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final p = widget.party;
      final u = PartyEntity()
        ..id = p.id
        ..name = _name.text.trim()
        ..phone = _phone.text.trim()
        ..email = _email.text.trim()
        ..type = _type
        ..gstin = _gstin.text.trim().toUpperCase()
        ..gstRegistered = _gstin.text.trim().isNotEmpty
        ..state = _state.text.trim()
        ..billingAddress = _billing.text.trim()
        ..shippingAddress = _shipping.text.trim()
        ..openingBalance = double.tryParse(_opening.text.trim()) ?? 0
        ..toReceive = _toReceive
        ..creditLimit = double.tryParse(_credit.text.trim()) ?? 0
        ..paymentTerm = _term;
      await PartyRepo().upsert(u);
      await widget.onSaved();
      if (!mounted) return;
      setState(() => _editing = false);
      AppMessenger.info('Details saved');
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String? _req(String? v) => (v ?? '').trim().isEmpty ? 'Required' : null;

  String? _phoneCheck(String? v) {
    final s = (v ?? '').trim();
    if (s.isEmpty) return null;
    final digits = s.replaceAll(RegExp(r'[\s\-+]'), '');
    return RegExp(r'^\d{10,13}$').hasMatch(digits) ? null : 'Enter a valid phone number';
  }

  String? _emailCheck(String? v) {
    final s = (v ?? '').trim();
    if (s.isEmpty) return null;
    return RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(s) ? null : 'Enter a valid email';
  }

  String? _gstinCheck(String? v) {
    final s = (v ?? '').trim().toUpperCase();
    if (s.isEmpty) return null;
    return RegExp(r'^\d{2}[A-Z]{5}\d{4}[A-Z][1-9A-Z]Z[0-9A-Z]$').hasMatch(s) ? null : 'GSTIN must be 15 characters, like 05ABCDE1234F1Z5';
  }

  String? _moneyCheck(String? v) {
    final s = (v ?? '').trim();
    if (s.isEmpty) return null;
    final d = double.tryParse(s);
    return (d == null || d < 0) ? 'Enter a valid amount' : null;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: GPColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: GPColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Expanded(child: Text('Details', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16))),
            if (!_editing)
              TextButton.icon(onPressed: _startEdit, icon: const Icon(Icons.edit_rounded, size: 18), label: const Text('Edit')),
          ]),
          const SizedBox(height: 6),
          if (_editing) _form_() else _view(),
        ],
      ),
    );
  }

  Widget _view() {
    final p = widget.party;
    Widget row(String k, String v) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 112, child: Text(k, style: TextStyle(color: GPColors.ink2))),
            Expanded(
              child: v.trim().isEmpty
                  ? Text('Not added', style: TextStyle(color: GPColors.ink2, fontStyle: FontStyle.italic))
                  : Text(v, style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
          ]),
        );
    return Column(children: [
      row('Name', p.name),
      row('Type', _types[p.type] ?? p.type),
      row('Phone', p.phone),
      row('Email', p.email),
      row('GSTIN', p.gstin),
      row('State', p.state),
      row('Billing address', p.billingAddress),
      row('Shipping address', p.shippingAddress),
      row('Payment terms', p.paymentTerm),
      row('Credit limit', p.creditLimit > 0 ? '₹${p.creditLimit.toStringAsFixed(2)}' : ''),
      row('Opening balance',
          p.openingBalance > 0 ? '₹${p.openingBalance.toStringAsFixed(2)} ${p.toReceive ? '(to receive)' : '(to pay)'}' : ''),
    ]);
  }

  Widget _form_() {
    InputDecoration dec(String l, {String? hint}) => InputDecoration(labelText: trs(l), hintText: hint, isDense: true);
    Widget gap() => const SizedBox(height: 12);
    return Form(
      key: _form,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextFormField(controller: _name, enabled: !_saving, decoration: dec('Name *'), validator: _req, textCapitalization: TextCapitalization.words),
        gap(),
        DropdownButtonFormField<String>(
          key: ValueKey(_type),
          initialValue: _type,
          decoration: dec('Type'),
          items: [for (final e in _types.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
          onChanged: _saving ? null : (v) => setState(() => _type = v ?? _type),
        ),
        gap(),
        TextFormField(controller: _phone, enabled: !_saving, keyboardType: TextInputType.phone, decoration: dec('Phone'), validator: _phoneCheck),
        gap(),
        TextFormField(controller: _email, enabled: !_saving, keyboardType: TextInputType.emailAddress, decoration: dec('Email'), validator: _emailCheck),
        gap(),
        TextFormField(
          controller: _gstin,
          enabled: !_saving,
          textCapitalization: TextCapitalization.characters,
          decoration: dec('GSTIN', hint: 'Leave empty if unregistered'),
          validator: _gstinCheck,
        ),
        gap(),
        TextFormField(controller: _state, enabled: !_saving, decoration: dec('State'), textCapitalization: TextCapitalization.words),
        gap(),
        TextFormField(controller: _billing, enabled: !_saving, maxLines: 2, decoration: dec('Billing address')),
        gap(),
        TextFormField(controller: _shipping, enabled: !_saving, maxLines: 2, decoration: dec('Shipping address')),
        gap(),
        DropdownButtonFormField<String>(
          key: ValueKey(_term),
          initialValue: _term,
          decoration: dec('Payment terms'),
          items: [
            for (final t in [..._terms, if (!_terms.contains(_term)) _term]) DropdownMenuItem(value: t, child: Text(t)),
          ],
          onChanged: _saving ? null : (v) => setState(() => _term = v ?? _term),
        ),
        gap(),
        TextFormField(
          controller: _credit,
          enabled: !_saving,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: dec('Credit limit (₹)'),
          validator: _moneyCheck,
        ),
        gap(),
        Row(children: [
          Expanded(
            child: TextFormField(
              controller: _opening,
              enabled: !_saving,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: dec('Opening balance (₹)'),
              validator: _moneyCheck,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: DropdownButtonFormField<bool>(
              key: ValueKey(_toReceive),
              initialValue: _toReceive,
              decoration: dec('Balance type'),
              items: const [
                DropdownMenuItem(value: true, child: Text('To receive')),
                DropdownMenuItem(value: false, child: Text('To pay')),
              ],
              onChanged: _saving ? null : (v) => setState(() => _toReceive = v ?? _toReceive),
            ),
          ),
        ]),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: TextStyle(color: GPColors.danger, fontWeight: FontWeight.w700)),
        ],
        const SizedBox(height: 14),
        Row(children: [
          Expanded(
            child: OutlinedButton(
              onPressed: _saving ? null : () => setState(() => _editing = false),
              child: const Text('Cancel'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: GPColors.primary, foregroundColor: GPColors.onPrimary),
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Save'),
            ),
          ),
        ]),
      ]),
    );
  }
}
