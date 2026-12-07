import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kurum_takip/pages/account/hesabim_page.dart';
import 'package:kurum_takip/services/billing_service.dart';

Map<String, dynamic> _account({bool planActive = true, bool ai = false}) => {
  'ok': true,
  'orgId': 'org1',
  'plan': {
    'code': planActive ? 'standart' : null,
    'name': planActive ? 'Standart' : 'Mevcut kullanım',
    'endsAt': '2027-12-10T20:59:59.000Z',
    'active': planActive,
    'source': planActive ? 'subscription' : 'legacy',
  },
  'aiAddon': {'active': ai, 'endsAt': ai ? '2027-01-05T00:00:00.000Z' : null},
  'usage': {
    'period': '2026-11',
    'whatsappIncluded': ai ? 1000 : 0,
    'whatsappUsed': ai ? 250 : 0,
  },
  'credits': {'balance': 0},
  'billingProfile': null,
  'paymentsEnabled': true,
  'catalog': [
    {
      'code': 'mini_yearly',
      'kind': 'plan',
      'plan': 'mini',
      'name': 'Mini paket (1 yıl)',
      'price': 2388,
      'months': 12,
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
      'plan': null,
      'name': 'Mebs AI eklentisi (1 ay)',
      'price': 499,
      'months': 1,
    },
  ],
  'orders': [
    {
      'id': 'o1',
      'name': 'Standart paket (1 yıl)',
      'total': 5988,
      'status': 'paid',
      'paidAt': '2026-11-23T12:00:00.000Z',
    },
  ],
};

BillingService _service(http.Client client) => BillingService(
  client: client,
  baseUrl: 'https://api.test',
  token: () async => 'jwt',
);

void main() {
  testWidgets(
    'shows package, AI usage and blocks switching plans during an active term',
    (tester) async {
      final client = MockClient((r) async {
        expect(r.headers['Authorization'], 'Bearer jwt');
        return http.Response(
          jsonEncode(_account(ai: true)),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      await tester.binding.setSurfaceSize(const Size(900, 2400));
      await tester.pumpWidget(
        MaterialApp(
          home: HesabimPage(
            orgId: 'org1',
            service: _service(client),
            paymentResult: 'basarili',
            isWeb: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Ödemeniz alındı, paketiniz güncellendi.'),
        findsOneWidget,
      );
      expect(find.text('Standart'), findsOneWidget);
      expect(
        find.textContaining('WhatsApp servis yanıtı: 250 / 1000 · kalan 750'),
        findsOneWidget,
      );
      final mini = tester.widget<OutlinedButton>(
        find.widgetWithText(OutlinedButton, 'Mini paket (1 yıl) · 2.388 TL (aylık 199 TL)'),
      );
      final standart = tester.widget<OutlinedButton>(
        find.widgetWithText(
          OutlinedButton,
          'Standart paket (1 yıl) · 5.988 TL',
        ),
      );
      expect(mini.onPressed, isNull);
      expect(standart.onPressed, isNotNull);
      expect(find.textContaining('Ödendi'), findsOneWidget);
      await tester.binding.setSurfaceSize(null);
    },
  );

  testWidgets(
    'AI add-on cannot be bought without an active plan; mobile labels point to web',
    (tester) async {
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode(_account(planActive: false)),
          200,
          headers: {'content-type': 'application/json'},
        ),
      );
      await tester.binding.setSurfaceSize(const Size(900, 2400));
      await tester.pumpWidget(
        MaterialApp(
          home: HesabimPage(
            orgId: 'org1',
            service: _service(client),
            isWeb: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final ai = tester.widget<OutlinedButton>(
        find.widgetWithText(
          OutlinedButton,
          'Mebs AI eklentisi (1 ay) · 499 TL (web)',
        ),
      );
      expect(ai.onPressed, isNull);
      expect(
        find.text('Eklenti için aktif bir ana paket gerekir.'),
        findsOneWidget,
      );
      await tester.binding.setSurfaceSize(null);
    },
  );

  test(
    'checkout keeps the request id after an unreadable response and renews it for closed orders',
    () async {
      final ids = <String>[];
      var step = 0;
      final client = MockClient((r) async {
        final body = jsonDecode(r.body) as Map<String, dynamic>;
        ids.add(body['requestId'] as String);
        step++;
        if (step == 1) return http.Response('<html>gateway</html>', 502);
        if (step == 2) {
          return http.Response(
            jsonEncode({'ok': false, 'error': 'order_closed'}),
            409,
          );
        }
        return http.Response(
          jsonEncode({'ok': true, 'paymentPageUrl': 'https://pay.test/1'}),
          200,
        );
      });
      final service = _service(client);
      await expectLater(
        service.checkout('org1', 'mini_yearly'),
        throwsA(isA<BillingException>()),
      );
      expect(
        await service.checkout('org1', 'mini_yearly'),
        'https://pay.test/1',
      );
      expect(
        ids[0],
        ids[1],
        reason: 'retry after an unreadable response reuses the order',
      );
      expect(ids[2], isNot(ids[1]), reason: 'a closed order starts a new one');
    },
  );

  testWidgets(
    'purchase needs the terms checkbox and sends the acceptance to the server',
    (tester) async {
      Map<String, dynamic>? checkoutBody;
      final client = MockClient((r) async {
        final body = jsonDecode(r.body) as Map<String, dynamic>;
        if (r.url.path == '/billing/checkout') {
          checkoutBody = body;
          return http.Response(
            jsonEncode({'ok': false, 'error': 'payment_provider_error'}),
            502,
          );
        }
        return http.Response(
          jsonEncode({
            ..._account(),
            'paymentProvider': 'stripe',
            'billingProfile': {
              'type': 'bireysel',
              'name': 'Ayşe',
              'surname': 'Yılmaz',
              'email': 'a@example.com',
              'phone': '+905321112233',
              'address': 'Cad. 1',
              'city': 'İstanbul',
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      await tester.binding.setSurfaceSize(const Size(900, 2400));
      await tester.pumpWidget(
        MaterialApp(
          home: HesabimPage(
            orgId: 'org1',
            service: _service(client),
            paymentResult: 'iptal',
            isWeb: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Ödeme iptal edildi. Kartınızdan çekim yapılmadı.'),
        findsOneWidget,
      );
      expect(find.text('İptal ve iade'), findsOneWidget);
      await tester.tap(
        find.widgetWithText(
          OutlinedButton,
          'Standart paket (1 yıl) · 5.988 TL',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Mebs Tech OÜ'), findsOneWidget);
      FilledButton pay() => tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Ödemeye geç'),
      );
      expect(pay().onPressed, isNull);
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      expect(pay().onPressed, isNotNull);
      await tester.tap(find.widgetWithText(FilledButton, 'Ödemeye geç'));
      await tester.pumpAndSettle();
      expect(checkoutBody?['acceptTerms'], true);
      expect(checkoutBody?['itemCode'], 'standart_yearly');
      expect(find.textContaining('Ödeme sayfası açılamadı'), findsOneWidget);
      await tester.binding.setSurfaceSize(null);
    },
  );

  test('server error codes map to readable Turkish messages', () {
    expect(
      const BillingException('plan_required').toString(),
      contains('aktif bir ana paket'),
    );
    expect(
      const BillingException('billing_not_configured').toString(),
      contains('henüz etkin değil'),
    );
    expect(
      const BillingException('terms_required').toString(),
      contains('onaylayın'),
    );
  });
}
