import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

/// A sent registration code: the challenge to verify and the channel used
/// (`whatsapp` or `sms`).
class RegistrationOtp {
  const RegistrationOtp(this.challengeId, this.channel);
  final String challengeId;
  final String channel;
  bool get viaWhatsApp => channel == 'whatsapp';
}

class OrgRegistrationService {
  final FirebaseAuth _auth = FirebaseAuth.instance;
  String? _registrationSessionToken;

  static const _baseUrl = String.fromEnvironment(
    'SMS_SERVICE_URL',
    defaultValue: 'https://whatsapp-service-694457330631.europe-west1.run.app',
  );

  String slugify(String raw) {
    var value = raw.toLowerCase().trim();
    const trMap = {'ç': 'c', 'ğ': 'g', 'ı': 'i', 'ö': 'o', 'ş': 's', 'ü': 'u'};
    trMap.forEach((key, val) => value = value.replaceAll(key, val));
    value = value.replaceAll(RegExp(r'[^a-z0-9]+'), '-');
    value = value.replaceAll(RegExp(r'-{2,}'), '-');
    value = value.replaceAll(RegExp(r'^-+|-+$'), '');
    return value;
  }

  String normalizePhone(String raw) {
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return '';
    var normalized = digits;
    if (normalized.startsWith('00')) normalized = normalized.substring(2);
    if (normalized.startsWith('90') && normalized.length == 12) {
      normalized = normalized.substring(2);
    }
    if (normalized.startsWith('0') && normalized.length == 11) {
      normalized = normalized.substring(1);
    }
    if (!normalized.startsWith('90')) normalized = '90$normalized';
    return '+$normalized';
  }

  /// Email veya telefon daha önce kayıtlı mı kontrol eder.
  /// Backend endpoint kullanır; ulaşılamazsa sessizce atlanır
  /// (Firebase Auth zaten email duplikasyonunu yakalar).
  /// {'emailExists': bool, 'phoneExists': bool} döner.
  Future<Map<String, bool>> checkDuplicates({
    required String email,
    required String phone,
  }) async {
    final normalizedPhone = normalizePhone(phone);
    try {
      final response = await http
          .post(
            Uri.parse(
              '${_baseUrl.replaceAll(RegExp(r'/+$'), '')}/registration/check',
            ),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'email': email.trim().toLowerCase(),
              'phone': normalizedPhone,
            }),
          )
          .timeout(const Duration(seconds: 8));

      Map<String, dynamic> decoded = const {};
      try {
        final raw = jsonDecode(response.body);
        if (raw is Map<String, dynamic>) decoded = raw;
      } catch (_) {}

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return {
          'emailExists': decoded['emailExists'] == true,
          'phoneExists': decoded['phoneExists'] == true,
        };
      }
    } catch (_) {
      // Backend ulaşılamazsa veya timeout olursa atla.
      // createUserWithEmailAndPassword email duplikasyonunu zaten yakalar.
    }

    return {'emailExists': false, 'phoneExists': false};
  }

  /// Kayıt doğrulama kodunu gönderir. Sunucu önce Mebs'in WhatsApp numarasını,
  /// olmazsa SMS'i kullanır; [viaSms] SMS'i zorlar.
  Future<RegistrationOtp> sendRegistrationOtp(
    String phone, {
    bool viaSms = false,
  }) async {
    final response = await http
        .post(
          Uri.parse(
            '${_baseUrl.replaceAll(RegExp(r'/+$'), '')}/sms/registration-otp',
          ),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'phone': normalizePhone(phone),
            if (viaSms) 'channel': 'sms',
          }),
        )
        .timeout(const Duration(seconds: 15));
    Map<String, dynamic> body = const {};
    try {
      final raw = jsonDecode(response.body);
      if (raw is Map<String, dynamic>) body = raw;
    } catch (_) {}
    if (response.statusCode == 200 &&
        body['ok'] == true &&
        body['challengeId'] is String) {
      return RegistrationOtp(
        body['challengeId'] as String,
        body['channel'] == 'whatsapp' ? 'whatsapp' : 'sms',
      );
    }
    if (response.statusCode == 429) {
      throw Exception(
        'Çok fazla kod istendi. Lütfen birkaç dakika sonra tekrar deneyin.',
      );
    }
    throw Exception('Doğrulama kodu gönderilemedi. Lütfen tekrar deneyin.');
  }

  Future<bool> verifyRegistrationOtp({
    required String phone,
    required String challengeId,
    required String code,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse(
              '${_baseUrl.replaceAll(RegExp(r'/+$'), '')}/sms/verify-otp',
            ),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'phone': normalizePhone(phone),
              'challengeId': challengeId,
              'code': code.trim(),
              'scope': 'registration',
            }),
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return false;
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      _registrationSessionToken = body['sessionToken'] as String?;
      return body['ok'] == true && _registrationSessionToken != null;
    } catch (_) {
      return false;
    }
  }

  /// Kurum ve yönetici kullanıcı kaydını gerçekleştirir.
  /// Başarıda {'userDocId': String, 'kurumkodu': String} döner.
  Future<Map<String, String>> registerOrgAndAdmin({
    required String kurumAdi,
    required String kisaad,
    required String il,
    required String ilce,
    required String mahalle,
    required String adres,
    required String yetkiliAdi,
    required String yetkiliSoyadi,
    required String email,
    required String sifre,
    required String telefon,
  }) async {
    if (_registrationSessionToken == null) {
      throw StateError('Telefon doğrulaması gerekiyor.');
    }
    final credential = await _auth.createUserWithEmailAndPassword(
      email: email.trim().toLowerCase(),
      password: sifre,
    );
    final response = await http
        .post(
          Uri.parse('$_baseUrl/registration/provision'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer ${await credential.user!.getIdToken()}',
          },
          body: jsonEncode({
            'sessionToken': _registrationSessionToken,
            'kurumAdi': kurumAdi,
            'kisaad': kisaad,
            'il': il,
            'ilce': ilce,
            'mahalle': mahalle,
            'adres': adres,
            'yetkiliAdi': yetkiliAdi,
            'yetkiliSoyadi': yetkiliSoyadi,
          }),
        )
        .timeout(const Duration(seconds: 20));
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode != 200 || body['ok'] != true) {
      throw Exception('Kurum kaydı tamamlanamadı. Destek ile iletişime geçin.');
    }
    await credential.user!.getIdToken(true);
    return {
      'userDocId': body['userDocId'] as String,
      'kurumkodu': body['kurumkodu'] as String,
    };
  }
}
