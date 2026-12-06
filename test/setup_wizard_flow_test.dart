import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kurum_takip/pages/onboarding/org_setup_wizard.dart';
import 'package:kurum_takip/pages/onboarding/price_import_page.dart';
import 'package:kurum_takip/pages/onboarding/price_import_rows.dart';
import 'package:kurum_takip/services/service_catalog_service.dart';
import 'package:kurum_takip/pages/onboarding/setup_hours_editor.dart';
import 'package:kurum_takip/services/onboarding_service.dart';
import 'package:kurum_takip/utils/service_templates.dart';
import 'package:kurum_takip/widgets/setup_progress_banner.dart';

/// Organization that already finished profile, hours and services.
class LateStageFixture extends OnboardingService {
  LateStageFixture() : super(token: () async => 'fixture');
  final saved = <(String, Map<String, dynamic>)>[];
  final Map<String, dynamic> state = {
    'ok': true,
    'orgId': 'o',
    'profile': {
      'kurumadi': 'Salon Bella',
      'kurumturu': 'Kuaför',
      'il': 'Antalya',
      'ilce': '',
      'hizmetGrubu': 'kadin',
      'danisanTerimi': 'musteri',
    },
    'progress': {
      'revision': 3,
      'completed': false,
      'completedSteps': <String>['profile', 'hours', 'services'],
    },
    'workingHours': {
      for (var i = 1; i <= 7; i++)
        '$i': {
          'isOpen': i <= 5,
          'windows': [
            {'start': '09:00', 'end': '18:00'},
          ],
        },
    },
    'rooms': [
      {'id': 'r1', 'name': 'Koltuk 1'},
    ],
    'services': [
      {'id': 's1', 'name': 'Saç kesimi'},
    ],
    'staffCount': 1,
  };
  @override
  Future<Map<String, dynamic>> load(String orgId) async => state;
  @override
  Future<Map<String, dynamic>> save({
    required String orgId,
    required int revision,
    required String step,
    required Map<String, dynamic> payload,
  }) async {
    saved.add((step, payload));
    state['progress']['revision']++;
    if (step == 'complete') {
      state['progress']['completed'] = true;
    } else {
      (state['progress']['completedSteps'] as List).add(step);
    }
    return state;
  }
}

Future<void> tapText(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text).first);
  await tester.pumpAndSettle();
  await tester.tap(find.text(text).first);
  await tester.pumpAndSettle();
}

