import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:kurum_takip/core/theme/admin_theme.dart';
import 'package:kurum_takip/widgets/day_navigation.dart';

void main() {
  setUpAll(() => initializeDateFormatting('tr'));

  for (final width in [320.0, 768.0, 1440.0]) {
    testWidgets('Date controls fit $width with enlarged text and change days', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var day = DateTime(2026, 11, 30);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAdminTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Align(
                alignment: Alignment.topCenter,
                child: DayNavigation(
                  day: day,
                  onChanged: (value) => setState(() => day = value),
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Sonraki gün'));
      await tester.pumpAndSettle();
      expect(day, DateTime(2026, 12, 1));
      await tester.tap(find.byTooltip('Önceki gün'));
      await tester.pumpAndSettle();
      expect(day, DateTime(2026, 11, 30));
      await tester.tap(find.byTooltip('Bugüne dön'));
      await tester.pumpAndSettle();
      expect(day, DateUtils.dateOnly(DateTime.now()));
      expect(tester.takeException(), isNull);
    });
  }
}
