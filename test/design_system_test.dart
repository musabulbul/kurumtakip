import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:kurum_takip/controllers/theme_controller.dart';
import 'package:kurum_takip/core/theme/admin_theme.dart';
import 'package:kurum_takip/core/theme/app_tokens.dart';
import 'package:kurum_takip/services/billing_service.dart';
import 'package:kurum_takip/widgets/app_states.dart';
import 'package:kurum_takip/widgets/appearance_sheet.dart';

void main() {
  group('friendlyError', () {
    test(
      'maps Firebase and network failures to Turkish without leaking details',
      () {
        expect(
          friendlyError(
            FirebaseException(
              plugin: 'cloud_firestore',
              code: 'permission-denied',
              message: 'Missing or insufficient permissions.',
            ),
          ),
          contains('yetkiniz yok'),
        );
        expect(
          friendlyError(FirebaseAuthException(code: 'invalid-credential')),
          'E-posta veya şifre hatalı.',
        );
        expect(friendlyError(TimeoutException('x')), contains('zaman aşımına'));
        expect(
          friendlyError(Exception('SocketException: Failed host lookup')),
          'İnternet bağlantısı kurulamadı.',
        );
        final unknown = friendlyError(StateError('internal stack detail'));
        expect(unknown, isNot(contains('stack')));
        expect(unknown, contains('Beklenmeyen'));
      },
    );

    test('keeps messages that are already written for users', () {
      expect(
        friendlyError(const BillingException('plan_required')),
        contains('aktif bir ana paket'),
      );
    });
  });

  test('every accent builds light and dark themes with status colours', () {
    for (final accent in themeAccents) {
      for (final b in Brightness.values) {
        final theme = buildAdminTheme(seed: accent.color, brightness: b);
        expect(theme.brightness, b);
        expect(theme.extension<AppStatusColors>(), isNotNull);
        expect(theme.textTheme.bodyMedium?.fontFamily, 'Inter');
      }
    }
  });

  testWidgets('appearance panel changes accent and mode', (tester) async {
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
    final controller = ThemeController();
    Get.put(controller);
    addTearDown(Get.reset);
    await tester.pumpWidget(
      Obx(
        () => MaterialApp(
          theme: controller.lightTheme,
          darkTheme: controller.darkTheme,
          themeMode: controller.mode.value,
          home: Scaffold(body: AppearancePanel(controller: controller)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Mavi'));
    await tester.pumpAndSettle();
    expect(controller.accentId.value, 'mavi');
    await tester.tap(find.text('Koyu'));
    await tester.pumpAndSettle();
    expect(controller.mode.value, ThemeMode.dark);
    expect(
      Theme.of(tester.element(find.text('Görünüm'))).brightness,
      Brightness.dark,
    );
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('tema_renk'), 'mavi');
    expect(prefs.getString('tema_mod'), 'koyu');
  });

  testWidgets('empty, error and loading states render in dark mode at 320px', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var retried = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAdminTheme(brightness: Brightness.dark),
        home: Scaffold(
          body: Column(
            children: [
              const AppEmptyState(
                icon: Icons.event_available_outlined,
                title: 'Bu gün için randevu yok',
                message:
                    'Takvimde boş bir saate dokunarak randevu oluşturabilirsiniz.',
                compact: true,
              ),
              AppErrorState(
                error: FirebaseException(plugin: 'x', code: 'unavailable'),
                onRetry: () => retried++,
              ),
              const Expanded(child: AppLoadingList(itemCount: 3)),
            ],
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Sunucuya şu an ulaşılamıyor'), findsOneWidget);
    await tester.tap(find.text('Tekrar dene'));
    expect(retried, 1);
  });
}
