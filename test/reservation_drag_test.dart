import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:kurum_takip/core/theme/admin_theme.dart';
import 'package:kurum_takip/pages/ara.dart';

Reservation _reservation(
  String id,
  String location,
  int start,
  int end, {
  String? staff,
}) => Reservation(
  id: id,
  customerId: 'c-$id',
  customerName: 'Müşteri $id',
  location: location,
  startMinutes: start,
  endMinutes: end,
  customerShortName: id,
  assignedUserId: staff,
  assignedUserColor: Colors.teal,
  operations: const [],
  date: DateTime(2026, 12, 7),
);

void main() {
  setUpAll(() => initializeDateFormatting('tr'));

  Future<List<(String, String, int)>> pumpGrid(
    WidgetTester tester,
    List<Reservation> reservations, {
    bool canMove = true,
  }) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final moves = <(String, String, int)>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAdminTheme(),
        home: Scaffold(
          body: ReservationGrid(
            selectedDay: DateTime(2026, 12, 7),
            locations: const ['Oda 1', 'Oda 2'],
            reservations: reservations,
            completedByReservation: const {},
            sessionHours: const {},
            selectedStartMinutesForCreate: const {},
            onDayChanged: (_) {},
            onEmptyCellTap: (_, _) {},
            onReservationTap: (_) {},
            onReservationMove: canMove
                ? (r, location, start) async => moves.add((r.id, location, start))
                : null,
          ),
        ),
      ),
    );
    await tester.pump();
    return moves;
  }

  /// Long-presses the reservation card and drops it [rows] rows lower, one
  /// column to the right.
  Future<void> dragCard(WidgetTester tester, String name, int rows) async {
    final from = tester.getCenter(find.text(name));
    final gesture = await tester.startGesture(from);
    await tester.pump(const Duration(milliseconds: 500));
    final target = from + Offset(112, 44.0 * rows);
    for (var i = 1; i <= 10; i++) {
      await gesture.moveTo(Offset.lerp(from, target, i / 10)!);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();
  }

  testWidgets('dragging a reservation to a free cell moves it there', (
    tester,
  ) async {
    final moves = await pumpGrid(tester, [
      _reservation('a', 'Oda 1', 600, 660),
    ]);
    await dragCard(tester, 'Müşteri a', 2);
    expect(moves, [('a', 'Oda 2', 660)]);
  });

  testWidgets('dropping onto an occupied room or a busy staff member is refused', (
    tester,
  ) async {
    final moves = await pumpGrid(tester, [
      _reservation('a', 'Oda 1', 600, 660, staff: 'p1'),
      _reservation('b', 'Oda 2', 660, 720),
    ]);
    await dragCard(tester, 'Müşteri a', 2);
    expect(moves, isEmpty, reason: 'Oda 2 is taken at 11:00');

    final staffMoves = await pumpGrid(tester, [
      _reservation('a', 'Oda 1', 600, 660, staff: 'p1'),
      _reservation('c', 'Oda 1', 720, 780, staff: 'p1'),
    ]);
    // Oda 2 at 12:00 is free, but staff p1 is busy in Oda 1 then.
    await dragCard(tester, 'Müşteri a', 4);
    expect(staffMoves, isEmpty);
  });

  testWidgets('without the update permission cards cannot be dragged', (
    tester,
  ) async {
    await pumpGrid(tester, [_reservation('a', 'Oda 1', 600, 660)], canMove: false);
    expect(
      find.byWidgetPredicate((w) => w is LongPressDraggable),
      findsNothing,
    );
  });
}
