import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kurum_takip/services/staff_session_service.dart';

void main() {
  test('explicit access denial signs out', () async {
    for (final status in [401, 403]) {
      var signedOut = false;
      await expectLater(
        StaffSessionService.synchronize(
          token: 'token',
          client: MockClient(
            (_) async => http.Response('{"ok":false}', status),
          ),
          refreshClaims: () async {},
          signOut: () async {
            signedOut = true;
          },
        ),
        throwsA(isA<StaffSessionException>()),
      );
      expect(signedOut, true);
    }
  });

  test('missing endpoint or HTML failure yields a readable error', () async {
    for (final status in [404, 502]) {
      var signedOut = false;
      await expectLater(
        StaffSessionService.synchronize(
          token: 'token',
          client: MockClient(
            (_) async => http.Response('<html>error</html>', status),
          ),
          refreshClaims: () async {},
          signOut: () async {
            signedOut = true;
          },
        ),
        throwsA(
          isA<StaffSessionException>().having(
            (e) => e.toString(),
            'message',
            isNot(contains('Bad state')),
          ),
        ),
      );
      expect(signedOut, false);
    }
  });

  test('successful session refresh reloads claims and returns the record id', () async {
    var refreshed = false;
    final id = await StaffSessionService.synchronize(
      token: 'token',
      client: MockClient(
        (_) async => http.Response('{"ok":true,"userDocId":"staff-1"}', 200),
      ),
      refreshClaims: () async {
        refreshed = true;
      },
      signOut: () async {},
    );
    expect(refreshed, true);
    expect(id, 'staff-1');
  });

  test('pending claim refresh ends with a readable timeout', () async {
    final pending = Completer<void>();
    await expectLater(
      StaffSessionService.synchronize(
        token: 'token',
        client: MockClient(
          (_) async => http.Response('{"ok":true,"userDocId":"s"}', 200),
        ),
        verificationTimeout: const Duration(milliseconds: 10),
        refreshClaims: () => pending.future,
        signOut: () async {},
      ),
      throwsA(
        isA<StaffSessionException>().having(
          (error) => error.message,
          'message',
          contains('zaman aşımına'),
        ),
      ),
    );
    pending.complete();
  });
}
