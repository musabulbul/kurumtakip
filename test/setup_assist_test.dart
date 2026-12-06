import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kurum_takip/pages/onboarding/org_setup_wizard.dart';
import 'package:kurum_takip/pages/onboarding/price_import_page.dart';
import 'package:kurum_takip/pages/onboarding/price_import_rows.dart';
import 'package:kurum_takip/services/onboarding_service.dart';
import 'package:kurum_takip/services/price_import_service.dart';
import 'package:kurum_takip/services/setup_assist_service.dart';
import 'package:kurum_takip/utils/price_list_parser.dart';

import 'onboarding_support_test.dart' show WizardFixture;

const described = {
  'profile': {
    'kurumadi': 'Salon Bella',
    'kurumturu': 'Kuaför',
    'il': 'Antalya',
    'ilce': 'Muratpaşa',
    'hizmetGrubu': 'karma',
    'danisanTerimi': 'musteri',
  },
  'hours': [
    {'day': 1, 'isOpen': true, 'start': '09:00', 'end': '19:00'},
    {'day': 7, 'isOpen': false, 'start': null, 'end': null},
  ],
  'rooms': ['Koltuk 1', 'Koltuk 2', 'Koltuk 3'],
  'services': [
    {
      'name': 'Saç kesimi',
      'price': 400,
      'durationMinutes': 45,
      'category': null,
    },
  ],
};

SetupAssistService assistReplying(
  Object body, {
  int status = 200,
  List<Map<String, dynamic>>? sent,
}) => SetupAssistService(
  orgId: 'org1',
  baseUrl: 'https://ai.example',
  token: () async => 'jwt',
  client: MockClient((req) async {
    sent?.add({
      'url': req.url.toString(),
      'token': req.headers['X-Firebase-Token'],
      'body': jsonDecode(req.body),
    });
    return http.Response.bytes(utf8.encode(jsonEncode(body)), status);
  }),
);

class ServicesFixture extends OnboardingService {
  ServicesFixture() : super(token: () async => 'fixture');
  final payloads = <Map<String, dynamic>>[];
  @override
  Future<Map<String, dynamic>> save({
    required String orgId,
    required int revision,
    required String step,
    required Map<String, dynamic> payload,
  }) async {
    payloads.add(payload);
    return {'ok': true};
  }
}

