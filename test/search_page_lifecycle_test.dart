import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:kurum_takip/controllers/institution_controller.dart';
import 'package:kurum_takip/controllers/user_controller.dart';
import 'package:kurum_takip/pages/ara.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  setUpAll(() async {
    await Firebase.initializeApp();
  });

  tearDown(() {
    Get.reset();
  });

  testWidgets(
    'opening search under Obx preserves the current user and institution',
    (tester) async {
      Get.testMode = true;
      final user = Get.put(UserController());
      final institution = Get.put(InstitutionController());
      user.data.value = {
        'adi': 'Test',
        'soyadi': 'Personel',
        'rol': 'PERSONEL',
      };
      // The institution is still loading, so this fixture needs no database streams.
      institution.data.value = {'kisaad': 'Test Kurum'};
      institution.currentInstitutionId = 'retained-institution';

      await tester.pumpWidget(
        MaterialApp(
          home: Obx(
            () => Column(
              children: [
                Text('${user.data['adi']} • ${institution.data['kisaad']}'),
                const Expanded(child: Ara()),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(user.data['adi'], 'Test');
      expect(institution.data['kisaad'], 'Test Kurum');
      expect(institution.currentInstitutionId, 'retained-institution');
      expect(find.text('Test • Test Kurum'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
