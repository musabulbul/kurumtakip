import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';
import 'phone_verification_service.dart';
import '../widgets/app_states.dart';

class OnboardingException implements UserFacingException {
  const OnboardingException(this.code);
  final String code;
  @override
  String toString() => switch (code) {
    'unauthorized' || 'forbidden' =>
      'Kurulumu yalnız kurum yöneticisi yapabilir. Oturumunuzu kontrol edin.',
    'revision_conflict' =>
      'Kurulum başka bir ekranda güncellendi. Bilgileri yenileyip tekrar kontrol edin.',
    'services_required' => 'Devam etmek için en az bir hizmet tanımlayın.',
    'hours_incomplete' =>
      'Yedi günün çalışma saatlerini kontrol edin; en az bir gün açık olmalı.',
    'setup_incomplete' =>
      'Tamamlamadan önce kurulum adımlarını gözden geçirin.',
    'not_available' =>
      'Kurulum servisi bu sunucu sürümünde henüz etkin değil. Mevcut Ayarlar ekranlarını kullanabilirsiniz.',
    _ =>
      'İşlem tamamlanamadı. Bilgileriniz korunuyor; bağlantınızı kontrol edip tekrar deneyin.',
  };
}

class OnboardingService {
  OnboardingService({
    http.Client? client,
    String? baseUrl,
    Future<String?> Function()? token,
  }) : _client = client ?? http.Client(),
       _base = baseUrl ?? SmsOtpPhoneVerificationService.defaultBaseUrl,
       _token =
           token ??
           (() async => FirebaseAuth.instance.currentUser?.getIdToken());
  final http.Client _client;
  final String _base;
  final Future<String?> Function() _token;
  String? _pendingHash;
  String? _pendingId;

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, dynamic> body,
  ) async {
    final token = await _token();
    if (token == null || token.isEmpty)
      throw const OnboardingException('unauthorized');
    final r = await _client
        .post(
          Uri.parse('${_base.replaceAll(RegExp(r'/+$'), '')}$path'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $token',
          },
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 20));
    if (r.statusCode == 404) throw const OnboardingException('not_available');
    Map<String, dynamic> data;
    try {
      data = jsonDecode(r.body) as Map<String, dynamic>;
    } catch (_) {
      throw const OnboardingException('request_failed');
    }
    if (r.statusCode != 200 || data['ok'] != true) {
      if (r.statusCode == 409) {
        _pendingHash = null;
        _pendingId = null;
      }
      throw OnboardingException((data['error'] ?? 'request_failed').toString());
    }
    return data;
  }

  Future<Map<String, dynamic>> load(String orgId) =>
      _post('/onboarding/state', {'orgId': orgId});

  Future<Map<String, dynamic>> save({
    required String orgId,
    required int revision,
    required String step,
    required Map<String, dynamic> payload,
  }) async {
    final body = {
      'orgId': orgId,
      'expectedRevision': revision,
      'step': step,
      'payload': payload,
    };
    final digest = jsonEncode(body);
    if (_pendingHash != digest) {
      _pendingHash = digest;
      _pendingId = const Uuid().v4();
    }
    final result = await _post('/onboarding/apply', {
      ...body,
      'requestId': _pendingId,
    });
    _pendingHash = null;
    _pendingId = null;
    return result;
  }

  void dispose() => _client.close();
}
