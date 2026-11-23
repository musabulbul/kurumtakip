import 'package:cloud_firestore/cloud_firestore.dart';

import '../utils/stock_consumption_utils.dart';

class StockMovementService {
  static Future<void> save({
    required DocumentReference<Map<String, dynamic>> productRef,
    required DocumentReference<Map<String, dynamic>> movementRef,
    required Map<String, dynamic> payload,
  }) async {
    await productRef.firestore.runTransaction((transaction) async {
      final product = await transaction.get(productRef);
      if (!product.exists) throw StateError('Ürün bulunamadı.');
      final data = product.data()!;
      final stock = (data['stok'] as num?)?.toDouble() ?? 0;
      final type = payload['tip'];
      final consumption = payload.containsKey('cikisMiktar');
      final quantity =
          (payload['cikisMiktar'] ??
                  payload['girisMiktar'] ??
                  payload['miktar'])
              as num?;
      final content = (data['icerikMiktari'] as num?)?.toDouble() ?? 1;
      if (quantity == null ||
          !quantity.isFinite ||
          !stock.isFinite ||
          quantity < 0 ||
          (quantity == 0 && type != 'duzeltme')) {
        throw StateError('Geçerli bir miktar girin.');
      }
      late final double nextStock;
      switch (type) {
        case 'duzeltme':
          nextStock = quantity.toDouble();
        case 'giris':
          nextStock = stock + quantity;
        case 'satis':
        case 'tuketim':
          nextStock = stockAfterConsumption(
            stock: stock,
            quantity: quantity.toDouble(),
            contentQuantity: consumption ? content : 1,
          );
        default:
          throw StateError('Geçersiz stok hareketi.');
      }
      if (!nextStock.isFinite) throw StateError('Stok miktarı geçersiz.');
      transaction.update(productRef, {
        'stok': nextStock,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      transaction.set(movementRef, {
        ...payload,
        'urunId': productRef.id,
        'urunAdi': data['ad'] ?? payload['urunAdi'] ?? '',
        'oncekiStok': stock,
        'sonrakiStok': nextStock,
        if (data.containsKey('icerikMiktari')) 'icerikMiktari': content,
        if (data.containsKey('girisUnit')) 'girisUnit': data['girisUnit'],
        if (data.containsKey('cikisUnit')) 'cikisUnit': data['cikisUnit'],
        if (data.containsKey('birim')) 'birim': data['birim'],
        if (consumption) 'girisDusum': quantity / content,
        'createdAt': FieldValue.serverTimestamp(),
      });
    });
  }
}
