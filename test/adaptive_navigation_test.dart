import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kurum_takip/widgets/adaptive_navigation.dart';

void main() {
  for (final width in [320.0, 760.0, 1440.0]) {
    testWidgets('Navigation adapts at width $width and changes destination', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var selected = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) => AdaptiveNavigation(
              selectedIndex: selected,
              onSelected: (index) => setState(() => selected = index),
              child: Scaffold(body: Text('Ekran $selected')),
            ),
          ),
        ),
      );
      expect(
        find.byType(width < 760 ? NavigationBar : NavigationRail),
        findsOneWidget,
      );
      await tester.tap(find.text('Raporlar'));
      await tester.pumpAndSettle();
      expect(selected, 2);
      expect(find.text('Ekran 2'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Phone navigation supports enlarged text', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: AdaptiveNavigation(
          selectedIndex: 0,
          onSelected: (_) {},
          child: const Scaffold(),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
