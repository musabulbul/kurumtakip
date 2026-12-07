import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import 'phone_verification_service.dart';

/// WhatsApp conversations of the organization (WhatsApp Mesajları).
///
/// The backend stores every message to the connected number under
/// kurumlar/{org}/whatsappKonusmalar; the app reads them live and sends staff
/// replies through the backend (Meta credentials never reach the app).

/// Free-form replies are allowed for 24 hours after the customer's last message.
const whatsappServiceWindow = Duration(hours: 24);

DateTime? _date(dynamic value) {
  if (value is Timestamp) return value.toDate();
  if (value is DateTime) return value;
  if (value is String) return DateTime.tryParse(value)?.toLocal();
  return null;
}

class WhatsAppConversation {
  const WhatsAppConversation({
    required this.waId,
    this.name = '',
    this.customerId,
    this.customerName,
    this.lastMessageAt,
    this.lastMessageText = '',
    this.lastDirection = 'in',
    this.lastInboundAt,
    this.unread = 0,
    this.aiPausedUntil,
    this.handoffReason,
  });

  final String waId;
  final String name;
  final String? customerId;
  final String? customerName;
  final DateTime? lastMessageAt;
  final String lastMessageText;
  final String lastDirection;
  final DateTime? lastInboundAt;
  final int unread;
  final DateTime? aiPausedUntil;
  final String? handoffReason;

  String get displayName {
    final known = (customerName ?? '').trim();
    if (known.isNotEmpty) return known;
    if (name.trim().isNotEmpty) return name.trim();
    return phoneLabel;
  }

  /// '905321234567' → '0532 123 45 67'; other countries as +code.
  String get phoneLabel {
    if (RegExp(r'^90\d{10}$').hasMatch(waId)) {
      final d = waId.substring(2);
      return '0${d.substring(0, 3)} ${d.substring(3, 6)} ${d.substring(6, 8)} ${d.substring(8)}';
    }
    return '+$waId';
  }

  bool get waitingForStaff => handoffReason != null;

  bool aiPaused(DateTime now) =>
      aiPausedUntil != null && aiPausedUntil!.isAfter(now);

  bool windowOpen(DateTime now) =>
      lastInboundAt != null &&
      now.difference(lastInboundAt!) < whatsappServiceWindow;

  factory WhatsAppConversation.fromMap(String id, Map<String, dynamic> map) {
    final handoff = map['handoff'];
    return WhatsAppConversation(
      waId: id,
      name: (map['name'] ?? '').toString(),
      customerId: (map['customerId'] as String?)?.trim().isEmpty == true
          ? null
          : map['customerId'] as String?,
      customerName: map['customerName'] as String?,
      lastMessageAt: _date(map['lastMessageAt']),
      lastMessageText: (map['lastMessageText'] ?? '').toString(),
      lastDirection: (map['lastDirection'] ?? 'in').toString(),
      lastInboundAt: _date(map['lastInboundAt']),
      unread: (map['unread'] as num?)?.toInt() ?? 0,
      aiPausedUntil: _date(map['aiPausedUntil']),
      handoffReason: handoff is Map
          ? ((handoff['reason'] ?? '').toString().trim().isEmpty
                ? 'Personel bekleniyor'
                : handoff['reason'].toString())
          : null,
    );
  }
}

class WhatsAppMessage {
  const WhatsAppMessage({
    required this.id,
    required this.direction,
    required this.from,
    required this.text,
    this.at,
    this.status,
    this.staffName,
  });

  final String id;

  /// 'in' (customer) or 'out'.
  final String direction;

  /// 'customer' | 'ai' | 'staff' | 'system' (automatic template).
  final String from;
  final String text;
  final DateTime? at;

  /// sent | delivered | read | failed (outgoing only).
  final String? status;
  final String? staffName;

  bool get incoming => direction == 'in';

  factory WhatsAppMessage.fromMap(String id, Map<String, dynamic> map) =>
      WhatsAppMessage(
        id: id,
        direction: (map['direction'] ?? 'in').toString(),
        from: (map['from'] ?? 'customer').toString(),
        text: (map['text'] ?? '').toString(),
        at: _date(map['at']),
        status: map['status'] as String?,
        staffName: map['staffName'] as String?,
      );
}

