import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

class PendingBookingRequestStore {
  String _key(String endpoint, Map<String, dynamic> payload) =>
      'pending_booking_${sha256.convert(utf8.encode(jsonEncode([endpoint, payload])))}';

  Future<String> getOrCreate(
    String endpoint,
    Map<String, dynamic> payload,
  ) async {
    final preferences = await SharedPreferences.getInstance();
    final key = _key(endpoint, payload);
    final existing = preferences.getString(key);
    if (existing != null && existing.isNotEmpty) return existing;
    final id = const Uuid().v4();
    if (!await preferences.setString(key, id)) {
      throw StateError(
        'Rezervasyon isteği güvenli tekrar deneme için saklanamadı.',
      );
    }
    return id;
  }

  Future<void> complete(String endpoint, Map<String, dynamic> payload) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_key(endpoint, payload));
  }
}
