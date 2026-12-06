import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kurum_takip/core/theme/admin_theme.dart';
import 'package:kurum_takip/pages/account/hesabim_page.dart';
import 'package:kurum_takip/pages/onboarding/org_setup_wizard.dart';
import 'package:kurum_takip/pages/settings/kanallar_page.dart';
import 'package:kurum_takip/services/billing_service.dart';
import 'package:kurum_takip/services/onboarding_service.dart';

const _json = {'content-type': 'application/json'};

final _account = {
  'ok': true,
  'plan': {
    'code': 'standart',
    'name': 'Standart',
    'endsAt': '2027-12-10T20:59:59.000Z',
    'active': true,
  },
  'aiAddon': {'active': true, 'endsAt': '2027-01-05T00:00:00.000Z'},
  'usage': {'period': '2026-11', 'whatsappIncluded': 1000, 'whatsappUsed': 12},
  'credits': {'balance': 0},
  'billingProfile': {
    'type': 'kurumsal',
    'companyTitle': 'Çok Uzun Ünvanlı Güzellik ve Sağlık Hizmetleri Ltd. Şti.',
    'taxNumber': '1234567890',
    'name': 'Ayşe',
    'surname': 'Yılmaz',
    'email': 'muhasebe.departmani@uzun-alan-adi-ornegi.com.tr',
    'phone': '+905321112233',
    'address': 'Atatürk Cad. No: 1 Daire: 5',
    'city': 'İstanbul',
  },
  'channels': {
    'whatsapp': {'status': 'requested', 'phone': '+905321112233'},
    'instagram': {'status': 'none', 'username': ''},
  },
  'paymentsEnabled': true,
  'catalog': [
    {
      'code': 'mini_yearly',
      'kind': 'plan',
      'plan': 'mini',
      'name': 'Mini paket (1 yıl)',
      'price': 2388,
    },
    {
      'code': 'standart_yearly',
      'kind': 'plan',
      'plan': 'standart',
      'name': 'Standart paket (1 yıl)',
      'price': 5988,
    },
    {
      'code': 'ai_monthly',
      'kind': 'ai',
      'name': 'Mebs AI eklentisi (1 ay)',
      'price': 399,
    },
  ],
  'orders': [
    {
      'id': 'o1',
      'name': 'Standart paket (1 yıl)',
      'total': 5988,
      'status': 'needs_review',
      'createdAt': '2026-11-23T12:00:00.000Z',
    },
  ],
};

final _setup = {
  'ok': true,
  'orgId': 'org1',
  'progress': {
    'revision': 2,
    'completed': false,
    'completedSteps': ['profile'],
  },
  'profile': {
    'kurumadi': 'Salon',
    'kurumturu': 'Güzellik',
    'il': 'İstanbul',
    'ilce': '',
  },
  'workingHours': {},
  'bookingEnabled': false,
  'rooms': [],
  'services': [],
  'staffCount': 1,
};

Future<void> _pumpNarrow(
  WidgetTester tester,
  Widget home,
  double scale, {
  Brightness brightness = Brightness.light,
}) async {
  tester.view.physicalSize = const Size(320, 568);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAdminTheme(brightness: brightness),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: home,
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final scale in [1.0, 1.6]) {
    final brightness = scale > 1 ? Brightness.dark : Brightness.light;
    testWidgets('account page fits 320px at text scale $scale', (tester) async {
      final service = BillingService(
        baseUrl: 'https://api.test',
        token: () async => 'jwt',
        client: MockClient(
          (_) async => http.Response(jsonEncode(_account), 200, headers: _json),
        ),
      );
      await _pumpNarrow(
        tester,
        HesabimPage(
          orgId: 'org1',
          service: service,
          paymentResult: 'inceleme',
          isWeb: true,
        ),
        scale,
        brightness: brightness,
      );
      expect(tester.takeException(), isNull);
      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, -3000),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('İnceleniyor'), findsOneWidget);
    });

    testWidgets('setup wizard hours step fits 320px at text scale $scale', (
      tester,
    ) async {
      final service = OnboardingService(
        baseUrl: 'https://api.test',
        token: () async => 'jwt',
        client: MockClient(
          (_) async => http.Response(jsonEncode(_setup), 200, headers: _json),
        ),
      );
      await _pumpNarrow(
        tester,
        OrgSetupWizard(orgId: 'org1', service: service),
        scale,
        brightness: brightness,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Çalışma saatleri'), findsWidgets);
    });

    testWidgets('channels page fits 320px at text scale $scale', (
      tester,
    ) async {
      final service = BillingService(
        baseUrl: 'https://api.test',
        token: () async => 'jwt',
        client: MockClient(
          (_) async => http.Response(jsonEncode(_account), 200, headers: _json),
        ),
      );
      await _pumpNarrow(
        tester,
        KanallarPage(orgId: 'org1', service: service),
        scale,
        brightness: brightness,
      );
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Talep alındı'), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, -3000));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
