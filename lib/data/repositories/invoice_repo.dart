import '../../core/api_client.dart';
import '../../core/money.dart';
import '../models/invoice_entity.dart';
import '../../models/onboarding_data.dart';
import '../../invoices/invoice_flow/models/invoice_draft.dart';
import 'cached_list.dart';
import 'inventory_repo.dart';
import 'party_repo.dart';

String _ymd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

Map<String, dynamic> _extraLine({
  required bool taxInclusive,
  required double mrp,
  required String batchNo,
  required String? mfgDate,
  required String? expDate,
  required String modelNo,
  required String size,
  required double cessRate,
  required double additionalCess,
}) =>
    {
      'tax_inclusive': taxInclusive,
      'mrp': toPaise(mrp),
      'batch_no': batchNo,
      'mfg_date': (mfgDate == null || mfgDate.isEmpty) ? null : mfgDate,
      'exp_date': (expDate == null || expDate.isEmpty) ? null : expDate,
      'model_no': modelNo,
      'size': size,
      'cess_rate': cessRate,
      'additional_cess': toPaise(additionalCess),
    };

/// Invoices are created and numbered by the server, which also does all the maths
/// (GST split, totals), moves stock and updates the customer's balance.
class InvoiceRepo {
  static final CachedList<InvoiceEntity> _cache = CachedList<InvoiceEntity>(() async {
    final r = await ApiClient.I.get('/invoices', query: {'limit': 500});
    return (r['invoices'] as List).map((j) => InvoiceEntity.fromJson(j as Map<String, dynamic>)).toList();
  });

  static void reset() => _cache.clear();

  /// Newest first. Cancelled invoices are not included.
  Stream<List<InvoiceEntity>> watchAll() => _cache.watch();

  Future<void> refresh() => _cache.refresh();

  /// Everything an invoice change can touch: invoice list, customer balances and stock.
  static Future<void> refreshAfterChange() async {
    await Future.wait([
      _cache.refresh(),
      PartyRepo().refresh(),
      InventoryRepo().refresh(),
    ]);
  }

