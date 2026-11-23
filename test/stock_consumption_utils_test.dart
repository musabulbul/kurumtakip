import 'package:flutter_test/flutter_test.dart';
import 'package:kurum_takip/utils/stock_consumption_utils.dart';

void main() {
  test('repeated product lines are combined before checking stock', () {
    final quantities = groupMaterialQuantities([
      {'urunId': 'cream', 'miktar': 60},
      {'urunId': 'cream', 'miktar': 50},
    ]);
    expect(quantities, {'cream': 110});
    expect(
      () => stockAfterConsumption(
        stock: 1,
        quantity: quantities['cream']!,
        contentQuantity: 100,
      ),
      throwsStateError,
    );
  });

  test(
    'consumption uses product content quantity and supports exact depletion',
    () {
      expect(
        stockAfterConsumption(stock: 2, quantity: 50, contentQuantity: 100),
        1.5,
      );
      expect(
        stockAfterConsumption(stock: 1, quantity: 100, contentQuantity: 100),
        0,
      );
    },
  );

  test('insufficient and invalid stock input is rejected', () {
    expect(
      () =>
          stockAfterConsumption(stock: 0.1, quantity: 20, contentQuantity: 100),
      throwsStateError,
    );
    expect(
      () => stockAfterConsumption(stock: 1, quantity: 1, contentQuantity: 0),
      throwsStateError,
    );
    expect(
      () => stockAfterConsumption(
        stock: double.nan,
        quantity: 1,
        contentQuantity: 100,
      ),
      throwsStateError,
    );
    expect(
      () => groupMaterialQuantities([
        {'urunId': 'x', 'miktar': -1},
      ]),
      throwsStateError,
    );
    expect(
      () => groupMaterialQuantities([
        {'urunId': 'x', 'miktar': double.infinity},
      ]),
      throwsStateError,
    );
    expect(
      () => groupMaterialQuantities([
        {'urunId': '', 'miktar': 1},
      ]),
      throwsStateError,
    );
  });

  test('small rounding differences do not produce negative stock', () {
    expect(
      stockAfterConsumption(
        stock: 0.3,
        quantity: 0.1 + 0.2,
        contentQuantity: 1,
      ),
      0,
    );
  });
}
