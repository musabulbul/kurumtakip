import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kurum_takip/pages/kanal_talepleri_page.dart';
import 'package:kurum_takip/services/channel_admin_service.dart';

class _FakeService extends ChannelAdminService {
  _FakeService(this.items) : super(baseUrl: 'http://localhost');

  List<ChannelRequest> items;
  final updates = <Map<String, dynamic>>[];

  @override
  Future<List<ChannelRequest>> list() async => items;

  @override
  Future<void> update({
    required String orgId,
    required String channel,
    required String status,
    String? phone,
    String? username,
    String? phoneNumberId,
    String? wabaId,
    String? accessToken,
    String? appSecret,
  }) async {
    updates.add({
      'orgId': orgId,
      'channel': channel,
      'status': status,
      'phoneNumberId': phoneNumberId,
      'accessToken': accessToken,
    });
  }
}

ChannelRequest _request({bool aiActive = true}) => ChannelRequest(
  orgId: 'org1',
  orgName: 'Güzellik Merkezi',
  aiActive: aiActive,
  whatsapp: ChannelState(
    status: 'requested',
    label: '05321234567',
    requestedAt: DateTime(2026, 12, 1, 10),
  ),
  instagram: const ChannelState(status: 'none'),
  phoneNumberId: '',
  wabaId: '',
  hasToken: false,
  ownToken: false,
);

void main() {
  testWidgets('shows the empty state when nothing is requested', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: KanalTalepleriPage(service: _FakeService([]))),
    );
    await tester.pumpAndSettle();
    expect(find.text('Talep yok'), findsOneWidget);
  });

  testWidgets('connects a requested WhatsApp number', (tester) async {
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = _FakeService([_request(aiActive: false)]);
    await tester.pumpWidget(
      MaterialApp(home: KanalTalepleriPage(service: service)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Güzellik Merkezi'), findsOneWidget);
    expect(find.text('Talep bekliyor'), findsOneWidget);
    expect(find.text('AI eklentisi yok'), findsOneWidget);

    await tester.tap(find.text('WhatsApp Business'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bağlı'));
    await tester.enterText(
      find.widgetWithText(TextField, 'Phone number ID'),
      '123456789',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Erişim anahtarı (access token)'),
      'EAAtoken',
    );
    await tester.tap(find.text('Kaydet'));
    await tester.pumpAndSettle();

    expect(service.updates, [
      {
        'orgId': 'org1',
        'channel': 'whatsapp',
        'status': 'connected',
        'phoneNumberId': '123456789',
        'accessToken': 'EAAtoken',
      },
    ]);
    expect(find.text('Kaydedildi.'), findsOneWidget);
  });
}