  /// Full invoice with lines and payments.
  Future<InvoiceEntity?> getById(int id) async {
    try {
      final r = await ApiClient.I.get('/invoices/$id');
      return InvoiceEntity.fromJson(r['invoice'] as Map<String, dynamic>);
    } on ApiException catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  Future<List<InvoiceLineEntity>> getLinesFor(InvoiceEntity inv) async {
    if (inv.lines.isNotEmpty) return inv.lines;
    final full = await getById(inv.id);
    return full?.lines ?? [];
  }

  /// Invoices between two dates. [end] is exclusive (midnight after the last day), like DateTimeRange.end.
  Future<List<InvoiceEntity>> listRange(DateTime start, DateTime end) async {
    final last = end.subtract(const Duration(days: 1));
    final r = await ApiClient.I.get('/invoices', query: {'from': _ymd(start), 'to': _ymd(last.isBefore(start) ? start : last), 'limit': 1000});
    return (r['invoices'] as List).map((j) => InvoiceEntity.fromJson(j as Map<String, dynamic>)).toList();
  }

  Future<List<InvoiceEntity>> listForParty(int partyId) async {
    final r = await ApiClient.I.get('/invoices', query: {'party_id': partyId, 'limit': 500});
    return (r['invoices'] as List).map((j) => InvoiceEntity.fromJson(j as Map<String, dynamic>)).toList();
  }

  /// The number the next document of this type will get (shown on the preview; the server assigns the real one).
  Future<String> nextInvoiceNo([InvoiceDocType type = InvoiceDocType.gstInvoice]) async {
    final r = await ApiClient.I.get('/invoices/next-number', query: {'doc_type': type.name});
    return (r['invoice_no'] ?? '') as String;
  }

  /// Sends the draft to the server. Returns the new invoice id, or -1 when saved offline.
  Future<int> saveDraft({
    required OnboardingData onboarding,
    required InvoiceDraft draft,
    String? clientRef,
  }) async {
    final gstEnabled = draft.isGst(onboarding);
    final partyId = (!draft.cashCustomer && draft.party != null && draft.party!.id > 0) ? draft.party!.id : null;

    final body = <String, dynamic>{
      'doc_type': draft.type.name,
      'party_id': partyId,
      'cash_customer': draft.cashCustomer,
      'invoice_date': _ymd(draft.date),
      'due_date': draft.dueDate == null ? null : _ymd(draft.dueDate!),
      'payment_method': draft.paymentMethod,
      'gst_enabled': gstEnabled,
      'notes': draft.notes,
      'terms': draft.terms,
      'godown_id': draft.godownId,
      if (draft.paymentMethod == 'Credit') 'payment_terms': draft.paymentTerms,
      'e_way_bill_no': draft.eWayBillNo.trim(),
      'reverse_charge': draft.reverseCharge,
      'tcs_rate': draft.tcsRate,
      'tds_rate': draft.tdsRate,
      'lines': draft.lines
          .map((l) => {
                'item_id': l.item.itemId,
                'name': l.item.name,
                'unit': l.item.unit,
                'hsn': l.item.hsn,
                'gst_slab': l.gstSlab,
                'qty': l.qty,
                'rate': toPaise(l.rate),
                'discount_is_percent': l.discountIsPercent,
                'discount_value': l.discountIsPercent ? l.discountValue : toPaise(l.discountValue),
                ..._extraLine(
                  taxInclusive: l.taxInclusive,
                  mrp: l.mrp,
                  batchNo: l.batchNo,
                  mfgDate: l.mfgDate == null ? null : _ymd(l.mfgDate!),
                  expDate: l.expDate == null ? null : _ymd(l.expDate!),
                  modelNo: l.modelNo,
                  size: l.size,
                  cessRate: l.cessRate,
                  additionalCess: l.additionalCess,
                ),
              })
          .toList(),
    };

    // client_ref makes a retry safe: if the first attempt reached the server but the reply was lost, the server
    // returns the same invoice instead of creating a second one. Offline, the invoice is queued and returns -1.
    final r = await ApiClient.I.postQueued('/invoices', {...body, if (clientRef != null) 'client_ref': clientRef});
    if (r['queued'] == true) return -1;
    await refreshAfterChange();
    return ((r['invoice'] as Map)['id'] as num).toInt();
  }

  Future<InvoiceEntity> cancel(int id, String reason) async {
    final r = await ApiClient.I.post('/invoices/$id/cancel', {'reason': reason});
    await refreshAfterChange();
    return InvoiceEntity.fromJson(r['invoice'] as Map<String, dynamic>);
  }

  /// Edits an existing invoice. The server redoes the GST maths, puts the old stock back, takes the new stock,
  /// fixes the customer's balance and writes an audit entry. Throws the server's reason when it is refused
  /// (cancelled invoice, locked books, not enough stock, total below what was already received...).
  Future<InvoiceEntity> update(
    int id, {
    required DateTime date,
    DateTime? dueDate,
    required String paymentMethod,
    required bool gstEnabled,
    required String notes,
    required String terms,
    required bool cashCustomer,
    int? partyId,
    required List<InvoiceLineEntity> lines,
    int? godownId,
    String? paymentTerms,
    String? eWayBillNo,
    bool? reverseCharge,
    double tcsRate = 0,
    double tdsRate = 0,
  }) async {
    final body = <String, dynamic>{
      'party_id': partyId,
      'cash_customer': cashCustomer,
      'invoice_date': _ymd(date),
      'due_date': dueDate == null ? null : _ymd(dueDate),
      'payment_method': paymentMethod,
      'gst_enabled': gstEnabled,
      'notes': notes,
      'terms': terms,
      if (godownId != null) 'godown_id': godownId,
      if (paymentTerms != null) 'payment_terms': paymentTerms,
      if (eWayBillNo != null) 'e_way_bill_no': eWayBillNo,
      if (reverseCharge != null) 'reverse_charge': reverseCharge,
      'tcs_rate': tcsRate,
      'tds_rate': tdsRate,
      'lines': lines
          .map((l) => {
                'item_id': l.itemId,
                'name': l.name,
                'unit': l.unit,
                'hsn': l.hsn,
                'gst_slab': l.gstSlab,
                'qty': l.qty,
                'rate': toPaise(l.rate),
                'discount_is_percent': l.discountIsPercent,
                'discount_value': l.discountIsPercent ? l.discountValue : toPaise(l.discountValue),
                ..._extraLine(
                  taxInclusive: l.taxInclusive,
                  mrp: l.mrp,
                  batchNo: l.batchNo,
                  mfgDate: l.mfgDate,
                  expDate: l.expDate,
                  modelNo: l.modelNo,
                  size: l.size,
                  cessRate: l.cessRate,
                  additionalCess: l.additionalCess,
                ),
              })
          .toList(),
    };
    final r = await ApiClient.I.put('/invoices/$id', body);
    await refreshAfterChange();
    return InvoiceEntity.fromJson(r['invoice'] as Map<String, dynamic>);
  }
}
