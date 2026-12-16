import 'package:flutter/material.dart' hide Text;
import 'package:printing/printing.dart';

import '../../core/messenger.dart';
import '../../data/local_db.dart';
import '../../data/models/party_entity.dart';
import '../../data/repositories/party_repo.dart';
import '../../invoices/invoice_detail_screen.dart';
import '../../l10n/gtext.dart';
import '../../theme/gp_colors.dart';
import '../pdf/statement_pdf.dart';

enum _Period { all, thisMonth, lastMonth, thisYear, custom }

/// Statement of account for one customer or supplier: pick a period, see the opening balance, every invoice and payment
/// with a running balance, and the closing balance. Share it as a PDF or print it.
class PartyStatementScreen extends StatefulWidget {
  const PartyStatementScreen({super.key, required this.party});
  final PartyEntity party;

  @override
  State<PartyStatementScreen> createState() => _PartyStatementScreenState();
}

class _PartyStatementScreenState extends State<PartyStatementScreen> {
  PartyLedger? _ledger;
  bool _loading = true;
  String? _error;
  _Period _period = _Period.thisMonth;
  DateTimeRange? _custom;
  String _kind = 'all'; // all | invoice | payment
  bool _busy = false;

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
      final l = await PartyRepo().ledger(widget.party.id);
      if (mounted) setState(() => _ledger = l);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  /// (from, to) inclusive; null from = since the beginning.
  (DateTime?, DateTime?) get _range {
    final now = DateTime.now();
    switch (_period) {
      case _Period.all:
        return (null, null);
      case _Period.thisMonth:
        return (DateTime(now.year, now.month, 1), _day(now));
      case _Period.lastMonth:
        final first = DateTime(now.year, now.month - 1, 1);
        return (first, DateTime(now.year, now.month, 0));
      case _Period.thisYear:
        final y = now.month >= 4 ? now.year : now.year - 1; // Indian financial year starts 1 April
        return (DateTime(y, 4, 1), _day(now));
      case _Period.custom:
        return _custom == null ? (null, null) : (_day(_custom!.start), _day(_custom!.end));
    }
  }

  String _d(DateTime d) => '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';
  String _m(double v) => '₹${v.toStringAsFixed(2)}';

  String get _periodText {
    final (f, t) = _range;
    if (f == null && t == null) return 'All transactions';
    return '${f == null ? 'Start' : _d(f)} to ${t == null ? 'today' : _d(t)}';
  }

  /// The ledger for the chosen period: opening balance rolled forward to the start date, only entries in the range.
  PartyLedger? get _periodLedger {
    final l = _ledger;
    if (l == null) return null;
    final (from, to) = _range;
    var opening = l.openingBalance;
    final entries = <LedgerEntry>[];
    for (final e in l.entries) {
      final d = _day(e.date);
      if (from != null && d.isBefore(from)) {
        opening += e.debit - e.credit;
      } else if (to == null || !d.isAfter(to)) {
        entries.add(e);
      }
    }
    final closing = entries.isEmpty ? opening : entries.last.balance;
    return PartyLedger(openingBalance: opening, entries: entries, closingBalance: closing);
  }

