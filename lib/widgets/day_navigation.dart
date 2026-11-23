import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

/// Shared date controls keep the agenda and timetable on the same day.
class DayNavigation extends StatelessWidget {
  const DayNavigation({super.key, required this.day, required this.onChanged});

  final DateTime day;
  final ValueChanged<DateTime> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Önceki gün',
              onPressed: () =>
                  onChanged(DateTime(day.year, day.month, day.day - 1)),
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
              child: TextButton(
                onPressed: () async {
                  final selected = await showDatePicker(
                    context: context,
                    initialDate: day,
                    firstDate: DateTime(2000),
                    lastDate: DateTime(2100),
                  );
                  if (selected != null && context.mounted) onChanged(selected);
                },
                child: Text(
                  DateFormat('d MMM yyyy', 'tr').format(day),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Sonraki gün',
              onPressed: () =>
                  onChanged(DateTime(day.year, day.month, day.day + 1)),
              icon: const Icon(Icons.chevron_right),
            ),
            IconButton(
              tooltip: 'Bugüne dön',
              onPressed: () => onChanged(DateUtils.dateOnly(DateTime.now())),
              icon: const Icon(Icons.today_outlined),
            ),
          ],
        ),
      ),
    );
  }
}
