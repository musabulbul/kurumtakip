import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/theme/app_tokens.dart';

/// Exceptions whose message is already written for end users (Turkish).
abstract interface class UserFacingException implements Exception {}

const _authMessages = {
  'invalid-credential': 'E-posta veya şifre hatalı.',
  'wrong-password': 'E-posta veya şifre hatalı.',
  'user-not-found': 'Bu e-posta ile kayıtlı hesap bulunamadı.',
  'user-disabled': 'Bu hesap devre dışı bırakılmış.',
  'too-many-requests':
      'Çok fazla deneme yapıldı. Biraz bekleyip tekrar deneyin.',
  'email-already-in-use': 'Bu e-posta adresi zaten kullanılıyor.',
  'invalid-email': 'E-posta adresi geçerli değil.',
  'weak-password': 'Şifre çok zayıf. En az 6 karakter kullanın.',
  'requires-recent-login': 'Güvenliğiniz için tekrar giriş yapmanız gerekiyor.',
  'network-request-failed': 'İnternet bağlantısı kurulamadı.',
};

const _firestoreMessages = {
  'permission-denied':
      'Bu işlem için yetkiniz yok. Kurum yöneticinizle görüşün.',
  'unauthenticated': 'Oturumunuzun süresi doldu. Lütfen tekrar giriş yapın.',
  'unavailable':
      'Sunucuya şu an ulaşılamıyor. Bağlantınızı kontrol edip tekrar deneyin.',
  'deadline-exceeded': 'İşlem zaman aşımına uğradı. Tekrar deneyin.',
  'not-found': 'Kayıt bulunamadı. Silinmiş olabilir.',
  'already-exists': 'Bu kayıt zaten var.',
  'resource-exhausted':
      'Çok fazla istek gönderildi. Biraz bekleyip tekrar deneyin.',
  'object-not-found': 'Dosya bulunamadı.',
  'unauthorized': 'Bu dosyaya erişim yetkiniz yok.',
  'canceled': 'İşlem iptal edildi.',
  'quota-exceeded': 'Depolama kotası aşıldı.',
};

/// Converts any error into a short Turkish message for users. The technical
/// detail is only written to the debug log.
String friendlyError(Object? error) {
  if (kDebugMode) debugPrint('[error] $error');
  if (error is UserFacingException) return error.toString();
  if (error is FirebaseAuthException) {
    return _authMessages[error.code] ?? 'Giriş işlemi tamamlanamadı.';
  }
  if (error is FirebaseException) {
    return _firestoreMessages[error.code] ??
        'İşlem tamamlanamadı. Lütfen tekrar deneyin.';
  }
  if (error is TimeoutException) {
    return 'İşlem zaman aşımına uğradı. Bağlantınızı kontrol edip tekrar deneyin.';
  }
  final text = error.toString();
  if (text.contains('SocketException') ||
      text.contains('ClientException') ||
      text.contains('Failed host lookup') ||
      text.contains('XMLHttpRequest')) {
    return 'İnternet bağlantısı kurulamadı.';
  }
  return 'Beklenmeyen bir sorun oluştu. Lütfen tekrar deneyin.';
}

/// Centered empty state with an icon, explanation and optional action.
class AppEmptyState extends StatelessWidget {
  const AppEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.actionLabel,
    this.onAction,
    this.compact = false,
  });
  final IconData icon;
  final String title;
  final String? message, actionLabel;
  final VoidCallback? onAction;
  final bool compact;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: EdgeInsets.all(compact ? AppSpacing.lg : AppSpacing.xxl),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: EdgeInsets.all(compact ? AppSpacing.md : AppSpacing.lg),
              decoration: BoxDecoration(
                color: context.colors.primaryContainer.withValues(alpha: 0.6),
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                size: compact ? 28 : 36,
                color: context.colors.onPrimaryContainer,
              ),
            ),
            SizedBox(height: compact ? AppSpacing.md : AppSpacing.lg),
            Text(
              title,
              textAlign: TextAlign.center,
              style: context.textStyles.titleMedium,
            ),
            if (message != null) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: context.textStyles.bodySmall,
              ),
            ],
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: AppSpacing.lg),
              FilledButton.tonal(
                onPressed: onAction,
                child: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

/// Error state with a friendly message and a retry button.
class AppErrorState extends StatelessWidget {
  const AppErrorState({
    super.key,
    required this.error,
    this.onRetry,
    this.title,
  });
  final Object? error;
  final String? title;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(AppSpacing.xxl),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.cloud_off_outlined,
              size: 40,
              color: context.colors.error,
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              title ?? 'Bilgiler yüklenemedi',
              textAlign: TextAlign.center,
              style: context.textStyles.titleMedium,
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              error is String ? error as String : friendlyError(error),
              textAlign: TextAlign.center,
              style: context.textStyles.bodySmall,
            ),
            if (onRetry != null) ...[
              const SizedBox(height: AppSpacing.lg),
              OutlinedButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: const Text('Tekrar dene'),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

/// Placeholder rows shown while a list loads (instead of a lone spinner).
class AppLoadingList extends StatefulWidget {
  const AppLoadingList({super.key, this.itemCount = 6, this.padding});
  final int itemCount;
  final EdgeInsetsGeometry? padding;
  @override
  State<AppLoadingList> createState() => _AppLoadingListState();
}

class _AppLoadingListState extends State<AppLoadingList>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = context.colors.surfaceContainerHighest;
    Widget bar(double width, double height) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: base,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
    );
    return Semantics(
      label: 'Yükleniyor',
      child: FadeTransition(
        opacity: Tween(begin: 0.45, end: 1.0).animate(_pulse),
        child: ListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: widget.padding ?? const EdgeInsets.all(AppSpacing.lg),
          itemCount: widget.itemCount,
          itemBuilder: (_, i) => Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: base,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      bar(double.infinity, 14),
                      const SizedBox(height: AppSpacing.sm),
                      bar(140 + (i % 3) * 30, 12),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Shows "<action>: <friendly reason>" in a snackbar.
void showErrorSnack(BuildContext context, String action, Object error) {
  ScaffoldMessenger.maybeOf(
    context,
  )?.showSnackBar(SnackBar(content: Text('$action: ${friendlyError(error)}')));
}
