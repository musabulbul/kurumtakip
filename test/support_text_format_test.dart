import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kurum_takip/support/support_text_format.dart';

void main() {
  test('kalın işaretleri kaldırılır, metin kalın olur', () {
    final span = supportReplySpan('Yarın **6 aktif randevu** var.', const TextStyle());
    expect(span.toPlainText(), 'Yarın 6 aktif randevu var.');
    final boldPart = span.children!.cast<TextSpan>().firstWhere((s) => s.text == '6 aktif randevu');
    expect(boldPart.style!.fontWeight, FontWeight.w700);
  });

  test('madde ve başlık işaretleri sadeleşir', () {
    final span = supportReplySpan('## Paketler\n* Aktif Paketler\n- Ödeme', null);
    expect(span.toPlainText(), 'Paketler\n• Aktif Paketler\n• Ödeme');
  });
}