/// Data and actions of the inbox; the Firestore/backend version is the default.
abstract class WhatsAppInboxSource {
  Stream<List<WhatsAppConversation>> conversations(String orgId);
  Stream<List<WhatsAppMessage>> messages(String orgId, String waId);

  /// The organization's switch for AI replies (settings.whatsappAiEnabled).
  Stream<bool> aiEnabled(String orgId);
  Future<void> setAiEnabled(String orgId, bool enabled);

  Future<void> send(String orgId, String waId, String text);

  /// 'read' | 'resume_ai' | 'pause_ai'
  Future<void> action(String orgId, String waId, String action);
}

class WhatsAppInboxService implements WhatsAppInboxSource {
  WhatsAppInboxService({
    FirebaseFirestore? firestore,
    String? baseUrl,
    http.Client? client,
  }) : _firestore = firestore,
       _base = (baseUrl ?? BookingAuthService.defaultBaseUrl).replaceAll(
         RegExp(r'/+$'),
         '',
       ),
       _client = client;

  final FirebaseFirestore? _firestore;
  final String _base;
  final http.Client? _client;

  FirebaseFirestore get _db => _firestore ?? FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> _conversations(String orgId) =>
      _db.collection('kurumlar').doc(orgId).collection('whatsappKonusmalar');

  @override
  Stream<List<WhatsAppConversation>> conversations(String orgId) =>
      _conversations(orgId)
          .orderBy('lastMessageAt', descending: true)
          .limit(200)
          .snapshots()
          .map(
            (snap) => snap.docs
                .map((d) => WhatsAppConversation.fromMap(d.id, d.data()))
                .toList(),
          );

  @override
  Stream<List<WhatsAppMessage>> messages(String orgId, String waId) =>
      _conversations(orgId)
          .doc(waId)
          .collection('mesajlar')
          .orderBy('at', descending: true)
          .limit(200)
          .snapshots()
          .map(
            (snap) => snap.docs
                .map((d) => WhatsAppMessage.fromMap(d.id, d.data()))
                .toList()
                .reversed
                .toList(),
          );

  @override
  Stream<bool> aiEnabled(String orgId) =>
      _db.collection('kurumlar').doc(orgId).snapshots().map((doc) {
        final settings = doc.data()?['settings'];
        return !(settings is Map && settings['whatsappAiEnabled'] == false);
      });

  @override
  Future<void> setAiEnabled(String orgId, bool enabled) => _db
      .collection('kurumlar')
      .doc(orgId)
      .update({'settings.whatsappAiEnabled': enabled});

  Future<void> _post(String path, Map<String, dynamic> body) async {
    final token = await FirebaseAuth.instance.currentUser?.getIdToken();
    if (token == null) throw StateError('Oturum açmanız gerekiyor.');
    final response = await (_client?.post ?? http.post)(
      Uri.parse('$_base$path'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode(body),
    ).timeout(const Duration(seconds: 20));
    Map<String, dynamic> decoded = const {};
    try {
      decoded = jsonDecode(response.body) as Map<String, dynamic>;
    } catch (_) {}
    if (response.statusCode == 200 && decoded['ok'] == true) return;
    throw StateError(switch (decoded['error']) {
      'forbidden' => 'WhatsApp mesajları için yetkiniz yok.',
      'window_closed' =>
        'Müşterinin son mesajının üzerinden 24 saat geçti. WhatsApp kuralları gereği müşteri tekrar yazana kadar serbest mesaj gönderilemez.',
      'whatsapp_unavailable' =>
        'WhatsApp bağlantısı etkin değil (Mebs AI eklentisi ve bağlı numara gerekir).',
      'whatsapp_send_failed' =>
        'Mesaj WhatsApp\'a iletilemedi. Tekrar deneyin.',
      'not_found' => 'Konuşma bulunamadı.',
      'invalid_request' => 'Mesaj boş veya çok uzun.',
      _ => 'İşlem tamamlanamadı. Lütfen tekrar deneyin.',
    });
  }

  @override
  Future<void> send(String orgId, String waId, String text) => _post(
    '/admin/whatsapp/send',
    {'orgId': orgId, 'waId': waId, 'text': text},
  );

  @override
  Future<void> action(String orgId, String waId, String action) => _post(
    '/admin/whatsapp/conversation',
    {'orgId': orgId, 'waId': waId, 'action': action},
  );
}
