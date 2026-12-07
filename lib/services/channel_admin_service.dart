import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import 'phone_verification_service.dart';

/// Platform yöneticisi: WhatsApp / Instagram bağlantı talepleri
/// (server/channel_admin.js). Erişim anahtarları yalnızca yazılır, geri okunmaz.
class ChannelAdminService {
  ChannelAdminService({String? baseUrl, http.Client? client})
    : _base = (baseUrl ?? BookingAuthService.defaultBaseUrl).replaceAll(
        RegExp(r'/+$'),
        '',
      ),
      _client = client;

  final String _base;
  final http.Client? _client;

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, dynamic> body, {
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final token = await FirebaseAuth.instance.currentUser?.getIdToken();
    if (token == null) throw StateError('Oturum açmanız gerekiyor.');
    final response = await (_client?.post ?? http.post)(
      Uri.parse('$_base$path'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode(body),
    ).timeout(timeout);
    Map<String, dynamic> decoded = const {};
    try {
      decoded = jsonDecode(response.body) as Map<String, dynamic>;
    } catch (_) {}
    if (response.statusCode == 200 && decoded['ok'] == true) return decoded;
    final detail = (decoded['detail'] as String?)?.trim();
    throw StateError(switch (decoded['error']) {
      'forbidden' ||
      'unauthorized' => 'Bu ekran yalnızca platform yöneticilerine açıktır.',
      'whatsapp_credentials_missing' =>
        'Bağlamak için numara kimliği (Phone number ID) ve erişim anahtarı gerekir.',
      'waba_missing' =>
        'Önce WhatsApp Business hesap kimliğini (WABA ID) girin.',
      'invalid_phone' => 'Geçerli bir cep telefonu numarası girin.',
      'invalid_request' =>
        'Girilen bilgiler geçersiz. Kimlikler yalnızca rakamdan, uygulama sırrı 32 karakterden oluşur.',
      'not_found' => 'Kurum bulunamadı.',
      'whatsapp_api_error' =>
        'Meta isteği reddetti${detail == null || detail.isEmpty ? '' : ': $detail'}',
      _ => 'İşlem tamamlanamadı. Lütfen tekrar deneyin.',
    });
  }

  Future<List<ChannelRequest>> list() async {
    final body = await _post('/admin/channels/list', const {});
    return (body['items'] as List? ?? const [])
        .map(
          (item) =>
              ChannelRequest.fromMap(Map<String, dynamic>.from(item as Map)),
        )
        .toList();
  }

  Future<void> update({
    required String orgId,
    required String channel,
    required String status,
    String? phone,
    String? username,
    String? phoneNumberId,
    String? wabaId,
    String? accessToken,
    String? appSecret,
  }) async {
    await _post('/admin/channels/update', {
      'orgId': orgId,
      'channel': channel,
      'status': status,
      if (phone != null) 'phone': phone,
      if (username != null) 'username': username,
      if (phoneNumberId != null) 'phoneNumberId': phoneNumberId,
      if (wabaId != null) 'wabaId': wabaId,
      if (accessToken != null && accessToken.isNotEmpty)
        'accessToken': accessToken,
      if (appSecret != null && appSecret.isNotEmpty) 'appSecret': appSecret,
    });
  }

  Future<List<Map<String, dynamic>>> uploadTemplates(String orgId) async {
    final body = await _post('/admin/channels/templates/upload', {
      'orgId': orgId,
    }, timeout: const Duration(seconds: 60));
    return (body['results'] as List? ?? const [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  Future<List<Map<String, dynamic>>> templateStatuses(String orgId) async {
    final body = await _post('/admin/channels/templates/status', {
      'orgId': orgId,
    });
    return (body['templates'] as List? ?? const [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  Future<void> sendTest(String orgId, String phone) async {
    await _post('/admin/channels/test', {'orgId': orgId, 'phone': phone});
  }
}

class ChannelState {
  const ChannelState({
    required this.status,
    this.label = '',
    this.requestedAt,
    this.connectedAt,
  });

  final String status;
  final String label;
  final DateTime? requestedAt;
  final DateTime? connectedAt;
}

class ChannelRequest {
  const ChannelRequest({
    required this.orgId,
    required this.orgName,
    required this.aiActive,
    required this.whatsapp,
    required this.instagram,
    required this.phoneNumberId,
    required this.wabaId,
    required this.hasToken,
    required this.ownToken,
    this.hasAppSecret = false,
    this.setupError,
    this.selfService = false,
    this.ownAppSecret = false,
  });

  final String orgId;
  final String orgName;
  final bool aiActive;
  final ChannelState whatsapp;
  final ChannelState instagram;
  final String phoneNumberId;
  final String wabaId;
  final bool hasToken;
  final bool ownToken;
  final bool hasAppSecret;

  /// Meta's reason when the organization's own signup did not finish.
  final String? setupError;

  /// Connected by the organization itself (Meta Embedded Signup).
  final bool selfService;
  final bool ownAppSecret;

  bool get waiting =>
      whatsapp.status == 'requested' || instagram.status == 'requested';

  factory ChannelRequest.fromMap(Map<String, dynamic> map) {
    final wa = Map<String, dynamic>.from(map['whatsapp'] as Map? ?? const {});
    final ig = Map<String, dynamic>.from(map['instagram'] as Map? ?? const {});
    DateTime? date(dynamic v) =>
        DateTime.tryParse(v?.toString() ?? '')?.toLocal();
    return ChannelRequest(
      orgId: map['orgId'].toString(),
      orgName: (map['orgName'] ?? '').toString(),
      aiActive: map['aiActive'] == true,
      whatsapp: ChannelState(
        status: (wa['status'] ?? 'none').toString(),
        label: (wa['phone'] ?? '').toString(),
        requestedAt: date(wa['requestedAt']),
        connectedAt: date(wa['connectedAt']),
      ),
      instagram: ChannelState(
        status: (ig['status'] ?? 'none').toString(),
        label: (ig['username'] ?? '').toString(),
        requestedAt: date(ig['requestedAt']),
        connectedAt: date(ig['connectedAt']),
      ),
      phoneNumberId: (wa['phoneNumberId'] ?? '').toString(),
      wabaId: (wa['wabaId'] ?? '').toString(),
      hasToken: wa['hasToken'] == true,
      ownToken: wa['ownToken'] == true,
      hasAppSecret: wa['hasAppSecret'] == true,
      setupError: wa['setupError'] as String?,
      selfService: wa['selfService'] == true,
      ownAppSecret: wa['ownAppSecret'] == true,
    );
  }
}
