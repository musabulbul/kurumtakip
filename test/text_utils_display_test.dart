import 'package:flutter_test/flutter_test.dart';
import 'package:kurum_takip/utils/text_utils.dart';

void main() {
  test('tümü büyük harf adlar Türkçe kurala göre düzelir', () {
    expect(displayPersonName('ZEYNEP KAYA'), 'Zeynep Kaya');
    expect(displayPersonName('SELİN ARSLAN'), 'Selin Arslan');
    expect(displayPersonName('IŞIK ÖZ'), 'Işık Öz');
    expect(displayPersonName('Elif Demir'), 'Elif Demir');
  });

  test('yeni adlar yazıldığı gibi baş harfi büyük saklanır', () {
    expect(toTitleCaseTr('selin arslan'), 'Selin Arslan');
    expect(toUpperCaseTr('selin'), 'SELİN');
  });
}
