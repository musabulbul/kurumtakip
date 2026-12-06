import 'package:flutter_test/flutter_test.dart';
import 'package:kurum_takip/utils/membership.dart';

void main() {
  test('plan end opens a one-week grace period, then locks', () {
    final org = {'bitisTarihi': '10.12.2026'};
    final active = Membership.of(org, now: DateTime.utc(2026, 12, 10, 12));
    expect(active.planActive, isTrue);
    expect(active.daysLeft(DateTime(2026, 12, 3)), 7);
    final grace = Membership.of(org, now: DateTime.utc(2026, 12, 11, 9));
    expect(grace.expired, isTrue);
    expect(grace.onlineFeatures, isFalse);
    expect(grace.graceEndText, '17.12.2026');
    final locked = Membership.of(org, now: DateTime.utc(2026, 12, 18, 9));
    expect(locked.locked, isTrue);
    expect(locked.expired, isFalse);
  });

  test('no end date means no restriction', () {
    final m = Membership.of({}, now: DateTime.utc(2030));
    expect(m.planActive, isTrue);
    expect(m.locked, isFalse);
    expect(m.userManagement, isTrue);
  });

  test('AI needs both the add-on and the plan', () {
    final now = DateTime.utc(2026, 12, 6);
    expect(Membership.of({'bitisTarihi': '01.01.2027'}, now: now).aiActive, isFalse);
    expect(
      Membership.of({'bitisTarihi': '01.01.2027', 'aiBitisTarihi': '20.12.2026'}, now: now).aiActive,
      isTrue,
    );
    expect(
      Membership.of({'bitisTarihi': '01.12.2026', 'aiBitisTarihi': '20.12.2026'}, now: now).aiActive,
      isFalse,
    );
  });

  test('mini is single user without personnel management; overrides win', () {
    final mini = Membership.of({'paket': 'mini'});
    expect(mini.maxUsers, 1);
    expect(mini.staffManagement, isFalse);
    expect(mini.userManagement, isFalse);
    final two = Membership.of({'paket': 'mini', 'limitler': {'maxKullanici': 2}});
    expect(two.userManagement, isTrue);
    expect(two.staffManagement, isFalse);
    final opened = Membership.of({'paket': 'mini', 'limitler': {'personelYonetimi': true}});
    expect(opened.staffManagement, isTrue);
    expect(Membership.of({'paket': 'standart'}).maxUsers, isNull);
  });
}
