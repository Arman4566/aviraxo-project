/// The server stores money as integer paise. The app works in rupees (double) on screen.
int toPaise(num rupees) => (rupees * 100).round();
double toRupees(num paise) => paise / 100.0;

/// Display preferences from Settings > General. Money is always stored in paise (2 decimals); this only changes how it is shown.
class MoneyConfig {
  /// 0, 1 or 2 digits after the point. With 2, whole rupees are shown without ".00" (the original behaviour).
  static int decimals = 2;
  static void apply(int places) => decimals = places.clamp(0, 2);
}

/// Date format from Settings > General. Pattern letters: dd, MM, yyyy (e.g. dd/MM/yyyy, MM/dd/yyyy, yyyy-MM-dd).
class DateFmt {
  static const options = ['dd/MM/yyyy', 'MM/dd/yyyy', 'yyyy-MM-dd', 'dd-MM-yyyy'];
  static String pattern = 'dd/MM/yyyy';
  static void apply(String p) => pattern = options.contains(p) ? p : 'dd/MM/yyyy';

  static String format(DateTime d, {String? p}) => (p ?? pattern)
      .replaceAll('yyyy', d.year.toString().padLeft(4, '0'))
      .replaceAll('MM', d.month.toString().padLeft(2, '0'))
      .replaceAll('dd', d.day.toString().padLeft(2, '0'));
}

/// Formats paise as rupees with Indian digit grouping: 123456789 paise -> ₹12,34,567.89 (decimals only when needed).
String inr(num paise, {bool symbol = true}) {
  final neg = paise < 0;
  var abs = paise.abs().round();
  final d = MoneyConfig.decimals;
  if (d < 2) {
    final unit = d == 0 ? 100 : 10;
    abs = ((abs / unit).round()) * unit;
  }
  final rupees = abs ~/ 100;
  final p = abs % 100;
  var s = rupees.toString();
  if (s.length > 3) {
    final last3 = s.substring(s.length - 3);
    var rest = s.substring(0, s.length - 3);
    final parts = <String>[];
    while (rest.length > 2) {
      parts.insert(0, rest.substring(rest.length - 2));
      rest = rest.substring(0, rest.length - 2);
    }
    if (rest.isNotEmpty) parts.insert(0, rest);
    s = '${parts.join(',')},$last3';
  }
  final dec = p == 0 ? '' : (d == 1 ? '.${(p ~/ 10)}' : '.${p.toString().padLeft(2, '0')}');
  return '${neg ? '-' : ''}${symbol ? '₹' : ''}$s$dec';
}

/// Short rupee text for chart labels and tight tiles: ₹950, ₹12.5k, ₹3.2L (lakh), ₹1.4Cr (crore).
String compactInr(num paise) {
  final r = paise / 100;
  final a = r.abs();
  String f(double v) => v >= 100 || v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(1);
  final sign = r < 0 ? '-' : '';
  if (a >= 10000000) return '$sign₹${f(a / 10000000)}Cr';
  if (a >= 100000) return '$sign₹${f(a / 100000)}L';
  if (a >= 1000) return '$sign₹${f(a / 1000)}k';
  return '$sign₹${a.round()}';
}
