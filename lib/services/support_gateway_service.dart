import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

/// A screen the AI support assistant suggests opening. The app re-checks the
/// user's permissions before it opens anything.
class SupportScreenAction {
  const SupportScreenAction({
    required this.screen,
    required this.label,
    this.danisanId,
  });
  final String screen, label;
  final String? danisanId;
}

class SupportReply {
  const SupportReply({
    required this.text,
    this.actions = const [],
    this.simulated = false,
    this.model,
    this.duration,
  });
  final String text;
  final List<SupportScreenAction> actions;

  /// True when the platform runs its mock provider (no real AI model).
  final bool simulated;

  /// Platform model record that answered, and how long the answer took.
  final String? model;
  final Duration? duration;
}

/// A model a Mebs platform admin can pick when testing the assistant.
class SupportModelOption {
  const SupportModelOption(this.id, this.label);
  final String id, label;
}

/// Client for the Mebs AI platform support assistant (`/v1/support/*`).
///
/// The platform session token authorises the conversation; a fresh Firebase
/// ID token is sent with every request so the platform can re-check the staff
/// member and run read-only tools with the user's own permissions.
class SupportGatewayService {
  SupportGatewayService({
    required this.orgId,
    required this.token,
    http.Client? client,
    String? baseUrl,
  }) : _client = client ?? http.Client(),
       baseUrl =
           baseUrl ??
           const String.fromEnvironment(
             'AI_GATEWAY_BASE_URL',
             defaultValue: 'https://mebs-ai-platform.web.app',
           );
  final String orgId, baseUrl;
  final Future<String?> Function() token;
  final http.Client _client;
  String? _sessionId, _sessionToken, _mode, _modelId, _activeModel;
  List<SupportModelOption> _models = const [];

  /// Models offered to platform admins (empty for everyone else).
  List<SupportModelOption> get models => _models;

  /// The model the current session runs on, as reported by the platform.
  String? get activeModel => _activeModel;
  static final _modelKey = RegExp(r'^[a-z0-9][a-z0-9_-]{1,79}$');
  bool _busy = false, _disposed = false;
  static const appId = 'mebs-kurum-takip';
  static final _hex64 = RegExp(r'^[a-f0-9]{64}$');
  static final _screen = RegExp(r'^[a-z_]{1,40}$');
  static final _docId = RegExp(r'^[\w-]{1,128}$');
  bool get configured => baseUrl.isNotEmpty;

  Uri _uri(String path) {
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
    return Uri.parse(
      '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/v1/support/$path',
    );
  }

  Future<(int, Map<String, dynamic>)> _post(
    String path,
    Map<String, dynamic> body,
    String firebase, {
    String? session,
  }) async {
    final req = http.Request('POST', _uri(path))
      ..followRedirects = false
      ..headers.addAll({
        'Content-Type': 'application/json',
        'X-Firebase-Token': firebase,
        if (session != null) 'Authorization': 'Bearer $session',
      })
      ..body = jsonEncode(body);
    final response = await http.Response.fromStream(
      await _client.send(req).timeout(const Duration(seconds: 90)),
    ).timeout(const Duration(seconds: 90));
    Map<String, dynamic> data;
    try {
      // Decode as UTF-8 regardless of the charset header (Turkish text).
      data =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    } catch (_) {
      data = const {};
    }
    return (response.statusCode, data);
  }

  String _errorCode(Map<String, dynamic> data) {
    final error = data['error'];
    return error is Map && error['code'] is String
        ? error['code'] as String
        : '';
  }

  Never _fail(int status, Map<String, dynamic> data) {
    final code = _errorCode(data);
    throw StateError(switch (code) {
      'staff_unauthorized' =>
        'Destek için oturumunuz doğrulanamadı. Tekrar giriş yapın.',
      'assistant_not_enabled' =>
        'AI destek asistanı bu kurum için henüz açık değil.',
      'tenant_daily_limit' =>
        'Kurumunuzun bugünkü destek kullanım sınırı doldu.',
      'rate_limited' || 'session_message_limit' =>
        'Çok sık mesaj gönderildi. Biraz bekleyip tekrar deneyin.',
      'model_choice_forbidden' =>
        'Model seçimi yalnız Mebs yöneticilerine açık.',
      'model_unavailable' || 'model_pricing_or_key_missing' =>
        'Seçilen model şu anda kullanılamıyor (anahtar veya fiyat eksik olabilir).',
      'tenant_monthly_limit' =>
        'Kurumunuzun bu ayki destek kullanım sınırı doldu.',
      'app_budget_exceeded' || 'budget_exceeded' =>
        'Destek asistanının bütçe sınırına ulaşıldı. Daha sonra tekrar deneyin.',
      _ when status == 429 =>
        'Destek kullanım sınırına ulaşıldı. Daha sonra tekrar deneyin.',
      _ => 'Destek asistanına şu anda ulaşılamıyor.',
    });
  }

