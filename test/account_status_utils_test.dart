import 'package:flutter_test/flutter_test.dart';
import 'package:kurum_takip/utils/account_status_utils.dart';

void main() {
  test('legacy account without status stays active', () {
    expect(isActiveStaffAccount({'email': 'test@example.com'}), isTrue);
  });

  test('inactive statuses are rejected consistently', () {
    expect(isActiveStaffAccount({'durum': ' PASİF '}), isFalse);
    expect(isActiveStaffAccount({'durum': 'PASIF'}), isFalse);
    expect(isActiveStaffAccount({'durum': 'pasif'}), isFalse);
    expect(isActiveStaffAccount({'durum': 'AYRILDI'}), isFalse);
  });
}
