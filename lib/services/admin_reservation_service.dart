import 'dart:convert';
import 'package:kurum_takip/utils/org_terms.dart';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'pending_booking_request_store.dart';

class AdminReservationService {
  AdminReservationService({
    http.Client? client,
    Future<String?> Function()? tokenProvider,
    String? baseUrl,
  }) : _client = client,
       _tokenProvider = tokenProvider,
       _baseUrl = baseUrl;

  final http.Client? _client;
  final Future<String?> Function()? _tokenProvider;
  final String? _baseUrl;
  /// Sunucu yanıtı döner; `notified == true` ise müşteriye WhatsApp mesajı
  /// arka planda gönderilmiştir (AI eklentisi + bağlı numara).
  Future<Map<String, dynamic>> save({
    required String orgId,
    required String customerId,
    required String reservationId,
    required bool update,
    required Map<String, dynamic> payload,
    bool directPackage = false,
    bool materialsOnly = false,
    String? action,
    bool notify = false,
  }) async {
    const configured = String.fromEnvironment('BOOKING_API_BASE_URL');
    const notification = String.fromEnvironment('NOTIFICATION_URL');
    const sms = String.fromEnvironment(
      'SMS_SERVICE_URL',
      defaultValue:
          'https://whatsapp-service-694457330631.europe-west1.run.app',
    );
    final baseUrl =
        _baseUrl ??
        (configured.isNotEmpty
            ? configured
            : notification.isNotEmpty
            ? notification
            : sms);
    final token = _tokenProvider != null
        ? await _tokenProvider()
        : await FirebaseAuth.instance.currentUser?.getIdToken();
    if (token == null) throw StateError('Oturum açmanız gerekiyor.');
    final data = Map<String, dynamic>.from(payload)
      ..remove('createdAt')
      ..remove('updatedAt')
      ..remove('completedAt');
    final date = data['date'];
    if (date is Timestamp) {
      data['date'] = date.toDate().toUtc().toIso8601String();
    }
    final endpoint =
        '${baseUrl.replaceAll(RegExp(r'/+$'), '')}${action != null
            ? '/admin/reservations/action'
            : directPackage
            ? '/admin/packages/use'
            : materialsOnly
            ? '/admin/reservations/materials'
            : '/admin/reservations/save'}';
    final request = <String, dynamic>{
      'orgId': orgId,
      'customerId': customerId,
      'payload': data,
      if (action != null) 'action': action,
      if (!directPackage) 'reservationId': reservationId,
      if (!directPackage) 'mode': update ? 'update' : 'create',
      if (notify) 'notify': true,
    };
    final store = PendingBookingRequestStore();
    final requestId = directPackage
        ? await store.getOrCreate(endpoint, request)
        : null;
    final response = await (_client?.post ?? http.post)(
      Uri.parse(endpoint),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode({
        ...request,
        if (requestId != null) 'requestId': requestId,
      }),
    ).timeout(const Duration(seconds: 20));
    Map<String, dynamic> body = {};
    try {
      body = jsonDecode(response.body) as Map<String, dynamic>;
    } catch (_) {}
    if (response.statusCode == 200 && body['ok'] == true) {
      if (directPackage) {
        try {
          await store.complete(endpoint, request);
        } catch (_) {}
      }
      return body;
    }
    throw StateError(switch (body['error']) {
      'package_unavailable' =>
        'Paketin kullanılabilir seansı yok veya diğer randevulara ayrılmış.',
      'forbidden' => 'Bu kurumda randevu kaydetme yetkiniz yok.',
      'reservation_conflict' =>
        'Randevu değişmiş veya artık mevcut değil. Listeyi yenileyin.',
      'request_conflict' =>
        'İşlem isteği değişmiş. Bilgilerinizi kontrol edin.',
      'invalid_assignment' =>
        '${Terms.one}, mekan veya personel bilgileri geçersiz.',
      'operation_completed' =>
        'İşlemi tamamlanmış randevu değiştirilemez.',
      'slot_taken' => 'Bu saatte o odada başka bir randevu veya kapalı saat var.',
      'staff_busy' => 'Personelin bu saatte başka bir randevusu var.',
      'invalid_material' =>
        'Seçilen malzeme artık mevcut değil. Listeyi yenileyin.',
      _ => 'Randevu sunucuda kaydedilemedi. Lütfen tekrar deneyin.',
    });
  }
}