void main() {
  test('describe and suggestions go to the platform with the tenant', () async {
    final sent = <Map<String, dynamic>>[];
    final s = await assistReplying(
      described,
      sent: sent,
    ).describe('  Kuaförüz… ');
    expect(sent.single['url'], 'https://ai.example/v1/support/setup-assist');
    expect(sent.single['token'], 'jwt');
    expect(sent.single['body'], {
      'tenantId': 'org1',
      'kind': 'describe',
      'text': 'Kuaförüz…',
    });
    expect(s.profile['kurumadi'], 'Salon Bella');
    expect(s.hours['1'], {
      'isOpen': true,
      'windows': [
        {'start': '09:00', 'end': '19:00'},
      ],
    });
    expect(s.hours['7']!['isOpen'], isFalse);
    expect(s.rooms, hasLength(3));
    expect(s.services.single.price, 400);

    final rows = await assistReplying({
      'services': [
        {'name': 'Pati bakımı', 'durationMinutes': 60, 'category': 'Bakım'},
      ],
    }).suggestServices('Pet kuaförü');
    expect(rows.single.selected, isFalse);
    expect(rows.single.category, 'Bakım');
  });

  test('assistant errors become friendly codes', () async {
    Future<String> code(Object body, int status) async {
      try {
        await assistReplying(
          body,
          status: status,
        ).describe('Bir kuaförüz biz.');
      } on PriceImportException catch (e) {
        return e.code;
      }
      return 'none';
    }

    expect(
      await code({
        'error': {'code': 'setup_assist_daily_limit'},
      }, 429),
      'setup_assist_daily_limit',
    );
    expect(
      await code({
        'error': {'code': 'setup_assist_forbidden'},
      }, 403),
      'setup_assist_forbidden',
    );
    expect(
      await code({
        'error': {'code': 'ai_incomplete'},
      }, 502),
      'assist_failed',
    );
    expect(
      await code({
        'profile': null,
        'hours': [],
        'rooms': [],
        'services': [],
      }, 200),
      'nothing_understood',
    );
    expect(
      const PriceImportException('assist_failed').toString(),
      contains('Yapay zekâ'),
    );
  });

  testWidgets('describing the business fills the wizard for review', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = WizardFixture();
    await tester.pumpWidget(
      MaterialApp(
        home: OrgSetupWizard(
          orgId: 'o',
          service: fixture,
          assist: assistReplying(described),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('İşletmenizi anlatın, formu biz dolduralım'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField).last,
      'Antalya\'da karma bir kuaförüz, 3 koltuk.',
    );
    await tester.tap(find.text('Devam et'));
    await tester.pumpAndSettle();
    expect(
      find.text('Şunları anladım. Formu bunlarla dolduralım mı?'),
      findsOneWidget,
    );
    expect(find.text('Mekanlar: Koltuk 1, Koltuk 2, Koltuk 3'), findsOneWidget);
    await tester.tap(find.text('Formu doldur'));
    await tester.pumpAndSettle();
    expect(fixture.saved, isEmpty); // nothing is saved without the manager
    expect(find.widgetWithText(TextFormField, 'Salon Bella'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Muratpaşa'), findsOneWidget);

    await tester.ensureVisible(find.text('Kaydet ve devam et'));
    await tester.tap(find.text('Kaydet ve devam et'));
    await tester.pumpAndSettle();
    expect(fixture.saved, ['profile']);
    expect(fixture.state['profile']['hizmetGrubu'], 'karma');
    expect(fixture.state['profile']['danisanTerimi'], 'musteri');
    // Hours step shows the described Monday and closed Sunday.
    expect(find.text('19:00'), findsOneWidget);
    fixture.dispose();
  });

  testWidgets('"Yardım al" asks the assistant about the current step', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = WizardFixture();
    await tester.pumpWidget(
      MaterialApp(
        home: OrgSetupWizard(
          orgId: 'o',
          service: fixture,
          assist: assistReplying(described),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yardım al'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('işletme bilgileri adımındayım'),
      findsOneWidget,
    );
    fixture.dispose();
  });

  testWidgets('AI suggestions and several rooms in the preview', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final sent = <Map<String, dynamic>>[];
    final onboarding = ServicesFixture();
    await tester.pumpWidget(
      MaterialApp(
        home: PriceImportPage(
          orgId: 'org1',
          revision: 1,
          onboarding: onboarding,
          businessType: 'Pet kuaförü',
          suggestedRooms: const ['Masa 1', 'Masa 2'],
          importer: PriceImportService(orgId: 'org1', token: () async => 't'),
          setupAssist: assistReplying({
            'services': [
              {'name': 'Banyo', 'durationMinutes': 45, 'category': 'Bakım'},
              {'name': 'Tıraş', 'durationMinutes': 60, 'category': 'Bakım'},
            ],
          }, sent: sent),
        ),
      ),
    );
    // With nothing to review yet, the ready-made lists open by themselves.
    await tester.pumpAndSettle();
    expect(find.text('Tırnak stüdyosu'), findsOneWidget);
    await tester.tap(find.text('Yapay zekâ ile öner…'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Pet kuaförü'), findsOneWidget);
    await tester.tap(find.text('Öner'));
    await tester.pumpAndSettle();
    expect(sent.single['body']['businessType'], 'Pet kuaförü');
    expect(find.text('0 / 2 seçili'), findsOneWidget);
    // Described rooms become table columns; no room word matches the
    // services, so both rooms are ticked by default.
    expect(find.widgetWithText(InputChip, 'Masa 1'), findsOneWidget);
    expect(find.widgetWithText(InputChip, 'Masa 2'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Mekan ekle'),
      'Masa 3',
    );
    await tester.tap(find.byTooltip('Mekanı ekle'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(InputChip, 'Masa 3'), findsOneWidget);

    // Typing a price ticks the row.
    final banyo = find.ancestor(
      of: find.widgetWithText(TextFormField, 'Banyo'),
      matching: find.byType(PriceTableRow),
    );
    await tester.enterText(
      find.descendant(
        of: banyo,
        matching: find.widgetWithText(TextFormField, 'Fiyat (TL)'),
      ),
      '300',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Seçili 1 hizmeti kaydet'));
    await tester.pumpAndSettle();
    expect(onboarding.payloads.single['items'], [
      {
        'name': 'Banyo',
        'rooms': ['Masa 1', 'Masa 2'],
        'price': 300.0,
        'durationMinutes': 45,
        'category': 'Bakım',
      },
    ]);
  });
}
