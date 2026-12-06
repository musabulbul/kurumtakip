import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import '../utils/service_templates.dart';
import 'phone_verification_service.dart';

class CatalogException implements Exception {
  const CatalogException(this.code);
  final String code;
  @override
  String toString() => switch (code) {
    'forbidden' => 'Katalogu yalnız Mebs platform yöneticileri düzenleyebilir.',
    'revision_conflict' =>
      'Katalog bu arada başka bir yerde değişti. Sayfayı yenileyip tekrar deneyin.',
    'invalid_request' =>
      'Katalogda geçersiz bir değer var. Boş ad, aynı adlı iki kayıt ya da 5–720 dışında süre olmadığından emin olun.',
    _ =>
      'Katalog işlemi tamamlanamadı. Bağlantınızı kontrol edip tekrar deneyin.',
  };
}

/// Reads and (for platform admins) saves the setup wizard's service catalog
/// on the Kurum Takip server, so catalog changes need no app release.
class ServiceCatalogService {
  ServiceCatalogService({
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

  Future<Map<String, dynamic>> _post(String path, Object body) async {
    final token = await _token();
    if (token == null || token.isEmpty) {
      throw const CatalogException('unauthorized');
    }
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
    Map<String, dynamic> data;
    try {
      data = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
    } catch (_) {
      data = const {};
    }
    if (r.statusCode != 200 || data['ok'] != true) {
      throw CatalogException((data['error'] ?? 'request_failed').toString());
    }
    return data;
  }

  static List<ServiceSector> _parse(Object? raw) => [
    for (final s in raw as List)
      ServiceSector.fromJson(Map<String, dynamic>.from(s as Map)),
  ];

  /// Loads the server copy into [ServiceCatalog]; keeps the built-in one
  /// when the server has none yet. Returns the catalog in use.
  Future<List<ServiceSector>> load() async {
    final data = await _post('/catalog/services', const {});
    ServiceCatalog.version = (data['version'] as num?)?.toInt() ?? 0;
    if (data['sectors'] is List) {
      ServiceCatalog.current = _parse(data['sectors']);
    }
    return ServiceCatalog.current;
  }

  /// Best effort before showing the catalog; failures keep the last copy.
  Future<void> refresh() async {
    try {
      await load().timeout(const Duration(seconds: 6));
    } catch (_) {}
  }

  Future<void> save(List<ServiceSector> sectors) async {
    final data = await _post('/catalog/services/save', {
      'expectedVersion': ServiceCatalog.version,
      'sectors': [for (final s in sectors) s.toJson()],
    });
    ServiceCatalog.version = (data['version'] as num).toInt();
    ServiceCatalog.current = _parse(data['sectors']);
  }

  void dispose() => _client.close();
}
