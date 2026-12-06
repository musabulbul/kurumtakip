import 'package:flutter_test/flutter_test.dart';
import 'package:kurum_takip/utils/account_balance.dart';

void main() {
  test('service charges increase debt and payments decrease it', () {
    const balance = AccountBalance(1000 - 400);
    expect(balance.debt, 600);
    expect(balance.credit, 0);
    expect(balance.label, 'borç');
  });
  test('overpayment is customer credit', () {
    const balance = AccountBalance(1000 - 1200);
    expect(balance.debt, 0);
    expect(balance.credit, 200);
    expect(balance.label, 'alacak');
    expect(const AccountBalance(0).label, 'bakiye');
  });
}
