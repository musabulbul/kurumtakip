import 'dart:convert';

import 'package:http/http.dart' as http;
import '../models/customer_profile.dart';

abstract class PhoneVerificationService {
  Future<String> requestCode(String phone);

  Future<bool> verifyCode({
    required String verificationToken,
    required String smsCode,
  });
}

/// Backend address for notifications: NOTIFICATION_URL when given at build
/// time, otherwise the same backend as SMS/OTP (so builds without the define
/// still send notifications).
String get backendBaseUrl {
  const configured = String.fromEnvironment('NOTIFICATION_URL');
  return configured.isNotEmpty
      ? configured
      : SmsOtpPhoneVerificationService.defaultBaseUrl;
}

class BypassPhoneVerificationService implements PhoneVerificationService {
  @override
  Future<String> requestCode(String phone) async {
    return 'bypass-token';
  }

  @override
  Future<bool> verifyCode({
    required String verificationToken,
    required String smsCode,
  }) async {
    return true;
  }
}

/// Backend SMS servisi üzerinden OTP gönderir.
/// Backend `/sms/otp` endpoint'i kurumun kayıtlı SMS sağlayıcısını kullanarak
/// kodu gönderir ve yalnızca sunucudaki doğrulama isteğinin kimliğini döner.
class SmsOtpPhoneVerificationService implements PhoneVerificationService {
  SmsOtpPhoneVerificationService({
    required String orgId,
    required String orgName,
    String? baseUrl,
  }) : _orgId = orgId,
       _orgName = orgName,
       _baseUrl = (baseUrl ?? defaultBaseUrl).replaceAll(RegExp(r'/+$'), '');

  static const defaultBaseUrl = String.fromEnvironment(
    'SMS_SERVICE_URL',
    defaultValue: 'https://whatsapp-service-694457330631.europe-west1.run.app',
  );

  final String _orgId;
  final String _orgName;
  final String _baseUrl;

  @override
  Future<String> requestCode(String phone) async {
    _lastPhone = phone;
    _sessionToken = null;
    final response = await http.post(
      Uri.parse('$_baseUrl/sms/otp'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'kurum_id': _orgId,
        'phone': phone,
        'org_name': _orgName,
      }),
    );

    Map<String, dynamic> decoded = const {};
    try {
      final raw = jsonDecode(response.body);
      if (raw is Map<String, dynamic>) decoded = raw;
    } catch (_) {}

    if (response.statusCode >= 200 &&
        response.statusCode < 300 &&
        decoded['ok'] == true) {
      final challengeId = (decoded['challengeId'] as String?)?.trim() ?? '';
      if (challengeId.isNotEmpty) return challengeId;
    }

    final errCode = (decoded['error'] as String?)?.trim() ?? '';
    final msg = switch (errCode) {
      'sms_provider_missing' => 'SMS sağlayıcısı tanımlı değil.',
      'sms_provider_not_found' => 'SMS sağlayıcısı bulunamadı.',
      'sms_provider_failed' => 'SMS gönderilemedi. Lütfen tekrar deneyin.',
      _ => (decoded['message'] as String?)?.trim() ?? 'OTP kodu gönderilemedi.',
    };
    throw Exception(msg);
  }

  @override
  Future<bool> verifyCode({
    required String verificationToken,
    required String smsCode,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$_baseUrl/sms/verify-otp'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'challengeId': verificationToken,
          'code': smsCode.trim(),
          'phone': _lastPhone,
          'scope': 'booking:$_orgId',
        }),
      );
      if (response.statusCode != 200) return false;
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      _sessionToken = body['sessionToken'] as String?;
      return body['ok'] == true && _sessionToken != null;
    } catch (_) {
      return false;
    }
  }

  String _lastPhone = '';
  String? _sessionToken;
  String? get sessionToken => _sessionToken;
  String get baseUrl => _baseUrl;

  Future<CustomerProfile> saveVerifiedCustomer({
    required String fullName,
    DateTime? birthDate,
    String? gender,
    String? address,
  }) async {
    if (_sessionToken == null)
      throw StateError('Telefon doğrulaması gerekiyor.');
    final response = await http
        .post(
          Uri.parse('$_baseUrl/booking/customer/save'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $_sessionToken',
          },
          body: jsonEncode({
            'orgId': _orgId,
            'fullName': fullName,
            if (birthDate != null)
              'birthDate':
                  '${birthDate.year.toString().padLeft(4, '0')}-${birthDate.month.toString().padLeft(2, '0')}-${birthDate.day.toString().padLeft(2, '0')}',
            if (gender != null) 'gender': gender,
            if (address != null) 'address': address,
          }),
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw Exception(
        'Kaydınız oluşturulamadı. Telefonunuzu tekrar doğrulayın.',
      );
    }
    final customer = await fetchVerifiedCustomer();
    if (customer == null) throw Exception('Kaydınız doğrulanamadı.');
    return customer;
  }

  Future<CustomerProfile?> fetchVerifiedCustomer() async {
    if (_sessionToken == null)
      throw StateError('Telefon doğrulaması gerekiyor.');
    final response = await http
        .post(
          Uri.parse('$_baseUrl/booking/customer'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $_sessionToken',
          },
          body: jsonEncode({'orgId': _orgId}),
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw Exception(
        'Bilgileriniz alınamadı. Telefonunuzu tekrar doğrulayın.',
      );
    }
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final data = body['customer'] as Map<String, dynamic>?;
    if (data == null) return null;
    return CustomerProfile(
      id: data['id'] as String,
      orgId: _orgId,
      fullName: data['fullName'] as String,
      phone: _lastPhone,
      birthDate: DateTime.tryParse(data['birthDate']?.toString() ?? ''),
      gender: data['gender'] as String?,
      address: data['address'] as String?,
      bakiye: (data['bakiye'] as num?)?.toDouble() ?? 0,
    );
  }
}
