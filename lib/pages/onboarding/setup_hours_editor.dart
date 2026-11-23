import 'package:flutter/material.dart';

class SetupHoursEditor extends StatefulWidget {
  const SetupHoursEditor({
    super.key,
    required this.initial,
    required this.onChanged,
  });
  final Map<String, dynamic> initial;
  final ValueChanged<Map<String, dynamic>> onChanged;
  @override
  State<SetupHoursEditor> createState() => _SetupHoursEditorState();
}

class _SetupHoursEditorState extends State<SetupHoursEditor> {
  late final Map<String, dynamic> _days;
  static const _names = [
    'Pazartesi',
    'Salı',
    'Çarşamba',
    'Perşembe',
    'Cuma',
    'Cumartesi',
    'Pazar',
  ];
  @override
  void initState() {
    super.initState();
    _days = {
      for (var i = 1; i <= 7; i++)
        '$i': widget.initial['$i'] is Map
            ? Map<String, dynamic>.from(widget.initial['$i'])
            : {
                'isOpen': i <= 5,
                'windows': [
                  {'start': '09:00', 'end': '18:00'},
                ],
              },
    };
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onChanged(_days);
    });
  }

  Future<void> _time(String day, String part) async {
    final windows = List<Map<String, dynamic>>.from(
      (_days[day]['windows'] as List).map((w) => Map<String, dynamic>.from(w)),
    );
    if (windows.isEmpty) windows.add({'start': '09:00', 'end': '18:00'});
    final raw = (windows.first[part] ?? '09:00').toString().split(':');
    final selected = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: int.tryParse(raw[0]) ?? 9,
        minute: int.tryParse(raw.last) ?? 0,
      ),
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (selected == null || !mounted) return;
    windows.first[part] =
        '${selected.hour.toString().padLeft(2, '0')}:${selected.minute.toString().padLeft(2, '0')}';
    setState(() => _days[day] = {..._days[day], 'windows': windows});
    widget.onChanged(_days);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text(
        'Açık günleri ve saatleri kontrol edin. Mevcut kapalı tarihleriniz ve ek saat aralıklarınız korunur.',
      ),
      const SizedBox(height: 12),
      for (var i = 1; i <= 7; i++)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            runSpacing: 4,
            children: [
              SizedBox(
                width: 150,
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(_names[i - 1]),
                  value: _days['$i']['isOpen'] == true,
                  onChanged: (v) {
                    setState(
                      () => _days['$i'] = {
                        ..._days['$i'],
                        'isOpen': v,
                        'windows': (_days['$i']['windows'] as List).isEmpty
                            ? [
                                {'start': '09:00', 'end': '18:00'},
                              ]
                            : _days['$i']['windows'],
                      },
                    );
                    widget.onChanged(_days);
                  },
                ),
              ),
              if (_days['$i']['isOpen'] == true) ...[
                OutlinedButton(
                  onPressed: () => _time('$i', 'start'),
                  child: Text(_label('$i', 'start')),
                ),
                const Text('–'),
                OutlinedButton(
                  onPressed: () => _time('$i', 'end'),
                  child: Text(_label('$i', 'end')),
                ),
                if ((_days['$i']['windows'] as List).length > 1)
                  const Text('Ek aralıklar korunuyor'),
              ],
            ],
          ),
        ),
    ],
  );

  String _label(String day, String part) {
    final windows = _days[day]['windows'] as List;
    return windows.isEmpty
        ? (part == 'start' ? '09:00' : '18:00')
        : windows.first[part].toString();
  }
}
