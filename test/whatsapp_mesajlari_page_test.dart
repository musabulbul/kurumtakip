import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kurum_takip/pages/whatsapp_mesajlari_page.dart';
import 'package:kurum_takip/services/whatsapp_inbox_service.dart';

class _FakeSource implements WhatsAppInboxSource {
  _FakeSource(this.list, this.thread);

  List<WhatsAppConversation> list;
  final List<WhatsAppMessage> thread;
  bool ai = true;
  final sent = <String>[];
  final actions = <String>[];
  final _conversations =
      StreamController<List<WhatsAppConversation>>.broadcast();

  void push(List<WhatsAppConversation> next) {
    list = next;
    _conversations.add(next);
  }

  @override
  Stream<List<WhatsAppConversation>> conversations(String orgId) async* {
    yield list;
    yield* _conversations.stream;
  }

  @override
  Stream<List<WhatsAppMessage>> messages(String orgId, String waId) =>
      Stream.value(thread);

  @override
  Stream<bool> aiEnabled(String orgId) => Stream.value(ai);

  @override
  Future<void> setAiEnabled(String orgId, bool enabled) async => ai = enabled;

  @override
  Future<void> send(String orgId, String waId, String text) async =>
      sent.add('$waId:$text');

  @override
  Future<void> action(String orgId, String waId, String action) async =>
      actions.add('$waId:$action');
}

void main() {
  final now = DateTime.now();
  final waiting = WhatsAppConversation(
    waId: '905321234567',
    name: 'Ayşe',
    customerId: 'c1',
    customerName: 'Ayşe Yılmaz',
    lastMessageAt: now,
    lastMessageText: 'Paket ücretimi iade almak istiyorum',
    lastInboundAt: now,
    unread: 2,
    aiPausedUntil: now.add(const Duration(hours: 12)),
    handoffReason: 'İade talebi',
  );
  final old = WhatsAppConversation(
    waId: '905551112233',
    name: 'Mehmet',
    lastMessageAt: now.subtract(const Duration(days: 2)),
    lastMessageText: 'Teşekkürler',
    lastDirection: 'out',
    lastInboundAt: now.subtract(const Duration(days: 2)),
  );
  final thread = [
    WhatsAppMessage(
      id: 'm1',
      direction: 'out',
      from: 'system',
      text: 'Randevunuzu hatırlatırız',
      at: now,
    ),
    WhatsAppMessage(
      id: 'm2',
      direction: 'in',
      from: 'customer',
      text: 'Paket ücretimi iade almak istiyorum',
      at: now,
    ),
    WhatsAppMessage(
      id: 'm3',
      direction: 'out',
      from: 'ai',
      text: 'Mesajınızı ilettim.',
      at: now,
      status: 'read',
    ),
  ];

  Future<_FakeSource> open(WidgetTester tester, {bool manager = true}) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final source = _FakeSource([waiting, old], thread);
    await tester.pumpWidget(
      MaterialApp(
        home: WhatsAppMesajlariPage(
          orgId: 'o1',
          canToggleAi: manager,
          source: source,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return source;
  }

  testWidgets(
    'lists conversations with unread counts and the hand-off reason',
    (tester) async {
      final source = await open(tester);
      expect(find.text('Ayşe Yılmaz'), findsOneWidget);
      expect(find.text('Mehmet'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(find.text('Personel bekleniyor: İade talebi'), findsOneWidget);
      expect(find.text('Siz: Teşekkürler'), findsOneWidget);

      await tester.tap(find.text('Personel bekleyen'));
      await tester.pumpAndSettle();
      expect(find.text('Mehmet'), findsNothing);

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(source.ai, isFalse);
    },
  );

  testWidgets('only managers switch AI replies', (tester) async {
    final source = await open(tester, manager: false);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(source.ai, isTrue);
  });

  testWidgets(
    'opening a conversation marks it read; staff can reply and resume the AI',
    (tester) async {
      final source = await open(tester);
      await tester.tap(find.text('Ayşe Yılmaz'));
      await tester.pumpAndSettle();

      expect(source.actions, ['905321234567:read']);
      expect(find.text('Otomatik mesaj'), findsOneWidget);
      expect(find.text('AI'), findsOneWidget);
      expect(
        find.textContaining('Personel bekleniyor: İade talebi'),
        findsOneWidget,
      );

      await tester.enterText(
        find.byType(TextField),
        'Merhaba, ben Ece. İadenizle ilgileniyorum.',
      );
      await tester.tap(find.byTooltip('Gönder'));
      await tester.pumpAndSettle();
      expect(source.sent, [
        '905321234567:Merhaba, ben Ece. İadenizle ilgileniyorum.',
      ]);

      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('AI yanıtlamaya devam etsin'));
      await tester.pumpAndSettle();
      expect(source.actions.last, '905321234567:resume_ai');
    },
  );

  testWidgets('after 24 hours staff cannot write until the customer does', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('Mehmet'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(find.textContaining('24 saat geçti'), findsOneWidget);
  });
}
