import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kurum_takip/pages/onboarding/org_setup_wizard.dart';
import 'package:kurum_takip/services/onboarding_service.dart';
import 'package:kurum_takip/services/support_gateway_service.dart';
import 'package:kurum_takip/support/support_guide.dart';
import 'package:kurum_takip/widgets/support_chat.dart';

class WizardFixture extends OnboardingService {
  WizardFixture() : super(token: () async => 'fixture');
  final saved = <String>[];
  final Map<String, dynamic> state = {
    'ok': true,
    'orgId': 'o',
    'profile': {'kurumadi': 'Salon', 'kurumturu': '', 'il': '', 'ilce': ''},
    'progress': {
      'revision': 0,
      'completed': false,
      'completedSteps': <String>[],
    },
    'workingHours': <String, dynamic>{},
    'rooms': <dynamic>[],
    'services': <dynamic>[],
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
    saved.add(step);
    state['progress']['revision']++;
    (state['progress']['completedSteps'] as List).add(step);
    if (step == 'profile') state['profile'] = payload;
    if (step == 'hours') state['workingHours'] = payload['days'];
    return state;
  }
}

void main() {
  test(
    'guide search normalizes Turkish and never claims to change records',
    () {
      expect(searchSupport('calisma saatleri').first.id, 'hours');
      expect(searchSupport('personel yetki').first.id, 'team');
      expect(searchSupport('bilinmeyenozellik'), isEmpty);
      expect(supportArticles.first.text, contains('kaldığı yerden'));
    },
  );

  test(
    'setup timeout reuses operation id; HTTP uses Firebase token and scoped org',
    () async {
      final bodies = <Map<String, dynamic>>[];
      final service = OnboardingService(
        baseUrl: 'http://127.0.0.1:8080',
        token: () async => 'fixture-jwt',
        client: MockClient((request) async {
          expect(request.headers['Authorization'], 'Bearer fixture-jwt');
          bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
          if (bodies.length == 1) throw TimeoutException('fixture');
          return http.Response('{"ok":true}', 200);
        }),
      );
      Future<void> save() async {
        await service.save(
          orgId: 'org1',
          revision: 0,
          step: 'profile',
          payload: {'kurumadi': 'Salon'},
        );
      }

      await expectLater(save(), throwsA(isA<TimeoutException>()));
      await save();
      expect(bodies[0]['requestId'], bodies[1]['requestId']);
      expect(bodies[0]['orgId'], 'org1');
      service.dispose();
    },
  );

  test(
    'support opens a tenant session, sends fresh tokens and keeps only safe actions',
    () async {
      var jwt = 'h.first.s';
      final requests = <http.Request>[];
      final service = SupportGatewayService(
        orgId: 'org1',
        baseUrl: 'http://localhost:8080',
        token: () async => jwt,
        client: MockClient((r) async {
          requests.add(r);
          final body = jsonDecode(r.body) as Map<String, dynamic>;
          expect(r.headers['X-Firebase-Token'], jwt);
          if (r.url.path == '/v1/support/sessions') {
            expect(body, {'tenantId': 'org1', 'appId': 'mebs-kurum-takip'});
            return http.Response(
              jsonEncode({
                'sessionId': 'a' * 64,
                'sessionToken': 'b' * 64,
                'mode': 'openai',
                'expiresAt': DateTime.now().millisecondsSinceEpoch + 60000,
              }),
              201,
            );
          }
          expect(r.url.path, '/v1/support/messages');
          expect(r.headers['Authorization'], 'Bearer ${'b' * 64}');
          expect(body['sessionId'], 'a' * 64);
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'message': {
                  'role': 'assistant',
                  'text': 'Yarın 3 randevu var.',
                },
                'cached': false,
                'actions': [
                  {
                    'type': 'open_screen',
                    'screen': 'saatler',
                    'label': 'Saatler',
                  },
                  {'type': 'open_screen', 'screen': '../x', 'label': 'Bad'},
                  {
                    'type': 'open_screen',
                    'screen': 'danisan_profili',
                    'label': 'Profil',
                    'danisanId': 'd1',
                  },
                ],
              }),
            ),
            200,
          );
        }),
      );
      final reply = await service.send('Yarın kimler var?');
      expect(reply.text, 'Yarın 3 randevu var.');
      expect(reply.simulated, isFalse);
      expect(reply.actions.map((a) => a.screen), [
        'saatler',
        'danisan_profili',
      ]);
      expect(reply.actions.last.danisanId, 'd1');
      jwt = 'h.refreshed.s';
      await service.send('Personel ekleme');
      expect(requests.length, 3);
      expect(requests.where((r) => r.url.path.endsWith('sessions')).length, 1);
      service.dispose();
    },
  );

  test(
    'platform admin model choice opens a new session with that model',
    () async {
      final sessions = <Map<String, dynamic>>[];
      final service = SupportGatewayService(
        orgId: 'org1',
        baseUrl: 'http://localhost:8080',
        token: () async => 'h.t.s',
        client: MockClient((r) async {
          final body = jsonDecode(r.body) as Map<String, dynamic>;
          if (r.url.path.endsWith('sessions')) {
            sessions.add(body);
            return http.Response(
              jsonEncode({
                'sessionId': '${sessions.length}' * 64,
                'sessionToken': 'e' * 64,
                'mode': 'openai',
                'model': body['modelId'] ?? 'openai-sales',
                'expiresAt': DateTime.now().millisecondsSinceEpoch + 60000,
                'models': [
                  {'id': 'openai-sales', 'label': 'gpt-5-mini'},
                  {
                    'id': 'claude-claude-haiku-5-5',
                    'label': 'claude-haiku-5-5',
                  },
                  {'id': '../bad', 'label': 'x'},
                ],
              }),
              201,
            );
          }
          return http.Response(
            jsonEncode({
              'message': {'role': 'assistant', 'text': 'ok'},
              'cached': false,
              'actions': [],
              'model': 'claude-claude-haiku-5-5',
              'durationMs': 2300,
            }),
            200,
          );
        }),
      );
      final models = await service.loadModels();
      expect(models.map((m) => m.id), [
        'openai-sales',
        'claude-claude-haiku-5-5',
      ]);
      expect(service.activeModel, 'openai-sales');
      service.selectModel('claude-claude-haiku-5-5');
      final reply = await service.send('Merhaba');
      expect(sessions.length, 2);
      expect(sessions.last['modelId'], 'claude-claude-haiku-5-5');
      expect(reply.model, 'claude-claude-haiku-5-5');
      expect(reply.duration, const Duration(milliseconds: 2300));
      service.dispose();
    },
  );

  test(
    'expired platform session is replaced once; limits become readable errors',
    () async {
      var messages = 0;
      final service = SupportGatewayService(
        orgId: 'org1',
        baseUrl: 'http://localhost:8080',
        token: () async => 'h.t.s',
        client: MockClient((r) async {
          if (r.url.path.endsWith('sessions')) {
            return http.Response(
              jsonEncode({
                'sessionId': 'c' * 64,
                'sessionToken': 'd' * 64,
                'mode': 'mock',
                'expiresAt': DateTime.now().millisecondsSinceEpoch + 60000,
              }),
              201,
            );
          }
          messages++;
          if (messages == 1) {
            return http.Response('{"error":{"code":"session_closed"}}', 401);
          }
          if (messages == 2) {
            return http.Response(
              '{"message":{"role":"assistant","text":"Tamam"},"cached":false,"actions":[]}',
              200,
            );
          }
          return http.Response('{"error":{"code":"tenant_daily_limit"}}', 429);
        }),
      );
      final reply = await service.send('Merhaba');
      expect(reply.text, 'Tamam');
      expect(reply.simulated, isTrue);
      await expectLater(
        service.send('Tekrar'),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('kullanım sınırı'),
          ),
        ),
      );
      service.dispose();
    },
  );

  testWidgets(
    'wizard validates only current step, saves profile and hours, then resumes resources',
    (tester) async {
      final fixture = WizardFixture();
      await tester.pumpWidget(
        MaterialApp(
          home: OrgSetupWizard(orgId: 'o', service: fixture),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Kurum kurulum sihirbazı'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'İşletme türü'),
        'Güzellik salonu',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Şehir'),
        'Antalya',
      );
      // Service group and client term are required before saving.
      await tester.ensureVisible(find.text('Kaydet ve devam et').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kaydet ve devam et').first);
      await tester.pumpAndSettle();
      expect(fixture.saved, isEmpty);
      expect(find.textContaining('Hizmet verdiğiniz grubu'), findsOneWidget);
      await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Erkek'));
      await tester.tap(find.widgetWithText(ChoiceChip, 'Erkek'));
      await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Müşteri'));
      await tester.tap(find.widgetWithText(ChoiceChip, 'Müşteri'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Kaydet ve devam et').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kaydet ve devam et').first);
      await tester.pumpAndSettle();
      expect(fixture.saved, ['profile']);
      expect(fixture.state['profile']['hizmetGrubu'], 'erkek');
      expect(fixture.state['profile']['danisanTerimi'], 'musteri');
      expect(find.text('Pazartesi'), findsOneWidget);
      await tester.ensureVisible(find.text('Kaydet ve devam et').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kaydet ve devam et').first);
      await tester.pumpAndSettle();
      expect(fixture.saved, ['profile', 'hours']);
      expect(find.widgetWithText(TextFormField, 'Hizmet adı'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        MaterialApp(
          home: OrgSetupWizard(orgId: 'o', service: fixture),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextFormField, 'Hizmet adı'), findsOneWidget);
      fixture.dispose();
    },
  );

  testWidgets('support button opens a chat that answers from the guide', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(appBar: AppBar(actions: const [SupportChatButton()])),
      ),
    );
    await tester.tap(find.byTooltip('Destek asistanı'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Mebs destek asistanıyım'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'online randevu görünmüyor');
    await tester.tap(find.byTooltip('Gönder'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Online randevu görünmüyor'), findsWidgets);
    expect(find.text('Kullanım rehberi'), findsWidgets);
    // Settings shortcuts are offered only to managers.
    expect(find.text('İlgili ekranı aç'), findsNothing);
    await tester.tap(find.byTooltip('Kapat'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Mebs destek asistanıyım'), findsNothing);
  });
}
