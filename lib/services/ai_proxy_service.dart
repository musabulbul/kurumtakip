import 'dart:convert';
import 'package:http/http.dart' as http;
import 'phone_verification_service.dart';

class AiProxyService {
  static Future<http.Response> generate({
    required String orgId,
    required Map<String, dynamic> request,
    bool tts = false,
  }) => http
      .post(
        Uri.parse(
          '${SmsOtpPhoneVerificationService.defaultBaseUrl}/ai/generate',
        ),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'orgId': orgId, 'request': request, 'tts': tts}),
      )
      .timeout(const Duration(seconds: 65));
}
