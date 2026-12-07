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

  /// One-tap starting points; every day can still be changed afterwards.
  static const presets = <(String, List<(int, String, String)>)>[
    (
      'Hafta içi 09:00–18:00',
      [
        (1, '09:00', '18:00'),
        (2, '09:00', '18:00'),
        (3, '09:00', '18:00'),
        (4, '09:00', '18:00'),
        (5, '09:00', '18:00'),
      ],
    ),
    (
      'Hafta içi 09:00–19:00, Cumartesi 10:00–17:00',
      [
        (1, '09:00', '19:00'),
        (2, '09:00', '19:00'),
        (3, '09:00', '19:00'),
        (4, '09:00', '19:00'),
        (5, '09:00', '19:00'),
        (6, '10:00', '17:00'),
      ],
    ),
    (
      'Pazar hariç her gün 10:00–20:00',
      [
        (1, '10:00', '20:00'),
        (2, '10:00', '20:00'),
        (3, '10:00', '20:00'),
        (4, '10:00', '20:00'),
        (5, '10:00', '20:00'),
        (6, '10:00', '20:00'),
      ],
    ),
    (
      'Her gün 10:00–20:00',
      [
        (1, '10:00', '20:00'),
        (2, '10:00', '20:00'),
        (3, '10:00', '20:00'),
        (4, '10:00', '20:00'),
        (5, '10:00', '20:00'),
        (6, '10:00', '20:00'),
        (7, '10:00', '20:00'),
      ],
    ),
  ];

  void _apply(List<(int, String, String)> open) {
    setState(() {
      for (var i = 1; i <= 7; i++) {
        final hit = open.where((o) => o.$1 == i).firstOrNull;
        _days['$i'] = {
          'isOpen': hit != null,
          'windows': [
            {'start': hit?.$2 ?? '09:00', 'end': hit?.$3 ?? '18:00'},
          ],
        };
      }
    });
    widget.onChanged(_days);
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
        'Hızlı seçim: size en yakın düzeni seçin, sonra gerekirse değiştirin.',
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (label, open) in presets)
            ActionChip(
              avatar: const Icon(Icons.bolt_outlined, size: 18),
              label: Text(label),
              onPressed: () => _apply(open),
            ),
        ],
      ),
      const SizedBox(height: 12),
      const Text(
        'Açık günleri ve saatleri kontrol edin. Mevcut kapalı tarihleriniz korunur.',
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
                // Anahtar ~60 px kaplar; "Cumartesi" tek satırda kalmalı.
                width: 190,
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    _names[i - 1],
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.visible,
                  ),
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