void main() {
  test('catalog is categorized, unticked and has no invented prices', () {
    final hair = serviceTemplateFor('Kuaför', group: 'kadin');
    expect(hair.length, greaterThan(50));
    expect(hair.every((r) => r.price == null && !r.selected), isTrue);
    expect(hair.every((r) => r.durationMinutes != null), isTrue);
    expect(
      hair.map((r) => r.category).toSet(),
      containsAll(['Saç boyama', 'Gelin ve özel gün']),
    );
    for (final sector in serviceSectors) {
      final names = catalogRows([sector]).map((r) => r.name.toLowerCase());
      expect(names.toSet().length, names.length, reason: sector.id);
    }
  });

  test('business type and service group pick the right sectors', () {
    List<String> ids(String type, [String? group]) =>
        sectorsFor(type, group: group).map((s) => s.id).toList();
    expect(ids('Erkek KUAFÖRÜ'), ['barber']);
    expect(ids('Kuaför', 'erkek'), ['barber']);
    expect(ids('Kuaför', 'karma'), ['hair', 'barber']);
    expect(ids('Güzellik salonu'), ['beauty', 'nail']);
    expect(ids('Diş kliniği'), ['dental']);
    expect(ids('Oto yıkama'), isEmpty);
    expect(ids(''), isEmpty);
    final mixed = serviceTemplateFor(
      'Kuaför',
      group: 'karma',
    ).map((r) => r.name);
    expect(
      mixed,
      containsAll(['Saç kesimi', 'Saç kesimi (erkek)', 'Sakal tıraşı']),
    );
    final beauty = serviceTemplateFor('Güzellik merkezi').map((r) => r.name);
    expect(beauty, containsAll(['Hydrafacial', 'Protez tırnak (jel)']));
  });

  test('banner progress counts recorded steps only', () {
    expect(setupProgressOf(null), (0, 5));
    expect(
      setupProgressOf({
        'completedSteps': ['profile', 'hours', 'bogus'],
      }),
      (2, 5),
    );
  });

  testWidgets('banner shows progress and actions', (tester) async {
    var continued = 0, hidden = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SetupProgressBanner(
            onboarding: const {
              'completedSteps': ['profile', 'hours'],
            },
            onContinue: () => continued++,
            onHide: () => hidden++,
          ),
        ),
      ),
    );
    expect(find.textContaining('%40 tamam · 3 adım kaldı'), findsOneWidget);
    await tester.tap(find.text('Devam et'));
    await tester.tap(find.byTooltip('Şimdilik gizle'));
    expect((continued, hidden), (1, 1));
  });

  testWidgets('hour presets fill the whole week in one tap', (tester) async {
    Map<String, dynamic> days = {};
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SetupHoursEditor(
              initial: const {},
              onChanged: (v) => days = v,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Hafta içi 09:00–19:00, Cumartesi 10:00–17:00'));
    await tester.pumpAndSettle();
    expect(days['1']['isOpen'], isTrue);
    expect(days['1']['windows'], [
      {'start': '09:00', 'end': '19:00'},
    ]);
    expect(days['6']['windows'].first['start'], '10:00');
    expect(days['7']['isOpen'], isFalse);
    expect(find.text('19:00'), findsNWidgets(5));
  });

  testWidgets(
    'wizard finishes without confirmation checkboxes and celebrates',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final fixture = LateStageFixture();
      await tester.pumpWidget(
        MaterialApp(
          home: OrgSetupWizard(orgId: 'o', service: fixture),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Adım 4 / 6 · yaklaşık 3 dk kaldı'), findsOneWidget);
      expect(find.byType(CheckboxListTile), findsNothing);
      expect(find.textContaining('Şu an yalnız siz varsınız'), findsOneWidget);

      await tapText(tester, 'Ekip tamam, devam et');
      expect(fixture.saved.single.$1, 'team');
      expect(fixture.saved.single.$2, {'confirmed': true});
      expect(
        find.text('Ekip adımı tamam. Bitişe çok az kaldı.'),
        findsOneWidget,
      );

      await tapText(tester, 'Devam et'); // optional channels step
      expect(find.text('Salon Bella · Kuaför · Antalya'), findsOneWidget);
      expect(find.text('Haftada 5 gün açık'), findsOneWidget);
      expect(find.text('1 hizmet, 1 mekan'), findsOneWidget);

      await tapText(tester, 'Kurulumu tamamla');
      expect(fixture.saved.last.$1, 'complete');
      expect(fixture.saved.last.$2, {'confirmed': true});
      expect(find.text('Kurumunuz hazır! 🎉'), findsOneWidget);
      expect(find.text('Online randevuyu açın'), findsOneWidget);
      expect(find.byType(Stepper), findsNothing);
    },
  );

  testWidgets('quick list opens the sector template in the preview', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = LateStageFixture();
    fixture.state['progress']['completedSteps'] = <String>['profile', 'hours'];
    await tester.pumpWidget(
      MaterialApp(
        home: OrgSetupWizard(
          orgId: 'o',
          service: fixture,
          // Offline catalog: the built-in copy is used.
          catalog: ServiceCatalogService(token: () async => null),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tapText(tester, 'Hizmet listemi hızlıca oluştur');
    expect(find.byType(PriceImportPage), findsOneWidget);
    expect(
      find.textContaining('"Kuaför" için olası tüm hizmetleri'),
      findsOneWidget,
    );
    // The first category opens; the rest start collapsed.
    expect(find.text('Saç kesimi ve şekillendirme'), findsOneWidget);
    expect(find.text('Seçili 0 hizmeti kaydet'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Saç boyama'), findsNothing);
    // "Saç kesimi" already exists, so it is flagged and stays unticked.
    expect(find.byTooltip('Zaten tanımlı'), findsOneWidget);
    // Duration comes from the catalog and can be changed in place.
    final fon = find.ancestor(
      of: find.widgetWithText(TextFormField, 'Fön (kısa saç)'),
      matching: find.byType(PriceTableRow),
    );
    expect(
      find.descendant(
        of: fon,
        matching: find.widgetWithText(TextFormField, '30'),
      ),
      findsOneWidget,
    );
    await tester.enterText(
      find.descendant(
        of: fon,
        matching: find.widgetWithText(TextFormField, 'Fiyat (TL)'),
      ),
      '250',
    );
    await tester.pumpAndSettle();
    expect(find.text('Seçili 1 hizmeti kaydet'), findsOneWidget);
  });
}
