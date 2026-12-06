/// Membership state of an organization, read from its `kurumlar` document.
///
/// Mirrors `server/membership.js`; the backend enforces the same rules for
/// online booking, support and AI.
class Membership {
  const Membership._({
    required this.plan,
    required this.planEndsAt,
    required this.graceEndsAt,
    required this.planActive,
    required this.locked,
    required this.aiActive,
    required this.maxUsers,
    required this.staffManagement,
    required this.endText,
  });

  /// After the plan ends, manual features keep working this long.
  static const graceDays = 7;

  /// Plans offered; organizations without one keep full access.
  static const plans = {'mini': 'Mini', 'standart': 'Standart', 'kurumsal': 'Kurumsal'};

  final String? plan;
  final DateTime? planEndsAt;
  final DateTime? graceEndsAt;
  final bool planActive;
  final bool locked;
  final bool aiActive;

  /// Null means unlimited.
  final int? maxUsers;
  final bool staffManagement;

  /// `bitisTarihi` as stored (DD.MM.YYYY).
  final String endText;

  /// Plan ended, grace period running: online booking, support and AI closed.
  bool get expired => !planActive && !locked;

  /// Online booking, support and AI are open only while the plan runs.
  bool get onlineFeatures => planActive;

  /// Whole days left until the plan ends (0 on the last day); null if no end.
  int? daysLeft(DateTime now) {
    final end = planEndsAt;
    if (end == null || !planActive) return null;
    final local = end.toLocal();
    final endDay = DateTime(local.year, local.month, local.day);
    final today = DateTime(now.year, now.month, now.day);
    return endDay.difference(today).inDays;
  }

  /// Personnel list and adding users: open with personnel management or a
  /// multi-user limit.
  bool get userManagement =>
      staffManagement || maxUsers == null || maxUsers! > 1;

  String get graceEndText => formatDate(graceEndsAt);

  static Membership of(Map<dynamic, dynamic>? org, {DateTime? now}) {
    final data = org ?? const {};
    final at = (now ?? DateTime.now()).toUtc();
    final endText = (data['bitisTarihi'] ?? '').toString().trim();
    final planEnd = parseEnd(endText);
    final graceEnd = planEnd?.add(const Duration(days: graceDays));
    final planActive = planEnd == null || planEnd.isAfter(at);
    final locked = graceEnd != null && !graceEnd.isAfter(at);
    final aiEnd = parseEnd((data['aiBitisTarihi'] ?? '').toString());
    final rawPlan = (data['paket'] ?? '').toString();
    final plan = plans.containsKey(rawPlan) ? rawPlan : null;
    final limits = data['limitler'] is Map ? data['limitler'] as Map : const {};
    final rawMax = limits['maxKullanici'];
    final maxUsers = rawMax is int && rawMax > 0
        ? rawMax
        : (plan == 'mini' ? 1 : null);
    final rawStaff = limits['personelYonetimi'];
    final staff = rawStaff is bool ? rawStaff : plan != 'mini';
    return Membership._(
      plan: plan,
      planEndsAt: planEnd,
      graceEndsAt: graceEnd,
      planActive: planActive,
      locked: locked,
      aiActive: planActive && aiEnd != null && aiEnd.isAfter(at),
      maxUsers: maxUsers,
      staffManagement: staff,
      endText: endText,
    );
  }

  /// DD.MM.YYYY as the end of that day in Istanbul (UTC+3).
  static DateTime? parseEnd(String text) {
    final m = RegExp(r'^(\d{1,2})\.(\d{1,2})\.(\d{4})$').firstMatch(text.trim());
    if (m == null) return null;
    final day = int.parse(m[1]!), month = int.parse(m[2]!);
    final date = DateTime.utc(int.parse(m[3]!), month, day, 20, 59, 59);
    return date.day == day && date.month == month ? date : null;
  }

  static String formatDate(DateTime? value) {
    if (value == null) return '';
    final local = value.toUtc().add(const Duration(hours: 3));
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(local.day)}.${two(local.month)}.${local.year}';
  }
}
