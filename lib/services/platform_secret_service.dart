import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'phone_verification_service.dart';

class PlatformSecretService {
  static Future<void> save(Map<String, dynamic> input) async {
    final token = await FirebaseAuth.instance.currentUser?.getIdToken();
    if (token == null) throw StateError('Oturum açmanız gerekiyor.');
    final response = await http
        .post(
          Uri.parse(
            '${SmsOtpPhoneVerificationService.defaultBaseUrl}/admin/secrets',
          ),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $token',
          },
          body: jsonEncode(input),
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200)
      throw StateError('Servis anahtarı sunucuda kaydedilemedi.');
  }
}
