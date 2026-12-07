import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kurum_takip/pages/settings/whatsapp_connect_card.dart';
import 'package:kurum_takip/services/whatsapp_connect_service.dart';

class _FakeApi implements WhatsAppConnectApi {
  _FakeApi(this.current);

  WhatsAppConnectStatus current;
  final started = <bool>[];
  int disconnects = 0;

  @override
  Future<WhatsAppConnectStatus> status(String orgId) async => current;

  @override
  Future<Uri> start(String orgId, {required bool coexistence}) async {
    started.add(coexistence);
    return Uri.parse(
      'https://kurumtakip-admin.web.app/whatsapp-baglan.html#t=abc',
    );
  }

  @override
  Future<void> disconnect(String orgId) async {
    disconnects++;
    current = const WhatsAppConnectStatus(
      signupAvailable: true,
      aiActive: true,
      status: 'none',
    );
  }
}

void main() {
  final opened = <Uri>[];

  Future<_FakeApi> pump(
    WidgetTester tester,
    WhatsAppConnectStatus status,
  ) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    opened.clear();
    final api = _FakeApi(status);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WhatsAppConnectCard(
              orgId: 'o1',
              api: api,
              openUrl: (uri) async {
                opened.add(uri);
                return true;
              },
              fallback: const Text('Bağlantı talebi gönder'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return api;
  }

  testWidgets('without self-service the request form stays', (tester) async {
    await pump(
      tester,
      const WhatsAppConnectStatus(
        signupAvailable: false,
        aiActive: true,
        status: 'none',
      ),
    );
    expect(find.text('Bağlantı talebi gönder'), findsOneWidget);
    expect(find.text('WhatsApp\'ı bağla'), findsNothing);
  });

  testWidgets(
    'the manager opens Meta signup, keeping the number in the WhatsApp Business app',
    (tester) async {
      final api = await pump(
        tester,
        const WhatsAppConnectStatus(
          signupAvailable: true,
          aiActive: true,
          status: 'none',
        ),
      );
      await tester.tap(
        find.text('Telefonumdaki WhatsApp Business uygulamasında'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('WhatsApp\'ı bağla'));
      await tester.pumpAndSettle();
      expect(api.started, [true]);
      expect(opened.single.toString(), contains('whatsapp-baglan.html'));
      expect(find.textContaining('kurulumu tamamlayın'), findsOneWidget);

      api.current = const WhatsAppConnectStatus(
        signupAvailable: true,
        aiActive: true,
        status: 'connected',
        phone: '+90 532 123 45 67',
      );
      await tester.tap(find.text('Durumu yenile'));
      await tester.pumpAndSettle();
      expect(find.textContaining('+90 532 123 45 67'), findsOneWidget);
    },
  );

  testWidgets('without the AI add-on the button is disabled', (tester) async {
    await pump(
      tester,
      const WhatsAppConnectStatus(
        signupAvailable: true,
        aiActive: false,
        status: 'none',
      ),
    );
    final button = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('WhatsApp\'ı bağla'),
        matching: find.byWidgetPredicate((w) => w is FilledButton),
      ),
    );
    expect(button.onPressed, isNull);
    expect(find.textContaining('Mebs AI eklentisinin aktif'), findsOneWidget);
  });

  testWidgets(
    'connected: display name review, templates, payment warning and disconnect',
    (tester) async {
      final api = await pump(
        tester,
        const WhatsAppConnectStatus(
          signupAvailable: true,
          aiActive: true,
          status: 'connected',
          phone: '+90 532 123 45 67',
          verifiedName: 'Mebs Güzellik',
          nameStatus: 'PENDING_REVIEW',
          paymentIssue: true,
          templatesApproved: 5,
          templatesPending: 3,
          templatesRejected: 0,
          templatesTotal: 8,
        ),
      );
      expect(
        find.text('Bağlı • +90 532 123 45 67 • Mebs Güzellik'),
        findsOneWidget,
      );
      expect(
        find.textContaining('göreceği ad Meta tarafından inceleniyor'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Meta onayında: 5/8 onaylandı'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Meta hesabınızda ödeme yöntemi yok'),
        findsOneWidget,
      );

      await tester.tap(find.text('Meta\'da ödeme yöntemi'));
      await tester.pumpAndSettle();
      expect(opened.single, metaBillingUrl);

      await tester.tap(find.text('Bağlantıyı kaldır'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Bağlantıyı kaldır'));
      await tester.pumpAndSettle();
      expect(api.disconnects, 1);
      expect(find.text('WhatsApp\'ı bağla'), findsOneWidget);
    },
  );

  testWidgets(
    'the button waits for the number choice; a normal WhatsApp number needs consent',
    (tester) async {
      FilledButton connectButton() => tester.widget<FilledButton>(
        find.ancestor(
          of: find.text('WhatsApp\'ı bağla'),
          matching: find.byWidgetPredicate((w) => w is FilledButton),
        ),
      );
      final api = await pump(
        tester,
        const WhatsAppConnectStatus(
          signupAvailable: true,
          aiActive: true,
          status: 'none',
        ),
      );
      expect(find.text('Başlamadan önce hazırlayın'), findsOneWidget);
      expect(connectButton().onPressed, isNull, reason: 'no choice yet');

      await tester.tap(
        find.text('Telefonumdaki normal WhatsApp uygulamasında'),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Hesabımı sil'), findsOneWidget);
      expect(connectButton().onPressed, isNull, reason: 'needs consent');
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      expect(connectButton().onPressed, isNotNull);

      await tester.tap(find.text('Hiçbir yerde kullanılmıyor (yeni numara)'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Hesabımı sil'), findsNothing);
      await tester.tap(find.text('WhatsApp\'ı bağla'));
      await tester.pumpAndSettle();
      expect(
        api.started,
        [false],
        reason: 'only a WhatsApp Business app number keeps the phone app',
      );
    },
  );

  testWidgets('a failed setup is explained and can be retried', (tester) async {
    await pump(
      tester,
      const WhatsAppConnectStatus(
        signupAvailable: true,
        aiActive: true,
        status: 'requested',
        setupError: 'PIN hatalı',
      ),
    );
    expect(find.textContaining('tamamlanamadı: PIN hatalı'), findsOneWidget);
    expect(find.text('WhatsApp\'ı bağla'), findsOneWidget);
  });

  testWidgets('fits 320px with large text in every state', (tester) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final status in const [
      WhatsAppConnectStatus(
        signupAvailable: true,
        aiActive: false,
        status: 'requested',
        setupError: 'PIN hatalı',
      ),
      WhatsAppConnectStatus(
        signupAvailable: true,
        aiActive: true,
        status: 'connected',
        phone: '+90 532 123 45 67',
        verifiedName: 'Mebs Güzellik Merkezi',
        nameStatus: 'DECLINED',
        paymentIssue: true,
        templatesApproved: 5,
        templatesPending: 2,
        templatesRejected: 1,
        templatesTotal: 8,
      ),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 900),
              textScaler: TextScaler.linear(1.6),
            ),
            child: Scaffold(
              body: SingleChildScrollView(
                child: WhatsAppConnectCard(
                  orgId: 'o1',
                  api: _FakeApi(status),
                  openUrl: (_) async => true,
                  fallback: const SizedBox(),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });
}
