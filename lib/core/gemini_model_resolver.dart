import 'package:cloud_firestore/cloud_firestore.dart';

class GeminiModelResolver {
  static const _settingsDocPath = 'sistem/ai_ayarlari';

  static const defaultTextModel = 'gemini-3.1-flash-lite-preview';
  static const defaultTtsModel = 'gemini-2.5-pro-preview-tts';

  static const _baseUrl = 'https://generativelanguage.googleapis.com/v1beta/models';

  static Future<String> resolveTextModel() async {
    final docData = await _readDocData();
    final model = _sanitize(
      (docData?['geminiTextModel'] ??
              docData?['textModel'] ??
              docData?['gemini_model'] ??
              '')
          .toString(),
    );
    return model.isEmpty ? defaultTextModel : model;
  }

  static Future<String> resolveTtsModel() async {
    final docData = await _readDocData();
    final model = _sanitize(
      (docData?['geminiTtsModel'] ??
              docData?['ttsModel'] ??
              docData?['gemini_tts_model'] ??
              '')
          .toString(),
    );
    return model.isEmpty ? defaultTtsModel : model;
  }

  static Future<String> resolveTextEndpoint() async {
    final model = await resolveTextModel();
    return '$_baseUrl/$model:generateContent';
  }

  static Future<String> resolveTtsEndpoint() async {
    final model = await resolveTtsModel();
    return '$_baseUrl/$model:generateContent';
  }

  static String _sanitize(String value) {
    var v = value.trim();
    if (v.isEmpty) return '';

    // Kullanıcı "models/..." girerse model kimliğine indir.
    if (v.startsWith('models/')) {
      v = v.substring('models/'.length).trim();
    }

    // Yaygın yazım hataları için normalize et.
    v = v.replaceAll('flash-light', 'flash-lite');
    v = v.replaceAll('Flash-Light', 'flash-lite');
    v = v.replaceAll('FLASH-LIGHT', 'flash-lite');

    // Endpoint parçası girildiyse model adını ayıkla.
    if (v.contains(':generateContent')) {
      v = v.split(':').first.trim();
    }
    if (v.contains('/')) {
      v = v.split('/').last.trim();
    }
    return v;
  }

  static Future<Map<String, dynamic>?> _readDocData() async {
    try {
      final doc =
          await FirebaseFirestore.instance.doc(_settingsDocPath).get();
      return doc.data();
    } catch (_) {
      return null;
    }
  }
}
