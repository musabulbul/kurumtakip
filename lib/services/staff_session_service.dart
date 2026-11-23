import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import '../utils/account_status_utils.dart';
import 'phone_verification_service.dart';

class StaffSessionException implements Exception {
  const StaffSessionException(this.message);
  final String message;
  @override
  String toString() => message;
}

class StaffSessionService {
  static const _verificationTimeout = Duration(seconds: 15);

  static Future<T> _withDeadline<T>(
    Future<T> operation,
    Duration timeout,
  ) async {
    try {
      return await operation.timeout(timeout);
    } on TimeoutException {
      throw const StaffSessionException(
        'Oturum doğrulaması zaman aşımına uğradı. Bağlantınızı kontrol edip tekrar deneyin.',
      );
    }
  }

  static Future<void> refresh() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw const StaffSessionException(
        'Oturum bulunamadı. Lütfen tekrar giriş yapın.',
      );
    }
    await synchronize(
      token: await _withDeadline(user.getIdToken(), _verificationTimeout) ?? '',
      verifyLegacyAccount: () => _verifyExistingAccount(user),
      refreshClaims: () async {
        await user.getIdToken(true);
      },
      signOut: () => FirebaseAuth.instance.signOut(),
    );
  }

  /// Only a missing endpoint permits the migration path. An explicit denial,
  /// server failure or network failure never downgrades authentication.
  static Future<void> synchronize({
    required String token,
    required Future<bool> Function() verifyLegacyAccount,
    required Future<void> Function() refreshClaims,
    required Future<void> Function() signOut,
    http.Client? client,
    String? baseUrl,
    Duration verificationTimeout = _verificationTimeout,
  }) async {
    late final http.Response response;
    try {
      response = await (client?.post ?? http.post)(
        Uri.parse(
          '${baseUrl ?? SmsOtpPhoneVerificationService.defaultBaseUrl}/auth/session',
        ),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: '{}',
      ).timeout(const Duration(seconds: 15));
    } on TimeoutException {
      throw const StaffSessionException(
        'Giriş doğrulaması zaman aşımına uğradı. Lütfen tekrar deneyin.',
      );
    } on http.ClientException {
      throw const StaffSessionException(
        'Giriş servisine ulaşılamadı. Bağlantınızı kontrol edip tekrar deneyin.',
      );
    }
    if (response.statusCode == 404) {
      try {
        if (await _withDeadline(verifyLegacyAccount(), verificationTimeout))
          return;
      } on FirebaseException {
        throw const StaffSessionException(
          'Kullanıcı erişimi doğrulanamadı. Sunucu ve erişim kuralları birlikte güncellenmelidir.',
        );
      }
      await signOut();
      throw const StaffSessionException(
        'Aktif kullanıcı kaydı bulunamadı. Yöneticinizle iletişime geçin.',
      );
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      await signOut();
      throw const StaffSessionException(
        'Hesap aktif değil veya kurum üyeliği doğrulanamadı.',
      );
    }
    Map<String, dynamic> body = {};
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) body = decoded;
    } on FormatException {
      // Never expose an HTML error page or a JSON parser exception to the user.
    }
    if (response.statusCode != 200 || body['ok'] != true) {
      throw const StaffSessionException(
        'Giriş servisi şu anda yanıt veremiyor. Lütfen tekrar deneyin.',
      );
    }
    await _withDeadline(refreshClaims(), verificationTimeout);
  }

  static Future<bool> _verifyExistingAccount(User user) async {
    final claims = await user.getIdTokenResult();
    final staffId = claims.claims?['staffDocId'];
    final users = FirebaseFirestore.instance.collection('kullanicilar');
    if (staffId is String && staffId.isNotEmpty) {
      final doc = await users.doc(staffId).get();
      final data = doc.data();
      return data != null &&
          data['uid'] == user.uid &&
          isActiveStaffAccount(data);
    }
    final matched = await users
        .where('uid', isEqualTo: user.uid)
        .limit(2)
        .get();
    if (matched.docs.length == 1) {
      return isActiveStaffAccount(matched.docs.single.data());
    }
    if (matched.docs.isNotEmpty) return false;
    // Older staff records may lack a UID. This only reads an exact Auth email
    // match, never changes a UID or role, and remains subject to Firestore rules.
    final email = user.email?.trim().toLowerCase();
    if (email == null || email.isEmpty) return false;
    final legacy = await users.where('email', isEqualTo: email).limit(2).get();
    if (legacy.docs.length != 1) return false;
    final data = legacy.docs.single.data();
    final uid = (data['uid'] ?? '').toString().trim();
    return uid.isEmpty && isActiveStaffAccount(data);
  }
}
