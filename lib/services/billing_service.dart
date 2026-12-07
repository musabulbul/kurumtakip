import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import 'phone_verification_service.dart';
import '../widgets/app_states.dart';

/// Admin web application where purchases are completed (never inside mobile apps).
const adminWebUrl = String.fromEnvironment(
  'ADMIN_WEB_URL',
  defaultValue: 'https://kurumtakip-admin.web.app',
);

/// Public legal pages (web/yasal), served by the admin and booking sites.
const legalPages = {
  'sozlesme': 'Hizmet sözleşmesi',
  'iade': 'İptal ve iade',
  'gizlilik': 'Gizlilik ve KVKK',
  'index': 'Satıcı bilgileri',
};

Uri legalPageUrl(String page) => Uri.parse('$adminWebUrl/yasal/$page.html');

class BillingException implements UserFacingException {
  const BillingException(this.code);
  final String code;
  @override
  String toString() => switch (code) {
    'unauthorized' ||
    'forbidden' => 'Hesap bilgilerini yalnız kurum yöneticisi görebilir.',
    'invalid_billing_profile' =>
      'Fatura bilgilerini kontrol edin. Telefon, e-posta ve (girdiyseniz) T.C. kimlik no geçerli olmalı.',
    'terms_required' =>
      'Ödemeye geçmek için hizmet sözleşmesini ve iptal-iade koşullarını onaylayın.',
    'identity_required' =>
      'Bu ödeme yöntemi için fatura bilgilerinize T.C. kimlik numarası ekleyin.',
    'billing_profile_required' =>
      'Ödemeden önce fatura bilgilerinizi kaydedin.',
    'billing_not_configured' =>
      'Online ödeme henüz etkin değil. Destek ekibimizle iletişime geçebilirsiniz.',
    'plan_change_requires_support' =>
      'Aktif paketiniz sürerken paket değişikliği için destek ekibimizle iletişime geçin.',
    'plan_required' => 'Mebs AI eklentisi için aktif bir ana paket gerekir.',
    'ai_addon_required' =>
      'WhatsApp ve Instagram bağlantısı için Mebs AI eklentisi gerekir.',
    'invalid_channel' =>
      'Numarayı 5XX XXX XX XX biçiminde, Instagram kullanıcı adını @ olmadan girin.',
    'channel_connected' => 'Bu kanal zaten bağlı.',
    'payment_provider_error' =>
      'Ödeme sayfası açılamadı. Lütfen biraz sonra tekrar deneyin.',
    'not_available' => 'Hesap servisi bu sunucu sürümünde henüz etkin değil.',
    _ => 'İşlem tamamlanamadı. Bağlantınızı kontrol edip tekrar deneyin.',
  };
}

class BillingService {
  BillingService({
    http.Client? client,
    String? baseUrl,
    Future<String?> Function()? token,
  }) : _client = client ?? http.Client(),
       _base = (baseUrl ?? BookingAuthService.defaultBaseUrl).replaceAll(
         RegExp(r'/+$'),
         '',
       ),
       _token =
           token ??
           (() async => FirebaseAuth.instance.currentUser?.getIdToken());

  final http.Client _client;
  final String _base;
  final Future<String?> Function() _token;
  final Map<String, String> _pendingRequests = {};

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, dynamic> body,
  ) async {
    final token = await _token();
    if (token == null || token.isEmpty) {
      throw const BillingException('unauthorized');
    }
    final r = await _client
        .post(
          Uri.parse('$_base$path'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $token',
          },
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 30));
    if (r.statusCode == 404) throw const BillingException('not_available');
    Map<String, dynamic> data;
    try {
      data = jsonDecode(r.body) as Map<String, dynamic>;
    } catch (_) {
      throw const BillingException('request_failed');
    }
    if (r.statusCode != 200 || data['ok'] != true) {
      throw BillingException((data['error'] ?? 'request_failed').toString());
    }
    return data;
  }

  Future<Map<String, dynamic>> load(String orgId) =>
      _post('/billing/account', {'orgId': orgId});

  Future<Map<String, dynamic>> saveProfile(
    String orgId,
    Map<String, dynamic> profile,
  ) => _post('/billing/profile', {'orgId': orgId, 'profile': profile});

  Future<Map<String, dynamic>> requestChannel(
    String orgId,
    String channel, {
    String? phone,
    String? username,
  }) => _post('/billing/channels/request', {
    'orgId': orgId,
    'channel': channel,
    if (phone != null) 'phone': phone,
    if (username != null) 'username': username,
  });

  /// Starts (or resumes) a checkout. Retrying the same item reuses the request
  /// id so a lost response cannot create a second order.
  /// [acceptTerms] confirms the user accepted the published terms; the server
  /// records the terms version with the order and refuses checkout without it.
  Future<String> checkout(
    String orgId,
    String itemCode, {
    bool acceptTerms = false,
  }) async {
    final key = '$orgId/$itemCode';
    for (var attempt = 0; ; attempt++) {
      final requestId = _pendingRequests[key] ??= const Uuid().v4();
      try {
        final data = await _post('/billing/checkout', {
          'orgId': orgId,
          'itemCode': itemCode,
          'requestId': requestId,
          'acceptTerms': acceptTerms,
        });
        return data['paymentPageUrl'] as String;
      } on BillingException catch (e) {
        // Only an unreadable response may hide a created order; keep its id.
        if (e.code != 'request_failed') _pendingRequests.remove(key);
        // An expired or finished order: start a fresh one once.
        if (e.code == 'order_closed' && attempt == 0) continue;
        rethrow;
      }
    }
  }

  void dispose() => _client.close();
}
