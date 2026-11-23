import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:kurum_takip/core/theme/admin_theme.dart';
import 'package:kurum_takip/pages/Login_Screen/Login_Screen.dart';

void main() {
  for (final size in [
    const Size(320, 568),
    const Size(844, 390),
    const Size(768, 1024),
    const Size(1440, 900),
  ]) {
    testWidgets('Login fits $size with large text and keyboard', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAdminTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(2),
              viewInsets: const EdgeInsets.only(bottom: 200),
            ),
            child: child!,
          ),
          home: const LoginScreen(),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final submit = find.widgetWithText(FilledButton, 'Giriş yap');
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(find.text('E-posta adresinizi girin.'), findsOneWidget);
      expect(find.text('Şifrenizi girin.'), findsOneWidget);
      expect(tester.takeException(), isNull);
      final toggle = find.byTooltip('Şifreyi göster');
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Şifreyi gizle'), findsOneWidget);
    });
  }
  testWidgets('Restores email without retaining a legacy stored password', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'remember_me': true,
      'saved_email': 'test@example.com',
      'saved_password': 'legacy-password',
    });
    await tester.pumpWidget(
      MaterialApp(theme: buildAdminTheme(), home: const LoginScreen()),
    );
    await tester.pumpAndSettle();
    final fields = tester
        .widgetList<TextFormField>(find.byType(TextFormField))
        .toList();
    expect(fields[0].controller!.text, 'test@example.com');
    expect(fields[1].controller!.text, isEmpty);
    expect(
      (await SharedPreferences.getInstance()).containsKey('saved_password'),
      isFalse,
    );
  });
}
