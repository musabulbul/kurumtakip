import 'package:flutter_test/flutter_test.dart';
import 'package:kurum_takip/utils/price_list_parser.dart';

void main() {
  test('dosyadaki fiyat ve süre hazır listedeki aynı adlı satıra işlenir', () {
    final rows = [
      PriceRow(name: 'Manikür', selected: false, durationMinutes: 30),
      PriceRow(name: 'Hydrafacial', selected: false, durationMinutes: 60),
      PriceRow(name: 'Kaş alma', existing: true, selected: false),
    ];
    final result = mergePriceRows(rows, [
      PriceRow(name: 'manikür', price: 500, durationMinutes: 45),
      PriceRow(name: 'Hydrafacial', price: 2200, durationMinutes: 75),
      PriceRow(name: 'Kaş alma', price: 150),
      PriceRow(name: 'Protez tırnak', price: 1200, durationMinutes: 90),
    ]);
    expect(result.added, 1);
    expect(result.updated, 3);
    expect(rows.length, 4);
    expect(rows[0].price, 500);
    expect(rows[0].durationMinutes, 45);
    expect(rows[0].selected, isTrue);
    expect(rows[1].durationMinutes, 75);
    expect(rows[1].selected, isTrue);
    // Kurumda zaten tanımlı hizmet yeniden seçilmez.
    expect(rows[2].selected, isFalse);
    expect(rows[3].name, 'Protez tırnak');
  });

  test('fiyatsız yeni satır mevcut fiyatı silmez', () {
    final rows = [PriceRow(name: 'Pedikür', price: 600)];
    mergePriceRows(rows, [PriceRow(name: 'Pedikür')]);
    expect(rows.single.price, 600);
  });
}
