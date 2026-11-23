import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kurum_takip/services/staff_session_service.dart';

void main() {
  test(
    'missing live endpoint permits an existing active Firebase account',
    () async {
      var verified = false, signedOut = false;
      await StaffSessionService.synchronize(
        token: 'firebase-token',
        client: MockClient(
          (_) async =>
              http.Response('<html>Cannot POST /auth/session</html>', 404),
        ),
        verifyLegacyAccount: () async {
          verified = true;
          return true;
        },
        refreshClaims: () async => fail('No custom claims endpoint exists yet'),
        signOut: () async {
          signedOut = true;
        },
      );
      expect(verified, true);
      expect(signedOut, false);
    },
  );

  test('explicit access denial never uses the legacy path', () async {
    for (final status in [401, 403]) {
      var signedOut = false;
      await expectLater(
        StaffSessionService.synchronize(
          token: 'token',
          client: MockClient(
            (_) async => http.Response('{"ok":false}', status),
          ),
          verifyLegacyAccount: () async {
            fail('Denied account must not fall back');
          },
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

  test(
    'missing endpoint still rejects an inactive or unmatched account',
    () async {
      var signedOut = false;
      await expectLater(
        StaffSessionService.synchronize(
          token: 'token',
          client: MockClient((_) async => http.Response('not found', 404)),
          verifyLegacyAccount: () async => false,
          refreshClaims: () async {},
          signOut: () async {
            signedOut = true;
          },
        ),
        throwsA(isA<StaffSessionException>()),
      );
      expect(signedOut, true);
    },
  );

  test('HTML server failure yields a readable error and no fallback', () async {
    await expectLater(
      StaffSessionService.synchronize(
        token: 'token',
        client: MockClient(
          (_) async => http.Response('<html>error</html>', 502),
        ),
        verifyLegacyAccount: () async {
          fail('Server error must not fall back');
        },
        refreshClaims: () async {},
        signOut: () async {},
      ),
      throwsA(
        isA<StaffSessionException>().having(
          (e) => e.toString(),
          'message',
          isNot(contains('Bad state')),
        ),
      ),
    );
  });

  test('successful session refresh reloads claims', () async {
    var refreshed = false;
    await StaffSessionService.synchronize(
      token: 'token',
      client: MockClient((_) async => http.Response('{"ok":true}', 200)),
      verifyLegacyAccount: () async {
        fail('Legacy path should not be used');
      },
      refreshClaims: () async {
        refreshed = true;
      },
      signOut: () async {},
    );
    expect(refreshed, true);
  });
  for (final status in [404, 200]) {
    test(
      'Pending Firebase verification ends with a readable timeout ($status)',
      () async {
        final pending = Completer<void>();
        var signedOut = false;
        await expectLater(
          StaffSessionService.synchronize(
            token: 'token',
            client: MockClient(
              (_) async => http.Response('{"ok":true}', status),
            ),
            verificationTimeout: const Duration(milliseconds: 10),
            verifyLegacyAccount: () async {
              await pending.future;
              return true;
            },
            refreshClaims: () => pending.future,
            signOut: () async {
              signedOut = true;
            },
          ),
          throwsA(
            isA<StaffSessionException>().having(
              (error) => error.message,
              'message',
              contains('zaman aşımına'),
            ),
          ),
        );
        expect(signedOut, false);
        pending.complete();
      },
    );
  }
}
