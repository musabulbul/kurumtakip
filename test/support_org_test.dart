import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:kurum_takip/controllers/institution_controller.dart';
import 'package:kurum_takip/controllers/user_controller.dart';
import 'package:kurum_takip/widgets/support_chat.dart';

void main() {
  tearDown(Get.reset);

  test('support org falls back to loaded institution data and the user record', () {
    expect(supportOrgId(), '');
    final user = Get.put(UserController());
    user.data.value = {'kurumkodu': 'from-user'};
    expect(supportOrgId(), 'from-user');
    final kurum = Get.put(InstitutionController());
    kurum.data.value = {'kurumkodu': 'from-data'};
    expect(supportOrgId(), 'from-data');
    kurum.currentInstitutionId = 'loaded';
    expect(supportOrgId(), 'loaded');
    kurum.currentInstitutionId = '../bad';
    expect(supportOrgId(), 'from-data');
  });
}
