import 'package:cloud_firestore/cloud_firestore.dart';

import '../utils/account_status_utils.dart';
import '../utils/membership.dart';

/// Checks the plan's user limit before a user is added or reactivated.
/// Returns a message to show when the limit is reached, otherwise null.
Future<String?> userLimitMessage(
  String orgId,
  Map<dynamic, dynamic> orgData, {
  FirebaseFirestore? firestore,
}) async {
  final max = Membership.of(orgData).maxUsers;
  if (max == null) return null;
  final users = await (firestore ?? FirebaseFirestore.instance)
      .collection('kullanicilar')
      .where('kurumkodu', isEqualTo: orgId)
      .get();
  final active = users.docs.where((d) => isActiveStaffAccount(d.data()));
  if (active.length < max) return null;
  return 'Paketiniz en fazla $max aktif kullanıcıya izin veriyor. '
      'Daha fazla kullanıcı için paketinizi yükseltin veya destek ekibimizle '
      'iletişime geçin.';
}
