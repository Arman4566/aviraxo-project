import '../../core/api_client.dart';
import '../../core/money.dart';
import 'inventory_repo.dart';
import 'party_repo.dart';

num _n(dynamic v) => v is num ? v : (num.tryParse('${v ?? 0}') ?? 0);
DateTime _day(dynamic v) {
  final s = '${v ?? ''}';
  return DateTime.tryParse(s.length >= 10 ? s.substring(0, 10) : s) ?? DateTime.now();
}

String ymdOf(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

class PurchaseLine {
  PurchaseLine({
    this.itemId,
    required this.name,
    this.unit = 'pcs',
    this.hsn = '',
    this.gstSlab = 0,
    this.qty = 1,
    this.rate = 0,
    this.discountIsPercent = true,
    this.discountValue = 0,
    this.lineTotal = 0,
  });

  int? itemId;
  String name;
  String unit;
  String hsn;
  double gstSlab;
  double qty; // pieces
  double rate; // rupees per piece
  bool discountIsPercent;
  double discountValue; // percent, or rupees when flat
  double lineTotal; // rupees, from the server

  factory PurchaseLine.fromJson(Map<String, dynamic> j) {
    final pct = (j['discount_is_percent'] ?? true) as bool;
    final dv = _n(j['discount_value']).toDouble();
    return PurchaseLine(
      itemId: (j['item_id'] as num?)?.toInt(),
      name: '${j['name'] ?? ''}',
      unit: '${j['unit'] ?? 'pcs'}',
      hsn: '${j['hsn'] ?? ''}',
      gstSlab: _n(j['gst_slab']).toDouble(),
      qty: _n(j['qty']).toDouble(),
      rate: toRupees(_n(j['rate'])),
      discountIsPercent: pct,
      discountValue: pct ? dv : toRupees(dv),
      lineTotal: toRupees(_n(j['line_total'])),
    );
  }

  Map<String, dynamic> toApi() => {
        'item_id': itemId,
        'name': name,
        'unit': unit,
        'hsn': hsn,
        'gst_slab': gstSlab,
        'qty': qty,
        'rate': toPaise(rate),
        'discount_is_percent': discountIsPercent,
        'discount_value': discountIsPercent ? discountValue : toPaise(discountValue),
        'tax_inclusive': false,
      };
}

class PurchaseHistoryEntry {
  PurchaseHistoryEntry(this.action, this.by, this.at);
  final String action;
  final String by;
  final DateTime at;
}

/// A supplier bill. Money is in rupees on screen; the server stores paise.
class Purchase {
  int id = 0;
  String billNo = '';
  DateTime billDate = DateTime.now();
  int? supplierId;
  String supplierName = '';
  String supplierPhone = '';
  String supplierGstin = '';
  bool gstEnabled = false;
  bool isInterstate = false;
  String notes = '';
  double subtotal = 0, discountTotal = 0, taxable = 0, cgst = 0, sgst = 0, igst = 0, taxTotal = 0;
  double grandTotal = 0, amountPaid = 0, balanceDue = 0;
  String paymentStatus = 'unpaid';
  String status = 'active';
  String cancelReason = '';
  int lineCount = 0;
  List<PurchaseLine> lines = [];
  List<PurchaseHistoryEntry> history = [];

  bool get isCancelled => status == 'cancelled';

  Purchase();

  factory Purchase.fromJson(Map<String, dynamic> j) {
    double r(String k) => toRupees(_n(j[k]));
    final p = Purchase()
      ..id = _n(j['id']).toInt()
      ..billNo = '${j['bill_no'] ?? ''}'
      ..billDate = _day(j['bill_date'])
      ..supplierId = (j['supplier_id'] as num?)?.toInt()
      ..supplierName = '${j['supplier_name'] ?? ''}'
      ..supplierPhone = '${j['supplier_phone'] ?? ''}'
      ..supplierGstin = '${j['supplier_gstin'] ?? ''}'
      ..gstEnabled = (j['gst_enabled'] ?? false) as bool
      ..isInterstate = (j['is_interstate'] ?? false) as bool
      ..notes = '${j['notes'] ?? ''}'
      ..subtotal = r('subtotal')
      ..discountTotal = r('discount_total')
      ..taxable = r('taxable_value')
      ..cgst = r('cgst')
      ..sgst = r('sgst')
      ..igst = r('igst')
      ..taxTotal = r('tax_total')
      ..grandTotal = r('grand_total')
      ..amountPaid = r('amount_paid')
      ..balanceDue = r('balance_due')
      ..paymentStatus = '${j['payment_status'] ?? 'unpaid'}'
      ..status = '${j['status'] ?? 'active'}'
      ..cancelReason = '${j['cancel_reason'] ?? ''}'
      ..lineCount = _n(j['line_count']).toInt();
    p.lines = [for (final l in (j['lines'] as List? ?? const [])) PurchaseLine.fromJson(l as Map<String, dynamic>)];
    p.history = [
      for (final h in (j['history'] as List? ?? const []))
        PurchaseHistoryEntry('${(h as Map)['action'] ?? ''}', '${h['by_name'] ?? ''}', DateTime.tryParse('${h['created_at']}')?.toLocal() ?? DateTime.now()),
    ];
    return p;
  }
}

class PurchaseList {
  PurchaseList(this.purchases, this.total, this.payable);
  final List<Purchase> purchases;
  final double total;
  final double payable;
}

class PurchaseRepo {
  Future<PurchaseList> list({DateTime? from, DateTime? to, bool includeCancelled = false}) async {
    final r = await ApiClient.I.get('/purchases', query: {
      if (from != null) 'from': ymdOf(from),
      if (to != null) 'to': ymdOf(to),
      'status': includeCancelled ? 'all' : 'active',
      'limit': 500,
    });
    final t = (r['totals'] as Map?) ?? const {};
    return PurchaseList(
      [for (final j in (r['purchases'] as List)) Purchase.fromJson(j as Map<String, dynamic>)],
      toRupees(_n(t['total'])),
      toRupees(_n(t['payable'])),
    );
  }

  Future<Purchase> get(int id) async => Purchase.fromJson((await ApiClient.I.get('/purchases/$id'))['purchase'] as Map<String, dynamic>);

  Map<String, dynamic> _body({
    required String billNo,
    required DateTime billDate,
    int? supplierId,
    String supplierName = '',
    required bool gst,
    required String notes,
    double? paid,
    required List<PurchaseLine> lines,
    bool updatePrices = true,
  }) =>
      {
        'bill_no': billNo,
        'bill_date': ymdOf(billDate),
        'supplier_id': supplierId,
        'supplier_name': supplierName,
        'gst_enabled': gst,
        'notes': notes,
        if (paid != null) 'amount_paid': toPaise(paid),
        'update_prices': updatePrices,
        'lines': [for (final l in lines) l.toApi()],
      };

  /// Stock and prices change with a purchase, so items and suppliers are refreshed afterwards.
  Future<void> _after() async {
    await Future.wait([InventoryRepo().refresh(), PartyRepo().refresh()]);
  }

  Future<Purchase> create({
    required String billNo,
    required DateTime billDate,
    int? supplierId,
    String supplierName = '',
    required bool gst,
    required String notes,
    required double paid,
    required List<PurchaseLine> lines,
    bool updatePrices = true,
  }) async {
    final r = await ApiClient.I.post('/purchases', _body(
      billNo: billNo, billDate: billDate, supplierId: supplierId, supplierName: supplierName,
      gst: gst, notes: notes, paid: paid, lines: lines, updatePrices: updatePrices,
    ));
    await _after();
    return Purchase.fromJson(r['purchase'] as Map<String, dynamic>);
  }

  Future<Purchase> update(
    int id, {
    required String billNo,
    required DateTime billDate,
    int? supplierId,
    String supplierName = '',
    required bool gst,
    required String notes,
    required List<PurchaseLine> lines,
    bool updatePrices = true,
  }) async {
    final r = await ApiClient.I.put('/purchases/$id', _body(
      billNo: billNo, billDate: billDate, supplierId: supplierId, supplierName: supplierName,
      gst: gst, notes: notes, lines: lines, updatePrices: updatePrices,
    ));
    await _after();
    return Purchase.fromJson(r['purchase'] as Map<String, dynamic>);
  }

  Future<Purchase> pay(int id, double amount) async {
    final r = await ApiClient.I.post('/purchases/$id/payment', {'amount': toPaise(amount)});
    return Purchase.fromJson(r['purchase'] as Map<String, dynamic>);
  }

  Future<Purchase> cancel(int id, String reason) async {
    final r = await ApiClient.I.post('/purchases/$id/cancel', {'reason': reason});
    await _after();
    return Purchase.fromJson(r['purchase'] as Map<String, dynamic>);
  }
}