  Future<void> _open(String firebase) async {
    final (status, s) = await _post('sessions', {
      'tenantId': orgId,
      'appId': appId,
      if (_modelId != null) 'modelId': _modelId,
    }, firebase);
    if (status != 201) _fail(status, s);
    if (s['sessionId'] is! String ||
        s['sessionToken'] is! String ||
        !_hex64.hasMatch(s['sessionId'] as String) ||
        !_hex64.hasMatch(s['sessionToken'] as String) ||
        s['expiresAt'] is! num ||
        (s['expiresAt'] as num) <= DateTime.now().millisecondsSinceEpoch) {
      throw StateError('Destek oturumu oluşturulamadı.');
    }
    _sessionId = s['sessionId'] as String;
    _sessionToken = s['sessionToken'] as String;
    _mode = s['mode']?.toString();
    final model = s['model'];
    _activeModel = model is String && _modelKey.hasMatch(model) ? model : null;
    final list = s['models'];
    if (list is List) {
      _models = [
        for (final m in list)
          if (m is Map &&
              m['id'] is String &&
              _modelKey.hasMatch(m['id'] as String) &&
              m['label'] is String)
            SupportModelOption(m['id'] as String, m['label'] as String),
      ];
    }
  }

  /// Opens a session without sending a message, so a platform admin can see
  /// the model list before asking anything. Returns the offered models.
  Future<List<SupportModelOption>> loadModels() async {
    if (_disposed || _busy || !configured) return _models;
    _busy = true;
    try {
      final firebase = await token();
      if (firebase == null || firebase.isEmpty) return _models;
      if (_sessionId == null) await _open(firebase);
      return _models;
    } catch (_) {
      return _models;
    } finally {
      _busy = false;
    }
  }

  /// Switches the model for the next messages (platform admins only; the
  /// platform rejects it for anyone else). Starts a new platform session.
  void selectModel(String? modelId) {
    if (modelId != null && !_modelKey.hasMatch(modelId)) return;
    if (modelId == _modelId) return;
    _modelId = modelId;
    _sessionId = null;
    _sessionToken = null;
  }

  SupportReply _parse(Map<String, dynamic> data) {
    final message = data['message'];
    if (message is! Map || message['text'] is! String) {
      throw StateError('Destek yanıtı okunamadı.');
    }
    final actions = <SupportScreenAction>[];
    for (final a
        in (data['actions'] is List ? data['actions'] as List : const [])) {
      if (a is! Map || a['type'] != 'open_screen') continue;
      final screen = a['screen'], label = a['label'], id = a['danisanId'];
      if (screen is! String || !_screen.hasMatch(screen) || label is! String) {
        continue;
      }
      if (id != null && (id is! String || !_docId.hasMatch(id))) continue;
      actions.add(
        SupportScreenAction(
          screen: screen,
          label: label,
          danisanId: id as String?,
        ),
      );
    }
    final model = data['model'], ms = data['durationMs'];
    return SupportReply(
      text: message['text'] as String,
      actions: actions.take(4).toList(),
      simulated: _mode == 'mock',
      model: model is String && _modelKey.hasMatch(model) ? model : null,
      duration: ms is num && ms >= 0
          ? Duration(milliseconds: ms.round())
          : null,
    );
  }

  Future<SupportReply> send(String text) async {
    if (_disposed || _busy || text.trim().isEmpty || text.length > 2000) {
      throw StateError('Destek isteği gönderilemedi.');
    }
    if (!configured) {
      throw StateError('AI destek bağlantısı bu sürümde yapılandırılmamış.');
    }
    _busy = true;
    try {
      final firebase = await token();
      if (firebase == null || firebase.isEmpty) {
        throw StateError('Destek için giriş yapın.');
      }
      final body = {'text': text.trim(), 'clientMessageId': const Uuid().v4()};
      for (var attempt = 0; attempt < 2; attempt++) {
        if (_sessionId == null) await _open(firebase);
        if (_disposed) throw StateError('Destek oturumu kapatıldı.');
        final (status, data) = await _post(
          'messages',
          {...body, 'sessionId': _sessionId},
          firebase,
          session: _sessionToken,
        );
        if (status == 200) return _parse(data);
        final code = _errorCode(data);
        // An expired platform session is replaced once; the message was not run.
        if (status == 401 &&
            attempt == 0 &&
            ['invalid_session', 'session_closed'].contains(code)) {
          _sessionId = null;
          _sessionToken = null;
          continue;
        }
        _fail(status, data);
      }
      throw StateError('Destek oturumu oluşturulamadı.');
    } on StateError {
      rethrow;
    } catch (_) {
      throw StateError(
        'Destek asistanına ulaşılamadı. İstek otomatik tekrarlanmadı.',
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
