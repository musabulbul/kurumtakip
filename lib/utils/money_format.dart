import 'package:intl/intl.dart';

final _whole = NumberFormat.decimalPattern('tr_TR')..maximumFractionDigits = 0;
final _fraction = NumberFormat.decimalPattern('tr_TR')
  ..minimumFractionDigits = 2
  ..maximumFractionDigits = 2;

/// Türkçe biçimli tutar: 4000 → "4.000", 1250.5 → "1.250,50".
String formatAmount(num? value) {
  final amount = (value ?? 0).toDouble();
  final rounded = (amount * 100).roundToDouble() / 100;
  return rounded == rounded.truncateToDouble()
      ? _whole.format(rounded)
      : _fraction.format(rounded);
}

/// Türkçe biçimli tutar ve para birimi: 4000 → "4.000 TL".
String formatTl(num? value) => '${formatAmount(value)} TL';

/// Türkçe biçimli miktar: 24.0 → "24", 2.5 → "2,5", 3000 → "3.000".
String formatQuantity(num? value) {
  final amount = (value ?? 0).toDouble();
  final format = NumberFormat.decimalPattern('tr_TR')..maximumFractionDigits = 2;
  return format.format(amount);
}

/// Kayıtlı birim kodunun okunur hali: "Ml." → "ml", "Adet" → "adet".
String displayUnit(String unit) {
  switch (unit.trim()) {
    case 'Adet':
      return 'adet';
    case 'Lt.':
      return 'lt';
    case 'Ml.':
      return 'ml';
    case 'Paket':
      return 'paket';
    case 'Gr.':
      return 'g';
    default:
      return unit.trim();
  }
}
