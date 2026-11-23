import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:http/http.dart' as http;
import '../models/org_public_profile.dart';
import '../models/org_service.dart';
import 'phone_verification_service.dart';

class OrgPublicService {
  OrgPublicService({
    FirebaseFirestore? firestore,
    http.Client? client,
    String? baseUrl,
  }) : _client = client,
       _baseUrl = baseUrl ?? SmsOtpPhoneVerificationService.defaultBaseUrl;
  final http.Client? _client;
  final String _baseUrl;
  final Map<String, Map<String, dynamic>> _cache = {};
  Future<Map<String, dynamic>> _load(Map<String, String> query) async {
    final key = jsonEncode(query);
    if (_cache.containsKey(key)) return _cache[key]!;
    final response = await (_client?.post ?? http.post)(
      Uri.parse('${_baseUrl.replaceAll(RegExp(r'/+$'), '')}/public/bootstrap'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(query),
    ).timeout(const Duration(seconds: 20));
    if (response.statusCode == 404) return {};
    if (response.statusCode != 200)
      throw Exception('Kurum bilgileri yüklenemedi. Lütfen tekrar deneyin.');
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    if (data['ok'] != true) throw Exception('Kurum bilgileri alınamadı.');
    _cache[key] = data;
    final profile = data['profile'] as Map<String, dynamic>;
    _cache[jsonEncode({'orgId': profile['id']})] = data;
    return data;
  }

  Future<OrgPublicProfile?> findBySlug(String slug) async {
    final data = await _load({'slug': slug.trim().toLowerCase()});
    if (data.isEmpty) return null;
    final profile = data['profile'] as Map<String, dynamic>;
    return OrgPublicProfile.fromMap(profile['id'] as String, profile);
  }

  Future<List<Map<String, dynamic>>> listMekanlar(String orgId) async {
    final data = await _load({'orgId': orgId});
    return (data['rooms'] as List? ?? [])
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList();
  }

  Future<List<OrgService>> listActiveServices(String orgId) async {
    final data = await _load({'orgId': orgId});
    return (data['services'] as List? ?? []).map((item) {
      final service = Map<String, dynamic>.from(item as Map);
      return OrgService.fromMap(service['id'] as String, service);
    }).toList();
  }
}
