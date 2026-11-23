import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:kurum_takip/models/booking_models.dart';
import 'package:kurum_takip/services/booking_api_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  BookingDraft draft() => BookingDraft(
    orgId: 'org',
    customerId: 'customer',
    customerName: 'Test Danışan',
    customerPhone: '5551234567',
    serviceId: 'service',
    serviceName: 'Hizmet',
    bookingDate: DateTime(2027, 1, 4),
    startTime: DateTime(2027, 1, 4, 10),
    endTime: DateTime(2027, 1, 4, 10, 30),
  );

  test(
    'network failure retains request identity across service recreation',
    () async {
      final ids = <String>[];
      final client = MockClient((request) async {
        ids.add((jsonDecode(request.body) as Map)['requestId'] as String);
        if (ids.length == 1) throw http.ClientException('response lost');
        return http.Response('{"ok":true,"bookingId":"booking"}', 200);
      });
      await expectLater(
        BookingApiService(
          baseUrl: 'https://example.test',
          client: client,
        ).createBooking(draft()),
        throwsException,
      );
      final preferences = await SharedPreferences.getInstance();
      final saved = Map.fromEntries(
        preferences.getKeys().map(
          (key) => MapEntry(key, preferences.get(key)!),
        ),
      );
      // Simulate a fresh app/preferences cache after a reload.
      SharedPreferences.setMockInitialValues(saved.cast<String, Object>());
      expect(
        await BookingApiService(
          baseUrl: 'https://example.test',
          client: client,
        ).createBooking(draft()),
        'booking',
      );
      expect(ids[0], ids[1]);
      expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
    },
  );

  test(
    'server failure keeps key and confirmed success starts a new request',
    () async {
      final ids = <String>[];
      final service = BookingApiService(
        baseUrl: 'https://example.test',
        client: MockClient((request) async {
          ids.add((jsonDecode(request.body) as Map)['requestId'] as String);
          return ids.length == 1
              ? http.Response('{"error":"booking_create_failed"}', 500)
              : http.Response('{"ok":true,"bookingId":"booking"}', 200);
        }),
      );
      await expectLater(service.createBooking(draft()), throwsException);
      await service.createBooking(draft());
      await service.createBooking(draft());
      expect(ids[0], ids[1]);
      expect(ids[2], isNot(ids[1]));
    },
  );

  test(
    'pending storage contains hashed keys and request IDs, not customer details',
    () async {
      final service = BookingApiService(
        baseUrl: 'https://example.test',
        client: MockClient((_) async => http.Response('unavailable', 503)),
      );
      await expectLater(service.createBooking(draft()), throwsException);
      final preferences = await SharedPreferences.getInstance();
      final key = preferences.getKeys().single;
      expect(key, matches(RegExp(r'^pending_booking_[a-f0-9]{64}$')));
      expect(preferences.getString(key), matches(RegExp(r'^[a-f0-9-]{36}$')));
    },
  );
}
