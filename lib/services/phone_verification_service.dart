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
      : BookingAuthService.defaultBaseUrl;
}

/// Online randevu girişi (backend oturumu).
///
/// - AI eklentisi ve bağlı WhatsApp numarası olan kurumda: `/booking/otp`
///   WhatsApp ile tek kullanımlık kod gönderir, `/sms/verify-otp` doğrular.
/// - Diğer kurumlarda: `/booking/login` telefon + doğum tarihiyle giriş yapar.
///
/// İki yol da aynı müşteri oturumunu (sessionToken) verir. SMS kullanılmaz.
class BookingAuthService implements PhoneVerificationService {
  BookingAuthService({
    required String orgId,
    String? baseUrl,
  }) : _orgId = orgId,
       _baseUrl = (baseUrl ?? defaultBaseUrl).replaceAll(RegExp(r'/+$'), '');

  static const defaultBaseUrl = String.fromEnvironment(
    'SMS_SERVICE_URL',
    defaultValue: 'https://whatsapp-service-694457330631.europe-west1.run.app',
  );

  final String _orgId;
  final String _baseUrl;

  @override
  Future<String> requestCode(String phone) async {
    _lastPhone = phone;
    _sessionToken = null;
    final response = await http
        .post(
          Uri.parse('$_baseUrl/booking/otp'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'orgId': _orgId, 'phone': phone}),
        )
        .timeout(const Duration(seconds: 20));
    final decoded = _decode(response.body);
    if (response.statusCode == 200 && decoded['ok'] == true) {
      final challengeId = (decoded['challengeId'] as String?)?.trim() ?? '';
      if (challengeId.isNotEmpty) return challengeId;
    }
    throw Exception(switch ((decoded['error'] as String?) ?? '') {
      'invalid_phone' => 'Geçerli bir cep telefonu numarası girin.',
      'otp_rate_limited' =>
        'Çok sık kod istendi. Lütfen bir dakika sonra tekrar deneyin.',
      'booking_closed' => 'Online randevu şu an kapalı.',
      'whatsapp_send_failed' =>
        'WhatsApp kodu gönderilemedi. Numaranızın WhatsApp kullandığından emin olun.',
      _ => 'Doğrulama kodu gönderilemedi. Lütfen tekrar deneyin.',
    });
  }

  /// Telefon + doğum tarihiyle giriş. Hata durumunda açıklayıcı mesajla
  /// [Exception] fırlatır.
  Future<void> loginWithBirthDate({
    required String phone,
    required DateTime birthDate,
  }) async {
    _lastPhone = phone;
    _sessionToken = null;
    final response = await http
        .post(
          Uri.parse('$_baseUrl/booking/login'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'orgId': _orgId,
            'phone': phone,
            'birthDate': _isoDate(birthDate),
          }),
        )
        .timeout(const Duration(seconds: 15));
    final decoded = _decode(response.body);
    final token = decoded['sessionToken'] as String?;
    if (response.statusCode == 200 && token != null) {
      _sessionToken = token;
      return;
    }
    final remaining = (decoded['remaining'] as num?)?.toInt();
    throw Exception(switch ((decoded['error'] as String?) ?? '') {
      'invalid_phone' => 'Geçerli bir cep telefonu numarası girin.',
      'invalid_birth_date' => 'Geçerli bir doğum tarihi girin.',
      'birth_date_mismatch' =>
        remaining != null && remaining > 0
            ? 'Doğum tarihi kayıtla eşleşmedi. $remaining deneme hakkınız kaldı.'
            : 'Doğum tarihi kayıtla eşleşmedi.',
      'too_many_attempts' =>
        'Çok fazla hatalı deneme yapıldı. Lütfen kurumu arayın veya yarın tekrar deneyin.',
      'birth_date_not_on_file' =>
        'Kaydınızda doğum tarihi bulunmuyor. Online randevu için lütfen kurumu arayıp doğum tarihinizi kaydettirin.',
      'customer_archived' =>
        'Kaydınız aktif değil. Lütfen kurumla iletişime geçin.',
      'booking_closed' => 'Online randevu şu an kapalı.',
      'rate_limited' => 'Çok fazla deneme yapıldı. Lütfen biraz sonra tekrar deneyin.',
      _ => 'Giriş yapılamadı. Lütfen tekrar deneyin.',
    });
  }

  static Map<String, dynamic> _decode(String body) {
    try {
      final raw = jsonDecode(body);
      if (raw is Map<String, dynamic>) return raw;
    } catch (_) {}
    return const {};
  }

  static String _isoDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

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
      throw StateError('Giriş yapmanız gerekiyor.');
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
            if (birthDate != null) 'birthDate': _isoDate(birthDate),
            if (gender != null) 'gender': gender,
            if (address != null) 'address': address,
          }),
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw Exception(
        'Kaydınız oluşturulamadı. Lütfen tekrar giriş yapın.',
      );
    }
    final customer = await fetchVerifiedCustomer();
    if (customer == null) throw Exception('Kaydınız doğrulanamadı.');
    return customer;
  }

  Future<CustomerProfile?> fetchVerifiedCustomer() async {
    if (_sessionToken == null)
      throw StateError('Giriş yapmanız gerekiyor.');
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
        'Bilgileriniz alınamadı. Lütfen tekrar giriş yapın.',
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
