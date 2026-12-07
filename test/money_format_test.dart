import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:kurum_takip/utils/money_format.dart';

void main() {
  setUpAll(() => initializeDateFormatting('tr_TR'));

  test('tutarlar Türkçe binlik ayraçla yazılır', () {
    expect(formatTl(4000), '4.000 TL');
    expect(formatTl(7900.0), '7.900 TL');
    expect(formatTl(1250.5), '1.250,50 TL');
    expect(formatTl(0), '0 TL');
    expect(formatTl(null), '0 TL');
  });

  test('miktarlar gereksiz ondalık göstermez', () {
    expect(formatQuantity(24.0), '24');
    expect(formatQuantity(2.5), '2,5');
    expect(formatQuantity(3000), '3.000');
  });
}
