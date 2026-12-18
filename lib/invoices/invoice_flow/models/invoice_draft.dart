import '../../../models/onboarding_data.dart';
import '../../../data/models/app_settings.dart';

enum InvoiceDocType {
  gstInvoice,
  retailInvoice,
  estimate,
  proforma,
  deliveryChallan,
}

class InvoiceDraft {
  InvoiceDocType type;

  // Party / Customer
  Party? party;
  bool cashCustomer = false;

  // Header
  String invoiceNo = ""; // preview only; the server assigns the real number on save
  DateTime date = DateTime.now();

  // Items
  final List<InvoiceLine> lines = [];

  // Optional details
  String notes = "";
  String terms = "";
  String paymentMethod = "Cash"; // Cash, UPI, Card, Bank, Credit
  DateTime? dueDate;

  // Sale details (Vyapar-style)
  /// 'Immediate', 'Net 15', 'Net 30' ... Sent to the server, which sets the due date when [dueDate] is null.
  String paymentTerms = "Immediate";
  int? godownId; // null = Main Godown / godowns not in use
  String godownName = "";
  String eWayBillNo = "";
  bool reverseCharge = false;
  double tcsRate = 0; // %, added to the total
  double tdsRate = 0; // %, deducted from the total

  /// Settings loaded by the flow (composite scheme, TCS/TDS switches, godowns ...). Null until loaded.
  AppSettings? prefs;

  static const termOptions = ["Immediate", "Net 15", "Net 30", "Net 45", "Net 60"];

  /// Due date implied by [paymentTerms] and [date] (null for Immediate).
  DateTime? get termDueDate {
    final m = RegExp(r'(\d+)').firstMatch(paymentTerms);
    if (m == null) return null;
    return date.add(Duration(days: int.parse(m.group(1)!)));
  }

  InvoiceDraft({required this.type});

  bool isGst(OnboardingData onboarding) {
    // If onboarding GST is off → non-GST UI
    if (onboarding.gstRegistered != true) return false;
    // Composite scheme dealers cannot charge GST (Bill of Supply)
    if (prefs?.compositeScheme == true) return false;

    // Delivery challan / estimate / proforma may still show GST columns depending on business,
    // but Phase-0: show GST when GST registered and document is gstInvoice OR wholesale mode.
    if (type == InvoiceDocType.gstInvoice) return true;
    if (type == InvoiceDocType.retailInvoice) return false;
    // For others: keep GST visible if GST registered (demo)
    return true;
  }

  bool isRetail(OnboardingData onboarding) {
    final bt = (onboarding.businessType ?? "").toLowerCase();
    return bt == "retailer";
  }

  bool isWholesaleLike(OnboardingData onboarding) {
    final bt = (onboarding.businessType ?? "").toLowerCase();
    return bt == "wholesaler" || bt == "distributor";
  }

  // ---------- Preview totals (mirror the server's maths; the server's numbers are the ones saved) ----------
  double subtotalFor(bool gst) => lines.fold(0.0, (a, l) => a + l.subtotalExTax(gst));
  double discountTotalFor(bool gst) => lines.fold(0.0, (a, l) => a + l.discountExTax(gst));
  double taxableFor(bool gst) => lines.fold(0.0, (a, l) => a + l.taxableFor(gst));
  double taxTotal({required bool gstEnabled}) => lines.fold(0.0, (a, l) => a + l.taxFor(gstEnabled));
  double cessTotal({required bool gstEnabled}) => lines.fold(0.0, (a, l) => a + l.cessFor(gstEnabled));
  double _linesTotal(bool gst) => lines.fold(0.0, (a, l) => a + l.totalFor(gst));
  double tcsAmount({required bool gstEnabled}) => _linesTotal(gstEnabled) * tcsRate / 100;
  double tdsAmount({required bool gstEnabled}) => taxableFor(gstEnabled) * tdsRate / 100;
  double grandTotal({required bool gstEnabled}) =>
      _linesTotal(gstEnabled) + tcsAmount(gstEnabled: gstEnabled) - tdsAmount(gstEnabled: gstEnabled);
}

class Party {
  final int id; // server id (0 = unknown)
  final String name;
  final String phone;
  final double outstanding;
  final bool gstRegistered;

  Party({
    this.id = 0,
    required this.name,
    required this.phone,
    required this.outstanding,
    required this.gstRegistered,
  });
}

class CatalogItem {
  final int? itemId; // server item id (null = free-text line, no stock effect)
  final String name;
  final String unit; // pcs, box, kg
  final double rate;
  final int gstSlab; // 0,5,12,18,28
  final String hsn; // optional
  final double mrp; // printed MRP in rupees (0 = unknown)

  CatalogItem({
    this.mrp = 0,
    this.itemId,
    required this.name,
    required this.unit,
    required this.rate,
    required this.gstSlab,
    required this.hsn,
  });
}

class InvoiceLine {
  final CatalogItem item;
  int qty;
  double rate; // rupees; with tax when [taxInclusive]
  bool discountIsPercent;
  double discountValue; // percent OR rupees
  int gstSlab; // from item

  // Vyapar-style line details
  bool taxInclusive; // "Rate (Price/Unit): With Tax"
  double mrp;
  String batchNo;
  DateTime? mfgDate;
  DateTime? expDate;
  String modelNo;
  String size;
  double cessRate; // % of taxable value
  double additionalCess; // flat rupees

  InvoiceLine({
    required this.item,
    this.qty = 1,
    required this.rate,
    this.discountIsPercent = true,
    this.discountValue = 0,
    required this.gstSlab,
    this.taxInclusive = false,
    this.mrp = 0,
    this.batchNo = "",
    this.mfgDate,
    this.expDate,
    this.modelNo = "",
    this.size = "",
    this.cessRate = 0,
    this.additionalCess = 0,
  });

  double get lineBase => qty * rate;

  double get discountAmount {
    if (discountValue <= 0) return 0;
    if (discountIsPercent) return lineBase * (discountValue / 100);
    return discountValue.clamp(0, lineBase).toDouble();
  }

  double get _after => (lineBase - discountAmount).clamp(0, double.infinity).toDouble();

  bool _incl(bool gst) => gst && taxInclusive && gstSlab > 0;

  double taxableFor(bool gst) => _incl(gst) ? _after * 100 / (100 + gstSlab) : _after;
  double taxFor(bool gst) {
    if (!gst) return 0;
    return _incl(gst) ? _after - taxableFor(gst) : _after * gstSlab / 100;
  }

  double cessFor(bool gst) => gst ? taxableFor(gst) * cessRate / 100 + additionalCess : 0;

  /// Discount as shown on the summary: for a tax-inclusive rate it is the part without tax.
  double discountExTax(bool gst) => _incl(gst) ? discountAmount * 100 / (100 + gstSlab) : discountAmount;
  double subtotalExTax(bool gst) => taxableFor(gst) + discountExTax(gst);

  double totalFor(bool gst) => taxableFor(gst) + taxFor(gst) + cessFor(gst);

  double lineTotal({required bool gstEnabled}) => totalFor(gstEnabled);
}
