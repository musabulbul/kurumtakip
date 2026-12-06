import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:http/http.dart' as http;
import 'pending_booking_request_store.dart';

import 'org_public_service.dart';
import 'phone_verification_service.dart';
import '../models/booking_models.dart';
import '../models/booking_settings.dart';
import '../models/org_service.dart';

class BookingApiService {
  BookingApiService({
    FirebaseFirestore? firestore,
    String? baseUrl,
    String? notifUrl,
    http.Client? client,
  }) : _client = client,
       _baseUrl =
           baseUrl ?? const String.fromEnvironment('BOOKING_API_BASE_URL'),
       _notifUrl = notifUrl ?? backendBaseUrl;

  final http.Client? _client;
  final String _baseUrl;

  /// Backend bildirim servisi URL'i (NOTIFICATION_URL dart-define ile verilir).
  final String _notifUrl;

  String? _customerSessionToken;
  String? _customerSessionBaseUrl;
  final PendingBookingRequestStore _pendingBookingRequests =
      PendingBookingRequestStore();

  void setCustomerSession({required String token, required String baseUrl}) {
    _customerSessionToken = token;
    _customerSessionBaseUrl = baseUrl.replaceAll(RegExp(r'/+$'), '');
  }

  void clearCustomerSession() {
    _customerSessionToken = null;
    _customerSessionBaseUrl = null;
  }

  Future<void> cancelBooking(String orgId, String reservationId) async {
    if (_customerSessionToken == null)
      throw StateError('Telefon doğrulaması gerekiyor.');
    final response = await (_client?.post ?? http.post)(
      Uri.parse('$_customerSessionBaseUrl/booking/cancel'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $_customerSessionToken',
      },
      body: jsonEncode({'orgId': orgId, 'reservationId': reservationId}),
    ).timeout(const Duration(seconds: 15));
    if (response.statusCode == 409)
      throw Exception(
        'Online iptal süresi geçti. Randevuyu iptal etmek için kurumu arayın.',
      );
    if (response.statusCode != 200)
      throw Exception('Randevu iptal edilemedi. Kurumla iletişime geçin.');
  }

  Future<dynamic> _customerRecords(
    String orgId,
    String customerId,
    String kind,
  ) async {
    final response = await http
        .post(
          Uri.parse('$_customerSessionBaseUrl/booking/customer-records'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $_customerSessionToken',
          },
          body: jsonEncode({
            'orgId': orgId,
            'customerId': customerId,
            'kind': kind,
          }),
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw Exception('Bilgiler alınamadı. Telefonunuzu tekrar doğrulayın.');
    }
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    if (body['ok'] != true) throw Exception('Bilgiler alınamadı.');
    return body['records'];
  }

  // Session-level cache: key = "{orgId}_{serviceId}_{yyyy-MM-dd}"
  final Map<String, List<BookingSlot>> _cache = {};

