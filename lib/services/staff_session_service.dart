import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import 'phone_verification_service.dart';

class StaffSessionException implements Exception {
  const StaffSessionException(this.message);
  final String message;
  @override
  String toString() => message;
}

class StaffSessionService {
  static const _verificationTimeout = Duration(seconds: 15);

  static Future<T> _withDeadline<T>(
    Future<T> operation,
    Duration timeout,
  ) async {
    try {
      return await operation.timeout(timeout);
    } on TimeoutException {
      throw const StaffSessionException(
        'Oturum doğrulaması zaman aşımına uğradı. Bağlantınızı kontrol edip tekrar deneyin.',
      );
    }
  }

  /// Verifies the signed-in user on the server, refreshes the custom claims
  /// and returns the user's staff record id.
  static Future<String> refresh() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw const StaffSessionException(
        'Oturum bulunamadı. Lütfen tekrar giriş yapın.',
      );
    }
    return synchronize(
      token: await _withDeadline(user.getIdToken(), _verificationTimeout) ?? '',
      refreshClaims: () async {
        await user.getIdToken(true);
      },
      signOut: () => FirebaseAuth.instance.signOut(),
    );
  }

  /// An explicit denial signs out; server or network failures never
  /// downgrade authentication.
  static Future<String> synchronize({
    required String token,
    required Future<void> Function() refreshClaims,
    required Future<void> Function() signOut,
    http.Client? client,
    String? baseUrl,
    Duration verificationTimeout = _verificationTimeout,
  }) async {
    late final http.Response response;
    try {
      response = await (client?.post ?? http.post)(
        Uri.parse(
          '${baseUrl ?? SmsOtpPhoneVerificationService.defaultBaseUrl}/auth/session',
        ),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: '{}',
      ).timeout(const Duration(seconds: 15));
    } on TimeoutException {
      throw const StaffSessionException(
        'Giriş doğrulaması zaman aşımına uğradı. Lütfen tekrar deneyin.',
      );
    } on http.ClientException {
      throw const StaffSessionException(
        'Giriş servisine ulaşılamadı. Bağlantınızı kontrol edip tekrar deneyin.',
      );
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      await signOut();
      throw const StaffSessionException(
        'Hesap aktif değil veya kurum üyeliği doğrulanamadı.',
      );
    }
    Map<String, dynamic> body = {};
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) body = decoded;
    } on FormatException {
      // Never expose an HTML error page or a JSON parser exception to the user.
    }
    final userDocId = (body['userDocId'] ?? '').toString();
    if (response.statusCode != 200 || body['ok'] != true || userDocId.isEmpty) {
      throw const StaffSessionException(
        'Giriş servisi şu anda yanıt veremiyor. Lütfen tekrar deneyin.',
      );
    }
    await _withDeadline(refreshClaims(), verificationTimeout);
    return userDocId;
  }
}
