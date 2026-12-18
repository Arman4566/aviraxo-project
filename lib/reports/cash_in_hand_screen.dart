import 'package:flutter/material.dart' hide Text;

import '../core/messenger.dart';
import '../core/money.dart';
import '../data/repositories/cash_repo.dart';
import '../l10n/gtext.dart';
import '../theme/gp_colors.dart';

/// Cash In-Hand: current cash balance, every cash transaction behind it, plus Adjust Cash and Bank Transfer.
class CashInHandScreen extends StatefulWidget {
  const CashInHandScreen({super.key});

  @override
  State<CashInHandScreen> createState() => _CashInHandScreenState();
}

class _CashInHandScreenState extends State<CashInHandScreen> {
  final _repo = CashRepo();
  CashInHand? _data;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await _repo.load();
      if (mounted) setState(() { _data = d; _error = null; });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    }
  }

  /// [bank] true = Bank Transfer sheet (cash to bank / bank to cash); false = Adjust Cash (add / reduce).
  Future<void> _openSheet({required bool bank}) async {
    final amount = TextEditingController();
    final note = TextEditingController();
    var action = bank ? CashAction.cashToBank : CashAction.add;
    final options = bank
        ? const {CashAction.cashToBank: 'Cash to bank', CashAction.bankToCash: 'Bank to cash'}
        : const {CashAction.add: 'Add cash', CashAction.reduce: 'Reduce cash'};

    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(ctx).viewInsets.bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(bank ? 'Bank Transfer' : 'Adjust Cash', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18)),
            const SizedBox(height: 12),
            Wrap(spacing: 8, children: [
              for (final e in options.entries)
                ChoiceChip(label: Text(e.value), selected: action == e.key, onSelected: (_) => setS(() => action = e.key)),
            ]),
            const SizedBox(height: 12),
            TextField(
              controller: amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Amount', prefixText: '₹ '),
            ),
            const SizedBox(height: 10),
            TextField(controller: note, decoration: const InputDecoration(labelText: 'Description (optional)')),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: GPColors.commit, foregroundColor: GPColors.onPrimary, elevation: 0),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Save', style: TextStyle(fontWeight: FontWeight.w900)),
              ),
            ),
          ]),
        ),
      ),
    );
    final rupees = double.tryParse(amount.text.trim()) ?? 0;
    final text = note.text.trim();
    amount.dispose();
    note.dispose();
    if (ok != true) return;
    if (rupees <= 0) {
      AppMessenger.info('Enter an amount greater than 0');
      return;
    }
    try {
      final d = await _repo.adjust(action, rupees, note: text);
      if (mounted) setState(() => _data = d);
      AppMessenger.info('Saved');
    } catch (e) {
      AppMessenger.error(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return Scaffold(
      appBar: AppBar(title: const Text('Cash In-Hand', style: TextStyle(fontWeight: FontWeight.w900))),
      body: d == null
          ? Center(child: _error == null ? const CircularProgressIndicator() : Padding(padding: const EdgeInsets.all(24), child: Text(_error!)))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(color: GPColors.success.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(16)),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Current Cash Balance', style: TextStyle(color: GPColors.ink2, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 6),
                      Text(inr(toPaise(d.balance)),
                          style: TextStyle(fontWeight: FontWeight.w900, fontSize: 28, color: d.balance < 0 ? GPColors.danger : GPColors.success)),
                    ]),
                  ),
                  const SizedBox(height: 14),
                  Row(children: [
                    Expanded(child: Text('Transaction Details', style: TextStyle(color: GPColors.ink2, fontWeight: FontWeight.w700))),
                    Text('Amount', style: TextStyle(color: GPColors.ink2, fontWeight: FontWeight.w700)),
                  ]),
                  const Divider(),
                  if (d.transactions.isEmpty)
                    Padding(padding: const EdgeInsets.all(24), child: Text('No cash transactions yet.', style: TextStyle(color: GPColors.ink2))),
                  for (final t in d.transactions)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Row(children: [
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(t.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                            const SizedBox(height: 2),
                            Text(DateFmt.format(t.date), style: TextStyle(color: GPColors.ink2, fontSize: 12)),
                          ]),
                        ),
                        Text(inr(toPaise(t.amount)),
                            style: TextStyle(fontWeight: FontWeight.w900, color: t.amount < 0 ? GPColors.danger : GPColors.success)),
                      ]),
                    ),
                ],
              ),
            ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: d == null
          ? null
          : Row(mainAxisSize: MainAxisSize.min, children: [
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  backgroundColor: GPColors.surface,
                  foregroundColor: GPColors.primary,
                  side: BorderSide(color: GPColors.primary, width: 2),
                  shape: const StadiumBorder(),
                  minimumSize: const Size(0, 48),
                ),
                onPressed: () => _openSheet(bank: true),
                child: const Text('Bank Transfer', style: TextStyle(fontWeight: FontWeight.w900)),
              ),
              const SizedBox(width: 12),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: GPColors.primary, foregroundColor: GPColors.onPrimary, shape: const StadiumBorder(), minimumSize: const Size(0, 48)),
                onPressed: () => _openSheet(bank: false),
                child: const Text('Adjust Cash', style: TextStyle(fontWeight: FontWeight.w900)),
              ),
            ]),
    );
  }
}
