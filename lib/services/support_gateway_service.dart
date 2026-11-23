import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

class SupportGatewayService {
  SupportGatewayService({
    required this.orgId,
    required this.token,
    http.Client? client,
    String? baseUrl,
  }) : _client = client ?? http.Client(),
       baseUrl = baseUrl ?? const String.fromEnvironment('AI_GATEWAY_BASE_URL');
  final String orgId, baseUrl;
  final Future<String?> Function() token;
  final http.Client _client;
  String? _sessionId, _sessionToken;
  bool _busy = false, _disposed = false;
  static const appId = 'mebs-kurum-takip';
  bool get configured => baseUrl.isNotEmpty;

  Future<Map<String, dynamic>> _request(
    String path,
    Map<String, dynamic> body,
    String auth, {
    String? firebase,
  }) async {
    final base = Uri.parse(baseUrl);
    if (base.scheme != 'https' &&
        !(base.scheme == 'http' &&
            ['localhost', '127.0.0.1'].contains(base.host))) {
      throw StateError('Destek bağlantısı güvenli biçimde yapılandırılmamış.');
    }
    if (base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment ||
        !['', '/'].contains(base.path)) {
      throw StateError('Destek bağlantı adresi geçersiz.');
    }
    final req =
        http.Request(
            'POST',
            Uri.parse(
              '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/v1/gateway/$path',
            ),
          )
          ..followRedirects = false
          ..headers.addAll({
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $auth',
            if (firebase != null) 'X-Firebase-Token': firebase,
          })
          ..body = jsonEncode(body);
    final response = await http.Response.fromStream(
      await _client.send(req).timeout(const Duration(seconds: 45)),
    ).timeout(const Duration(seconds: 45));
    if (response.statusCode == 401 || response.statusCode == 403) {
      _sessionId = null;
      _sessionToken = null;
      throw StateError('Destek oturumu doğrulanamadı. Tekrar giriş yapın.');
    }
    if (response.statusCode != 200 && response.statusCode != 201)
      throw StateError(
        response.statusCode == 429
            ? 'Destek kullanım sınırına ulaşıldı. Daha sonra tekrar deneyin.'
            : 'Merkezi desteğe şu anda ulaşılamıyor. Kullanım rehberi ile devam edebilirsiniz.',
      );
    try {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } catch (_) {
      throw StateError(
        'Destek yanıtı okunamadı. Kullanım rehberi ile devam edebilirsiniz.',
      );
    }
  }

  Future<Map<String, dynamic>> send(String text) async {
    if (_disposed || _busy || text.trim().isEmpty || text.length > 2000)
      throw StateError('Destek isteği gönderilemedi.');
    if (!configured)
      throw StateError(
        'Merkezi destek bağlantısı bu sürümde etkin değil. Kullanım rehberini kullanabilirsiniz.',
      );
    _busy = true;
    try {
      final jwt = await token();
      if (jwt == null || jwt.isEmpty)
        throw StateError('Destek için giriş yapın.');
      if (_sessionId == null) {
        final session = await _request('sessions', {
          'appId': appId,
          'agent': 'support',
          'tenantId': orgId,
        }, jwt);
        if (_disposed) throw StateError('Destek oturumu kapatıldı.');
        if (session['appId'] != appId ||
            session['agent'] != 'support' ||
            session['mode'] != 'approved-guide' ||
            session['sessionId'] is! String ||
            session['sessionToken'] is! String ||
            !RegExp(
              r'^[a-f0-9]{64}$',
            ).hasMatch(session['sessionId'] as String) ||
            !RegExp(
              r'^[a-f0-9]{64}$',
            ).hasMatch(session['sessionToken'] as String) ||
            session['expiresAt'] is! num ||
            (session['expiresAt'] as num) <=
                DateTime.now().millisecondsSinceEpoch) {
          throw StateError('Destek oturumu oluşturulamadı.');
        }
        _sessionId = session['sessionId'] as String;
        _sessionToken = session['sessionToken'] as String;
      }
      final result = await _request(
        'messages',
        {
          'appId': appId,
          'sessionId': _sessionId,
          'text': text.trim(),
          'clientMessageId': const Uuid().v4(),
        },
        _sessionToken!,
        firebase: jwt,
      );
      if (_disposed) throw StateError('Destek oturumu kapatıldı.');
      return result;
    } catch (e) {
      if (e is StateError) rethrow;
      throw StateError(
        'Merkezi desteğe ulaşılamadı. İstek otomatik tekrarlanmadı; kullanım rehberini kullanabilirsiniz.',
      );
    } finally {
      _busy = false;
    }
  }

  void dispose() {
    _disposed = true;
    _sessionId = null;
    _sessionToken = null;
    _client.close();
  }
}
