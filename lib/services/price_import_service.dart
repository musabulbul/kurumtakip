import 'dart:convert';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import '../utils/price_list_parser.dart';

/// Sends a price-list photo to the Mebs AI platform, which reads it and
/// returns rows. Nothing is saved: the manager reviews the rows first.
class PriceImportService {
  PriceImportService({
    required this.orgId,
    http.Client? client,
    String? baseUrl,
    Future<String?> Function()? token,
  }) : _client = client ?? http.Client(),
       baseUrl =
           baseUrl ??
           const String.fromEnvironment(
             'AI_GATEWAY_BASE_URL',
             defaultValue: 'https://mebs-ai-platform.web.app',
           ),
       _token =
           token ??
           (() async => FirebaseAuth.instance.currentUser?.getIdToken());
  final String orgId, baseUrl;
  final http.Client _client;
  final Future<String?> Function() _token;

  Uri _uri() {
    final base = Uri.parse(baseUrl);
    if (base.scheme != 'https' &&
        !(base.scheme == 'http' &&
            ['localhost', '127.0.0.1'].contains(base.host))) {
      throw const PriceImportException('price_import_not_configured');
    }
    return Uri.parse(
      '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/v1/support/price-import',
    ).replace(queryParameters: {'tenantId': orgId});
  }

  Future<List<PriceRow>> readPhoto(Uint8List bytes) async {
    if (bytes.isEmpty || bytes.length > maxImageBytes) {
      throw const PriceImportException('file_too_large');
    }
    final type = imageMediaType(bytes);
    if (type == null) throw const PriceImportException('unsupported_file_type');
    final token = await _token();
    if (token == null || token.isEmpty) {
      throw const PriceImportException('staff_unauthorized');
    }
    final req = http.Request('POST', _uri())
      ..followRedirects = false
      ..headers.addAll({'Content-Type': type, 'X-Firebase-Token': token})
      ..bodyBytes = bytes;
    final http.Response r;
    try {
      r = await http.Response.fromStream(
        await _client.send(req).timeout(const Duration(seconds: 90)),
      ).timeout(const Duration(seconds: 90));
    } catch (_) {
      throw const PriceImportException('request_failed');
    }
    Map<String, dynamic> data;
    try {
      data = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
    } catch (_) {
      data = const {};
    }
    if (r.statusCode != 200) {
      final error = data['error'];
      throw PriceImportException(
        error is Map && error['code'] is String
            ? error['code'] as String
            : r.statusCode == 413
            ? 'file_too_large'
            : 'request_failed',
      );
    }
    final rows = data['rows'];
    if (rows is! List) throw const PriceImportException('ai_incomplete');
    final parsed = rows
        .whereType<Map>()
        .map((m) => PriceRow.fromJson(Map<String, dynamic>.from(m)))
        .where((r) => r.name.isNotEmpty)
        .take(maxImportRows)
        .toList();
    if (parsed.isEmpty) throw const PriceImportException('no_rows');
    return parsed;
  }

  void dispose() => _client.close();
}
