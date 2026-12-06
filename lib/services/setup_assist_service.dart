import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import '../utils/price_list_parser.dart';

/// What the assistant understood from the manager's own description.
/// Every value is a suggestion: the wizard fills its fields and the manager
/// still reviews and saves each step.
class SetupSuggestion {
  const SetupSuggestion({
    this.profile = const {},
    this.hours = const {},
    this.rooms = const [],
    this.services = const [],
  });

  /// Only fields that were mentioned (kurumadi, kurumturu, il, ilce,
  /// hizmetGrubu, danisanTerimi).
  final Map<String, String> profile;

  /// Day "1".."7" → {isOpen, windows: [{start, end}]}, mentioned days only.
  final Map<String, Map<String, dynamic>> hours;
  final List<String> rooms;
  final List<PriceRow> services;

  bool get isEmpty =>
      profile.isEmpty && hours.isEmpty && rooms.isEmpty && services.isEmpty;

  factory SetupSuggestion.fromJson(Map<String, dynamic> m) {
    final profile = <String, String>{};
    final p = m['profile'];
    if (p is Map) {
      for (final e in p.entries) {
        final v = e.value;
        if (v is String && v.trim().isNotEmpty) profile['${e.key}'] = v.trim();
      }
    }
    final hours = <String, Map<String, dynamic>>{};
    for (final d in (m['hours'] is List ? m['hours'] as List : const [])) {
      if (d is! Map || d['day'] is! int || d['isOpen'] is! bool) continue;
      final open = d['isOpen'] == true;
      hours['${d['day']}'] = {
        'isOpen': open,
        'windows': [
          {
            'start': open ? d['start'] : '09:00',
            'end': open ? d['end'] : '18:00',
          },
        ],
      };
    }
    return SetupSuggestion(
      profile: profile,
      hours: hours,
      rooms: [
        for (final r in (m['rooms'] is List ? m['rooms'] as List : const []))
          if (r is String && r.trim().isNotEmpty) r.trim(),
      ],
      services: [
        for (final s
            in (m['services'] is List ? m['services'] as List : const []))
          if (s is Map) PriceRow.fromJson(Map<String, dynamic>.from(s)),
      ].where((r) => r.name.isNotEmpty).toList(),
    );
  }
}

/// Client for the AI platform's onboarding assistant.
class SetupAssistService {
  SetupAssistService({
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

  Future<Map<String, dynamic>> _post(Map<String, dynamic> body) async {
    final base = Uri.parse(baseUrl);
    if (base.scheme != 'https' &&
        !(base.scheme == 'http' &&
            ['localhost', '127.0.0.1'].contains(base.host))) {
      throw const PriceImportException('setup_assist_not_configured');
    }
    final token = await _token();
    if (token == null || token.isEmpty) {
      throw const PriceImportException('staff_unauthorized');
    }
    final req =
        http.Request(
            'POST',
            Uri.parse(
              '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/v1/support/setup-assist',
            ),
          )
          ..followRedirects = false
          ..headers.addAll({
            'Content-Type': 'application/json',
            'X-Firebase-Token': token,
          })
          ..body = jsonEncode({'tenantId': orgId, ...body});
    final http.Response r;
    try {
      r = await http.Response.fromStream(
        await _client.send(req).timeout(const Duration(seconds: 60)),
      ).timeout(const Duration(seconds: 60));
    } catch (_) {
      throw const PriceImportException('assist_failed');
    }
    Map<String, dynamic> data;
    try {
      data = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
    } catch (_) {
      data = const {};
    }
    if (r.statusCode != 200) {
      final error = data['error'];
      final code = error is Map && error['code'] is String
          ? error['code'] as String
          : '';
      // Model and network problems share one message; limits and
      // permissions keep their own.
      throw PriceImportException(
        code.startsWith('setup_assist_') || code == 'staff_unauthorized'
            ? code
            : 'assist_failed',
      );
    }
    return data;
  }

  /// Typical services for [businessType], unticked and without prices.
  Future<List<PriceRow>> suggestServices(String businessType) async {
    final data = await _post({
      'kind': 'services',
      'businessType': businessType.trim(),
    });
    final rows = SetupSuggestion.fromJson({
      'services': data['services'],
    }).services;
    if (rows.isEmpty) throw const PriceImportException('no_suggestions');
    for (final r in rows) {
      r.selected = false;
    }
    return rows;
  }

  Future<SetupSuggestion> describe(String text) async {
    final s = SetupSuggestion.fromJson(
      await _post({'kind': 'describe', 'text': text.trim()}),
    );
    if (s.isEmpty) throw const PriceImportException('nothing_understood');
    return s;
  }

  void dispose() => _client.close();
}