  /// Randevu oluşturulduktan sonra ilgili günün cache'ini temizler.
  void invalidateCacheForDate(String orgId, DateTime date) {
    final dateStr =
        '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    _cache.removeWhere(
      (key, _) => key.startsWith('${orgId}_') && key.endsWith('_$dateStr'),
    );
  }

  Future<List<BookingSlot>> fetchAvailability({
    required AvailabilityQuery query,
    required BookingSettings settings,
    required WorkingHours workingHours,
    required OrgService service,
  }) async {
    final base = _baseUrl.isNotEmpty
        ? _baseUrl
        : BookingAuthService.defaultBaseUrl;
    final response = await (_client?.post ?? http.post)(
      Uri.parse('${base.replaceAll(RegExp(r'/+$'), '')}/booking/availability'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(query.toApiPayload()),
    ).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200)
      throw Exception('Müsait saatler alınamadı. Lütfen tekrar deneyin.');
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    return (body['slots'] as List? ?? [])
        .map(
          (item) => BookingSlot.fromMap(Map<String, dynamic>.from(item as Map)),
        )
        .toList();
  }

  Future<String> createBooking(BookingDraft draft) async {
    final payload = draft.toApiPayload();
    final bookingUrl =
        _customerSessionBaseUrl ?? (_baseUrl.isNotEmpty ? _baseUrl : _notifUrl);
    if (bookingUrl.isEmpty) {
      throw Exception(
        'Randevu servisi yapılandırılmamış. Kurumla iletişime geçin.',
      );
    }
    final endpoint =
        '${bookingUrl.replaceAll(RegExp(r'/+$'), '')}/booking/create';
    final requestId = await _pendingBookingRequests.getOrCreate(
      endpoint,
      payload,
    );
    late final http.Response response;
    try {
      response = await (_client?.post ?? http.post)(
        Uri.parse(
          '${bookingUrl.replaceAll(RegExp(r'/+$'), '')}/booking/create',
        ),
        headers: {
          'Content-Type': 'application/json',
          if (_customerSessionToken != null)
            'Authorization': 'Bearer $_customerSessionToken',
        },
        body: jsonEncode({...payload, 'requestId': requestId}),
      ).timeout(const Duration(seconds: 20));
    } catch (_) {
      throw Exception('Randevu servisine ulaşılamadı. Lütfen tekrar deneyin.');
    }

    Map<String, dynamic> decoded = const {};
    try {
      final raw = jsonDecode(response.body);
      if (raw is Map<String, dynamic>) decoded = raw;
    } catch (_) {}
    if (response.statusCode >= 200 &&
        response.statusCode < 300 &&
        decoded['ok'] == true &&
        decoded['bookingId'] is String) {
      // A cleanup failure must not turn a confirmed reservation into a failure.
      try {
        await _pendingBookingRequests.complete(endpoint, payload);
      } catch (_) {}
      return decoded['bookingId'] as String;
    }
    final code = (decoded['error'] as String?)?.trim() ?? '';
    if (code == 'service_not_allowed') {
      throw Exception(
        (decoded['message'] as String?)?.trim().isNotEmpty == true
            ? decoded['message'] as String
            : 'Bu hizmeti online randevuyla alamazsınız.',
      );
    }
    throw switch (code) {
      'staff_unavailable' => Exception(
        'Seçilen personel bu tarihte izinli, pasif veya çalışma saatleri dışında.',
      ),
      'package_unavailable' => Exception(
        'Paket bu hizmet veya tarih için kullanılamıyor; kalan seansınızı kontrol edin.',
      ),
      'service_unavailable' => Exception(
        'Seçilen hizmet artık online randevuya açık değil.',
      ),
      'invalid_duration' => Exception(
        'Hizmet süresi değişmiş. Lütfen saati yeniden seçin.',
      ),
      'invalid_assignment' => Exception(
        'Seçilen personel veya mekan bu hizmete uygun değil.',
      ),
      'outside_working_hours' => Exception(
        'Seçilen saat kurumun çalışma saatleri dışında.',
      ),
      'request_conflict' => Exception(
        'Randevu isteği değişmiş. Bilgilerinizi kontrol edip tekrar deneyin.',
      ),
      'session_expired_or_invalid' => Exception(
        'Oturumunuz geçersiz veya süresi dolmuş. Telefonunuzu tekrar doğrulayın.',
      ),
      'slot_not_available' => Exception(
        'Seçtiğiniz saat artık uygun değil. Lütfen farklı bir saat seçin.',
      ),
      'too_close_to_now' => Exception(
        'Bu saat için minimum bekleme süresi nedeniyle randevu alınamıyor.',
      ),
      'too_far_in_future' => Exception(
        'Seçilen tarih kurumun izin verdiği aralığın dışında.',
      ),
      'booking_closed' => Exception('Online randevu şu anda kapalı.'),
      'org_not_found' => Exception('Kurum bilgisi bulunamadı.'),
      'invalid_request' => Exception('Randevu bilgileri eksik veya hatalı.'),
      _ => Exception('Randevu doğrulanamadı. Lütfen tekrar deneyin.'),
    };
  }

  Future<List<Map<String, dynamic>>> fetchStaffForService({
    required String orgId,
    required List<String> personelIds,
  }) async {
    final services = await OrgPublicService().listActiveServices(orgId);
    final people = <String, Map<String, dynamic>>{};
    for (final service in services) {
      for (final person in service.personelBilgi) {
        final id = person['id']?.toString() ?? '';
        if (personelIds.contains(id))
          people[id] = {
            'id': id,
            'adi': person['ad'] ?? '',
            'soyadi': '',
            'kisaad': person['ad'] ?? '',
          };
      }
    }
    return people.values.toList();
  }

  /// Danışanın aktif paketlerini getirir.
  Future<List<CustomerPackage>> fetchCustomerPackages({
    required String orgId,
    required String customerId,
  }) async {
    if (orgId.isEmpty || customerId.isEmpty) return const [];
    if (_customerSessionToken != null) {
      final records =
          await _customerRecords(orgId, customerId, 'packages') as List;
      return records
          .map((item) {
            final data = Map<String, dynamic>.from(item as Map);
            if (data['bitisTarihi'] is String) {
              data['bitisTarihi'] = DateTime.tryParse(
                data['bitisTarihi'] as String,
              );
            }
            return CustomerPackage.fromMap(data['id'] as String, data);
          })
          .where((package) => package.islemler.isNotEmpty)
          .toList();
    }
    throw StateError('Telefon doğrulaması gerekiyor.');
  }

  /// Girişten sonra müşterinin alamayacağı online hizmetler: {hizmetId: neden}.
  Future<Map<String, String>> fetchBlockedServices({
    required String orgId,
    required String customerId,
  }) async {
    if (_customerSessionToken == null) return const {};
    final response = await http
        .post(
          Uri.parse('$_customerSessionBaseUrl/booking/eligibility'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $_customerSessionToken',
          },
          body: jsonEncode({'orgId': orgId, 'customerId': customerId}),
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) return const {};
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final blocked = body['blocked'];
    if (blocked is! Map) return const {};
    return {
      for (final entry in blocked.entries)
        entry.key.toString(): ((entry.value as Map?)?['message'] ?? '')
            .toString(),
    };
  }

  /// Danışanın geçmiş randevularını getirir (en yeni 10 tanesi).
  Future<List<Map<String, dynamic>>> fetchPastReservations({
    required String orgId,
    required String customerId,
  }) async {
    if (orgId.isEmpty || customerId.isEmpty) return const [];
    if (_customerSessionToken != null) {
      final records =
          await _customerRecords(orgId, customerId, 'reservations') as List;
      return records.map((item) {
        final data = Map<String, dynamic>.from(item as Map);
        final date = DateTime.tryParse(data['date']?.toString() ?? '');
        if (date != null) data['date'] = Timestamp.fromDate(date);
        return data;
      }).toList();
    }
    throw StateError('Telefon doğrulaması gerekiyor.');
  }

  Future<List<AccountStatementEntry>> fetchAccountStatement({
    required String orgId,
    required String customerId,
  }) async {
    if (orgId.isEmpty || customerId.isEmpty) return const [];
    if (_customerSessionToken == null)
      throw StateError('Telefon doğrulaması gerekiyor.');
    try {
      late final List<List<Map<String, dynamic>>> results;
      if (_customerSessionToken != null) {
        final records =
            await _customerRecords(orgId, customerId, 'statement') as Map;
        results = ['operations', 'payments', 'packages']
            .map(
              (key) => (records[key] as List)
                  .map((item) => Map<String, dynamic>.from(item as Map))
                  .toList(),
            )
            .toList();
      } else {
        throw StateError('Telefon doğrulaması gerekiyor.');
      }

      final entries = <AccountStatementEntry>[];

      for (final d in results[0]) {
        final price = (_readDouble(d['operationPrice'])) ?? 0;
        final opName = (d['operationName'] as String?)?.trim() ?? 'İşlem';
        final type = (d['entryType'] as String?)?.trim().toLowerCase() ?? '';
        final typeLabel = type == 'sale' || type == 'satis'
            ? 'Satış'
            : 'Hizmet';
        final by = (d['performedByName'] as String?)?.trim() ?? '';
        final label = by.isNotEmpty
            ? '$typeLabel - $opName - $by'
            : '$typeLabel - $opName';
        final date =
            _readTimestamp(d['completedAt']) ?? _readTimestamp(d['createdAt']);
        entries.add(
          AccountStatementEntry(
            date: date,
            label: label,
            debit: price,
            credit: 0,
          ),
        );
      }

      for (final d in results[1]) {
        final amount = (_readDouble(d['amount'])) ?? 0;
        final type = (d['type'] as String?)?.trim() ?? '';
        final typeLabel = _paymentTypeLabel(type);
        final date = _readTimestamp(d['createdAt']);
        entries.add(
          AccountStatementEntry(
            date: date,
            label: 'Ödeme - $typeLabel',
            debit: 0,
            credit: amount,
          ),
        );
      }

      for (final d in results[2]) {
        final amount = (_readDouble(d['fiyat'])) ?? 0;
        if (amount <= 0) continue;
        final name =
            ((d['paketAdi'] ?? d['adi']) as String?)?.trim() ?? 'Paket';
        final date =
            _readTimestamp(d['createdAt']) ??
            _readTimestamp(d['baslamaTarihi']);
        entries.add(
          AccountStatementEntry(
            date: date,
            label: 'Paket - $name',
            debit: amount,
            credit: 0,
          ),
        );
      }

      entries.sort(
        (a, b) => (a.date ?? DateTime(0)).compareTo(b.date ?? DateTime(0)),
      );

      double running = 0;
      for (final e in entries) {
        running += e.debit - e.credit;
        e.balance = running;
      }

      return entries.reversed.toList();
    } catch (_) {
      if (_customerSessionToken != null) rethrow;
      return const [];
    }
  }

  String _paymentTypeLabel(String type) {
    return switch (type) {
      'nakit' || 'cash' => 'Nakit',
      'kart' || 'credit_card' => 'Kart',
      'havale' || 'transfer' => 'Havale',
      'online' => 'Online',
      _ => type.isNotEmpty ? type : 'Diğer',
    };
  }

  DateTime? _readTimestamp(dynamic v) {
    if (v == null) return null;
    try {
      return (v as dynamic).toDate() as DateTime;
    } catch (_) {}
    if (v is DateTime) return v;
    if (v is String) return DateTime.tryParse(v);
    return null;
  }

  double? _readDouble(dynamic v) {
    if (v is num) return v.toDouble();
    return double.tryParse(v?.toString() ?? '');
  }
}
