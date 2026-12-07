import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import 'phone_verification_service.dart';

/// The organization connects its own WhatsApp number (Meta Embedded Signup).
class WhatsAppConnectStatus {
  const WhatsAppConnectStatus({
    required this.signupAvailable,
    required this.aiActive,
    required this.status,
    this.phone = '',
    this.verifiedName = '',
    this.nameStatus = '',
    this.setupError,
    this.paymentIssue = false,
    this.templatesApproved,
    this.templatesPending,
    this.templatesRejected,
    this.templatesTotal,
  });

  /// Self-service connection is configured on the platform.
  final bool signupAvailable;
  final bool aiActive;

  /// none | requested | connected
  final String status;
  final String phone;
  final String verifiedName;

  /// Meta's review of the display name: APPROVED, PENDING_REVIEW, DECLINED, …
  final String nameStatus;
  final String? setupError;

  /// Meta refused a paid template: no working payment method on the account.
  final bool paymentIssue;
  final int? templatesApproved;
  final int? templatesPending;
  final int? templatesRejected;
  final int? templatesTotal;

  bool get connected => status == 'connected';

  factory WhatsAppConnectStatus.fromMap(Map<String, dynamic> map) {
    final templates = map['templates'] is Map
        ? Map<String, dynamic>.from(map['templates'] as Map)
        : null;
    int? count(String key) => (templates?[key] as num?)?.toInt();
    return WhatsAppConnectStatus(
      signupAvailable: map['signupAvailable'] == true,
      aiActive: map['aiActive'] == true,
      status: (map['status'] ?? 'none').toString(),
      phone: (map['phone'] ?? '').toString(),
      verifiedName: (map['verifiedName'] ?? '').toString(),
      nameStatus: (map['nameStatus'] ?? '').toString(),
      setupError: map['setupError'] as String?,
      paymentIssue: map['paymentIssue'] == true,
      templatesApproved: count('approved'),
      templatesPending: count('pending'),
      templatesRejected: count('rejected'),
      templatesTotal: count('total'),
    );
  }
}

abstract class WhatsAppConnectApi {
  Future<WhatsAppConnectStatus> status(String orgId);

  /// The browser page that runs Meta's signup (one-time link).
  Future<Uri> start(String orgId, {required bool coexistence});
  Future<void> disconnect(String orgId);
}

class WhatsAppConnectService implements WhatsAppConnectApi {
  WhatsAppConnectService({String? baseUrl, http.Client? client})
    : _base = (baseUrl ?? BookingAuthService.defaultBaseUrl).replaceAll(
        RegExp(r'/+$'),
        '',
      ),
      _client = client;

  final String _base;
  final http.Client? _client;

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, dynamic> body,
  ) async {
    final token = await FirebaseAuth.instance.currentUser?.getIdToken();
    if (token == null) throw StateError('Oturum açmanız gerekiyor.');
    final response = await (_client?.post ?? http.post)(
      Uri.parse('$_base$path'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode(body),
    ).timeout(const Duration(seconds: 30));
    Map<String, dynamic> decoded = const {};
    try {
      decoded = jsonDecode(response.body) as Map<String, dynamic>;
    } catch (_) {}
    if (response.statusCode == 200 && decoded['ok'] == true) return decoded;
    throw StateError(switch (decoded['error']) {
      'forbidden' ||
      'unauthorized' => 'Bu işlemi yalnızca kurum yöneticileri yapabilir.',
      'ai_addon_required' =>
        'WhatsApp bağlantısı için Mebs AI eklentisinin aktif olması gerekir.',
      'signup_unavailable' =>
        'WhatsApp bağlantısı şu an kullanılamıyor. Lütfen destek ekibimize yazın.',
      _ => 'İşlem tamamlanamadı. Lütfen tekrar deneyin.',
    });
  }

  @override
  Future<WhatsAppConnectStatus> status(String orgId) async =>
      WhatsAppConnectStatus.fromMap(
        await _post('/channels/whatsapp/status', {'orgId': orgId}),
      );

  @override
  Future<Uri> start(String orgId, {required bool coexistence}) async {
    final body = await _post('/channels/whatsapp/connect/start', {
      'orgId': orgId,
      'coexistence': coexistence,
    });
    return Uri.parse(body['url'] as String);
  }

  @override
  Future<void> disconnect(String orgId) async {
    await _post('/channels/whatsapp/disconnect', {'orgId': orgId});
  }
}
