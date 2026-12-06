import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import 'phone_verification_service.dart';

class AccountDeletionException implements Exception {
  const AccountDeletionException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Deletes the signed-in staff member's own account through the backend.
/// The caller must re-authenticate first (the server requires a fresh sign-in).
Future<void> deleteOwnAccount({http.Client? client, String? baseUrl}) async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) {
    throw const AccountDeletionException('Oturum bulunamadı.');
  }
  final token = await user.getIdToken(true);
  final http.Response response;
  try {
    response = await (client?.post ?? http.post)(
      Uri.parse(
        '${baseUrl ?? SmsOtpPhoneVerificationService.defaultBaseUrl}/account/delete',
      ),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: '{}',
    ).timeout(const Duration(seconds: 20));
  } on TimeoutException {
    throw const AccountDeletionException(
      'Sunucu yanıt vermedi. Lütfen tekrar deneyin.',
    );
  }
  if (response.statusCode == 200) return;
  String? code;
  try {
    final decoded = jsonDecode(response.body);
    if (decoded is Map) code = decoded['error']?.toString();
  } on FormatException {
    // Non-JSON error page.
  }
  throw AccountDeletionException(switch (code) {
    'last_manager' =>
      'Kurumunuzda başka aktif yönetici yok. Önce başka bir personeli yönetici yapın '
          'veya personelleri pasif hale getirin.',
    'reauth_required' => 'Güvenlik için şifrenizi yeniden girip tekrar deneyin.',
    _ => 'Hesap silinemedi. Lütfen daha sonra tekrar deneyin.',
  });
}
