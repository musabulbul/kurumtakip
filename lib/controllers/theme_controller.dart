import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/theme/admin_theme.dart';

class ThemeAccent {
  const ThemeAccent(this.id, this.name, this.color);
  final String id, name;
  final Color color;
}

/// Accent colours a user can choose. The first one is the Mebs brand colour.
const themeAccents = <ThemeAccent>[
  ThemeAccent('pembe', 'Mebs pembesi', mebsBrandPink),
  ThemeAccent('bordo', 'Bordo', Color(0xFF8E244D)),
  ThemeAccent('mor', 'Mor', Color(0xFF6A1B9A)),
  ThemeAccent('lacivert', 'Lacivert', Color(0xFF283593)),
  ThemeAccent('mavi', 'Mavi', Color(0xFF1565C0)),
  ThemeAccent('turkuaz', 'Turkuaz', Color(0xFF00838F)),
  ThemeAccent('yesil', 'Yeşil', Color(0xFF2E7D32)),
  ThemeAccent('turuncu', 'Turuncu', Color(0xFFE65100)),
  ThemeAccent('grafit', 'Grafit', Color(0xFF455A64)),
];

/// Per-user appearance: accent colour and light/dark/system mode.
/// Stored on the device for instant start-up and on the staff record
/// (`tema` field) so it follows the user to other devices.
class ThemeController extends GetxController {
  static const _accentKey = 'tema_renk', _modeKey = 'tema_mod';
  final accentId = themeAccents.first.id.obs;
  final mode = ThemeMode.light.obs;
  String? _userDocId;

  ThemeAccent get accent => themeAccents.firstWhere(
    (a) => a.id == accentId.value,
    orElse: () => themeAccents.first,
  );

  ThemeData get lightTheme => buildAdminTheme(seed: accent.color);
  ThemeData get darkTheme =>
      buildAdminTheme(seed: accent.color, brightness: Brightness.dark);

  static ThemeMode _parseMode(Object? v) => switch (v) {
    'koyu' => ThemeMode.dark,
    'sistem' => ThemeMode.system,
    _ => ThemeMode.light,
  };

  static String modeId(ThemeMode m) => switch (m) {
    ThemeMode.dark => 'koyu',
    ThemeMode.system => 'sistem',
    ThemeMode.light => 'acik',
  };

  @override
  void onInit() {
    super.onInit();
    _loadLocal();
  }

  Future<void> _loadLocal() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _apply(prefs.getString(_accentKey), prefs.getString(_modeKey));
    } catch (_) {
      // Defaults are fine when local storage is unavailable.
    }
  }

  void _apply(Object? accent, Object? modeValue) {
    if (accent is String && themeAccents.any((a) => a.id == accent)) {
      accentId.value = accent;
    }
    if (modeValue is String) mode.value = _parseMode(modeValue);
  }

  /// Applies the appearance saved on the signed-in user's staff record.
  void syncFromUser(Map<dynamic, dynamic> user, {String? userDocId}) {
    _userDocId = userDocId ?? _userDocId;
    final tema = user['tema'];
    if (tema is Map) _apply(tema['renk'], tema['mod']);
  }

  Future<void> choose({String? accent, ThemeMode? themeMode}) async {
    if (accent != null) accentId.value = accent;
    if (themeMode != null) mode.value = themeMode;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_accentKey, accentId.value);
      await prefs.setString(_modeKey, modeId(mode.value));
    } catch (_) {}
    final docId = _userDocId;
    if (docId == null || docId.isEmpty) return;
    try {
      await FirebaseFirestore.instance
          .collection('kullanicilar')
          .doc(docId)
          .update({
            'tema': {'renk': accentId.value, 'mod': modeId(mode.value)},
          });
    } catch (_) {
      // Saved locally; syncing to the account can fail offline.
    }
  }
}
