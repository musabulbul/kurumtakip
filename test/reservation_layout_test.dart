import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:kurum_takip/core/theme/admin_theme.dart';
import 'package:kurum_takip/pages/ara.dart';
import 'package:kurum_takip/widgets/adaptive_navigation.dart';

void main() {
  setUpAll(() => initializeDateFormatting('tr'));
  for (final size in [
    const Size(320, 568),
    const Size(844, 390),
    const Size(768, 1024),
    const Size(1440, 900),
  ]) {
    testWidgets('Calendar and navigation fit $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAdminTheme(),
          home: AdaptiveNavigation(
            selectedIndex: 0,
            onSelected: (_) {},
            child: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: ReservationGrid(
                  selectedDay: DateTime(2026, 11, 15),
                  locations: const ['Oda 1', 'Oda 2', 'Oda 3'],
                  reservations: const [],
                  completedByReservation: const {},
                  sessionHours: const {},
                  selectedStartMinutesForCreate: const {},
                  onDayChanged: (_) {},
                  onEmptyCellTap: (_, __) {},
                  onReservationTap: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      if (size.height < 480) expect(find.byType(NavigationBar), findsOneWidget);
    });
  }
}