  Future<void> _pickPeriod(_Period p) async {
    if (p == _Period.custom) {
      final now = DateTime.now();
      final r = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2020),
        lastDate: DateTime(now.year + 1, 12, 31),
        initialDateRange: _custom,
      );
      if (r == null || !mounted) return;
      setState(() {
        _custom = r;
        _period = p;
      });
      return;
    }
    setState(() => _period = p);
  }

  Future<void> _pdf({required bool print}) async {
    final l = _periodLedger;
    if (l == null || _busy) return;
    setState(() => _busy = true);
    try {
      final name = (await LocalDb.I.getSettings())?.draft?.businessName ?? '';
      final shown = _filtered(l);
      final bytes = await StatementPdf.build(
        businessName: name,
        party: widget.party,
        ledger: PartyLedger(openingBalance: l.openingBalance, entries: shown, closingBalance: l.closingBalance),
        periodLabel: 'Period: $_periodText',
      );
      final file = 'statement-${widget.party.name.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')}.pdf';
      if (print) {
        await Printing.layoutPdf(onLayout: (_) async => bytes, name: file);
      } else {
        await Printing.sharePdf(bytes: bytes, filename: file);
      }
    } catch (e) {
      AppMessenger.error(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<LedgerEntry> _filtered(PartyLedger l) => l.entries.where((e) => _kind == 'all' || (_kind == 'invoice' ? e.isInvoice : !e.isInvoice)).toList();

  @override
  Widget build(BuildContext context) {
    final l = _periodLedger;
    return Scaffold(
      appBar: AppBar(
        title: Text('Statement', style: const TextStyle(fontWeight: FontWeight.w900)),
        actions: [
          IconButton(tooltip: 'Print', onPressed: l == null || _busy ? null : () => _pdf(print: true), icon: const Icon(Icons.print_rounded)),
          IconButton(tooltip: 'Share PDF', onPressed: l == null || _busy ? null : () => _pdf(print: false), icon: const Icon(Icons.share_rounded)),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(_error!, textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      OutlinedButton(onPressed: _load, child: const Text('Try again')),
                    ]),
                  ),
                )
              : RefreshIndicator(onRefresh: _load, child: _body(l!)),
    );
  }

  Widget _body(PartyLedger l) {
    final shown = _filtered(l);
    final billed = l.entries.fold<double>(0, (s, e) => s + e.debit);
    final received = l.entries.fold<double>(0, (s, e) => s + e.credit);
    final closing = l.closingBalance;
    final closingText = closing > 0.005 ? '${_m(closing)} to receive' : closing < -0.005 ? '${_m(-closing)} advance / payable' : 'Settled';
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Text(widget.party.name, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18)),
        if (widget.party.phone.isNotEmpty) Text(widget.party.phone, style: TextStyle(color: GPColors.ink2)),
        const SizedBox(height: 10),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            for (final e in const [
              (_Period.all, 'All time'),
              (_Period.thisMonth, 'This month'),
              (_Period.lastMonth, 'Last month'),
              (_Period.thisYear, 'This year'),
              (_Period.custom, 'Custom'),
            ])
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(label: Text(e.$2), selected: _period == e.$1, onSelected: (_) => _pickPeriod(e.$1)),
              ),
          ]),
        ),
        const SizedBox(height: 6),
        Text(_periodText, style: TextStyle(color: GPColors.ink2, fontSize: 12)),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: _stat('Opening balance', _m(l.openingBalance))),
          const SizedBox(width: 10),
          Expanded(child: _stat('Closing balance', _m(closing), strong: true)),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: _stat('Billed (invoices)', _m(billed))),
          const SizedBox(width: 10),
          Expanded(child: _stat('Received (payments)', _m(received), good: true)),
        ]),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: GPColors.tint, borderRadius: BorderRadius.circular(14), border: Border.all(color: GPColors.line)),
          child: Row(children: [
            Icon(Icons.account_balance_wallet_rounded, color: GPColors.primary),
            const SizedBox(width: 10),
            Expanded(child: Text(closingText, style: const TextStyle(fontWeight: FontWeight.w900))),
          ]),
        ),
        const SizedBox(height: 12),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'all', label: Text('All')),
            ButtonSegment(value: 'invoice', label: Text('Invoices')),
            ButtonSegment(value: 'payment', label: Text('Payments')),
          ],
          selected: {_kind},
          onSelectionChanged: (s) => setState(() => _kind = s.first),
        ),
        const SizedBox(height: 12),
        if (l.openingBalance.abs() > 0.005) _row(null, 'Opening balance', '', _m(l.openingBalance), muted: true),
        if (shown.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 28),
            child: Center(child: Text(l.entries.isEmpty ? 'No invoices or payments in this period.' : 'Nothing of this kind in this period.', style: TextStyle(color: GPColors.ink2))),
          ),
        for (final e in shown)
          _row(
            e,
            e.isInvoice ? 'Invoice ${e.ref}' : 'Payment ${e.ref.toUpperCase()}'.trim(),
            e.isInvoice ? '+ ${_m(e.debit)}' : '- ${_m(e.credit)}',
            _m(e.balance),
          ),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(child: OutlinedButton.icon(onPressed: _busy ? null : () => _pdf(print: true), icon: const Icon(Icons.print_rounded, size: 18), label: const Text('Print'))),
          const SizedBox(width: 10),
          Expanded(
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: GPColors.primary, foregroundColor: GPColors.onPrimary, elevation: 0),
              onPressed: _busy ? null : () => _pdf(print: false),
              icon: const Icon(Icons.picture_as_pdf_rounded, size: 18),
              label: const Text('Share PDF'),
            ),
          ),
        ]),
      ],
    );
  }

  Widget _stat(String label, String value, {bool strong = false, bool good = false}) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: GPColors.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: GPColors.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: GPColors.ink2, fontSize: 12)),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, style: TextStyle(fontWeight: FontWeight.w900, fontSize: strong ? 18 : 16, color: good ? GPColors.success : null)),
          ),
        ]),
      );

  Widget _row(LedgerEntry? e, String title, String amount, String balance, {bool muted = false}) {
    final isInv = e?.isInvoice ?? false;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(color: GPColors.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: GPColors.line)),
      child: ListTile(
        dense: true,
        onTap: isInv
            ? () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => InvoiceDetailScreen(invoiceId: e!.id)));
                await _load();
              }
            : null,
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w800, color: muted ? GPColors.ink2 : null)),
        subtitle: Text(e == null ? 'Brought forward' : _d(e.date)),
        trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
          if (amount.isNotEmpty) Text(amount, style: TextStyle(fontWeight: FontWeight.w900, color: isInv ? GPColors.danger : GPColors.success)),
          Text('Bal $balance', style: TextStyle(fontSize: 11, color: GPColors.ink2)),
        ]),
      ),
    );
  }
}
