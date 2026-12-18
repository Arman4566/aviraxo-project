import '../../core/api_client.dart';
import '../../core/money.dart';

class CashTxn {
  final String label;
  final DateTime date;
  final double amount; // rupees; positive = cash in, negative = cash out
  CashTxn({required this.label, required this.date, required this.amount});
}

class CashInHand {
  final double balance;
  final double opening;
  final List<CashTxn> transactions;
  CashInHand({required this.balance, required this.opening, required this.transactions});

  factory CashInHand.fromJson(Map<String, dynamic> j) => CashInHand(
        balance: toRupees((j['balance'] ?? 0) as num),
        opening: toRupees((j['opening'] ?? 0) as num),
        transactions: ((j['transactions'] as List?) ?? const []).map((x) {
          final m = x as Map<String, dynamic>;
          final d = '${m['date']}';
          return CashTxn(
            label: (m['label'] ?? '') as String,
            date: DateTime.tryParse(d.length >= 10 ? d.substring(0, 10) : d) ?? DateTime.now(),
            amount: toRupees((m['amount'] ?? 0) as num),
          );
        }).toList(),
      );
}

enum CashAction { add, reduce, cashToBank, bankToCash }

class CashRepo {
  Future<CashInHand> load() async => CashInHand.fromJson(await ApiClient.I.get('/cash'));

  Future<CashInHand> adjust(CashAction a, double rupees, {String note = ''}) async {
    const kinds = {
      CashAction.add: 'add',
      CashAction.reduce: 'reduce',
      CashAction.cashToBank: 'cash_to_bank',
      CashAction.bankToCash: 'bank_to_cash',
    };
    final r = await ApiClient.I.post('/cash/adjust', {'kind': kinds[a], 'amount': toPaise(rupees), 'note': note});
    return CashInHand.fromJson(r);
  }
}
