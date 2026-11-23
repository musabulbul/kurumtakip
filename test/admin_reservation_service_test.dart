import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:kurum_takip/services/admin_reservation_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'materials-only update sends target identity rather than the whole operation list',
    () async {
      final service = AdminReservationService(
        baseUrl: 'https://example.test',
        tokenProvider: () async => 'token',
        client: MockClient((request) async {
          expect(request.url.path, '/admin/reservations/materials');
          final body = jsonDecode(request.body) as Map;
          expect(body['reservationId'], 'r');
          expect(body['payload'], {
            'opIndex': 0,
            'operationId': 's',
            'paketId': 'p',
            'malzemeler': [
              {'urunId': 'cream', 'miktar': 5},
            ],
          });
          return http.Response('{"ok":true}', 200);
        }),
      );
      await service.save(
        orgId: 'o',
        customerId: 'c',
        reservationId: 'r',
        update: true,
        materialsOnly: true,
        payload: {
          'opIndex': 0,
          'operationId': 's',
          'paketId': 'p',
          'malzemeler': [
            {'urunId': 'cream', 'miktar': 5},
          ],
        },
      );
    },
  );
  test(
    'direct package use retries with the same request ID after a server failure',
    () async {
      final ids = <String>[];
      final service = AdminReservationService(
        baseUrl: 'https://example.test',
        tokenProvider: () async => 'token',
        client: MockClient((request) async {
          expect(request.url.path, '/admin/packages/use');
          final body = jsonDecode(request.body) as Map;
          expect(body.containsKey('reservationId'), false);
          expect((body['payload'] as Map).containsKey('completedAt'), false);
          ids.add(body['requestId'] as String);
          return ids.length == 1
              ? http.Response('{}', 500)
              : http.Response('{"ok":true}', 200);
        }),
      );
      Future<void> save() => service.save(
        orgId: 'o',
        customerId: 'c',
        reservationId: '',
        update: false,
        payload: {
          'paketId': 'p',
          'operationId': 's',
          'completedAt': FieldValue.serverTimestamp(),
        },
        directPackage: true,
      );
      await expectLater(save(), throwsStateError);
      await save();
      expect(ids[0], ids[1]);
      expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
    },
  );
  test(
    'admin save sends authenticated UTC payload without Firestore sentinels',
    () async {
      late Map<String, dynamic> sent;
      final service = AdminReservationService(
        baseUrl: 'https://example.test',
        tokenProvider: () async => 'id-token',
        client: MockClient((request) async {
          expect(request.headers['Authorization'], 'Bearer id-token');
          expect(request.url.path, '/admin/reservations/save');
          sent = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response('{"ok":true}', 200);
        }),
      );
      await service.save(
        orgId: 'org',
        customerId: 'c',
        reservationId: 'r',
        update: true,
        payload: {
          'date': Timestamp.fromDate(DateTime.utc(2026, 11, 16, 6)),
          'createdAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
          'operations': [
            {'operationId': 's', 'paketId': 'p'},
          ],
        },
      );
      expect(sent['mode'], 'update');
      expect(sent['payload']['date'], '2026-11-16T06:00:00.000Z');
      expect((sent['payload'] as Map).containsKey('createdAt'), false);
      expect((sent['payload'] as Map).containsKey('updatedAt'), false);
    },
  );

  test('missing session makes no HTTP request', () async {
    final service = AdminReservationService(
      tokenProvider: () async => null,
      client: MockClient((_) async {
        fail('Unexpected HTTP call');
      }),
    );
    await expectLater(
      service.save(
        orgId: 'o',
        customerId: 'c',
        reservationId: 'r',
        update: false,
        payload: {},
      ),
      throwsStateError,
    );
  });

  test('package rejection fails without a direct Firestore fallback', () async {
    final service = AdminReservationService(
      baseUrl: 'https://example.test',
      tokenProvider: () async => 'token',
      client: MockClient(
        (_) async => http.Response('{"error":"package_unavailable"}', 409),
      ),
    );
    await expectLater(
      service.save(
        orgId: 'o',
        customerId: 'c',
        reservationId: 'r',
        update: false,
        payload: {},
      ),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('seansı'),
        ),
      ),
    );
  });
}
