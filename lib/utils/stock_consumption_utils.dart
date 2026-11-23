Map<String, double> groupMaterialQuantities(List<Map<String, dynamic>> materials) {
  final quantities = <String, double>{};
  for (final material in materials) {
    final id = (material['urunId'] ?? '').toString().trim();
    final quantity = material['miktar'];
    if (id.isEmpty || id.contains('/') || quantity is! num ||
        !quantity.isFinite || quantity <= 0) {
      throw StateError('Malzeme ve miktar bilgilerini kontrol edin.');
    }
    quantities.update(id, (value) => value + quantity.toDouble(),
        ifAbsent: () => quantity.toDouble());
  }
  if (quantities.length > 100) throw StateError('Bir işlemde en fazla 100 malzeme kullanılabilir.');
  return quantities;
}

double stockAfterConsumption({
  required double stock,
  required double quantity,
  required double contentQuantity,
}) {
  if (!stock.isFinite || !quantity.isFinite || !contentQuantity.isFinite ||
      quantity <= 0 || contentQuantity <= 0) {
    throw StateError('Malzeme stok veya birim bilgisi geçersiz.');
  }
  final remaining = stock - quantity / contentQuantity;
  if (remaining < -1e-9) throw StateError('Malzeme stoğu yetersiz.');
  return remaining < 0 ? 0 : remaining;
}
