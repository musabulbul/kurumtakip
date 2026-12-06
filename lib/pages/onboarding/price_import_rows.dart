import 'package:flutter/material.dart';

import '../../utils/price_list_parser.dart';

String _fmt(num? v) => v == null
    ? ''
    : v == v.roundToDouble()
    ? '${v.toInt()}'
    : '$v';

String _norm(String s) =>
    s.replaceAll('İ', 'i').replaceAll('I', 'ı').toLowerCase().trim();

/// First word of a room name ("Lazer 1" → "lazer"), used to guess which
/// rooms suit a service. Pure numbers carry no meaning.
String? _roomWord(String room) {
  final w = _norm(room).split(RegExp(r'[^\p{L}\p{N}]+', unicode: true));
  final first = w.where((x) => x.isNotEmpty).firstOrNull;
  return first == null || first.length < 2 || int.tryParse(first) != null
      ? null
      : first;
}

/// Default rooms for a service: rooms whose first word starts a word of the
/// service or its category ("Lazer 1" → "Lazer epilasyon"). Rows nothing
/// matches go to rooms that match no row at all ("Koltuk 1"), else to all.
Set<String> defaultRoomsFor(
  PriceRow row,
  List<String> rooms,
  Iterable<PriceRow> all,
) {
  bool fits(String room, PriceRow r) {
    final word = _roomWord(room);
    if (word == null) return false;
    return _norm(
      '${r.name} ${r.category}',
    ).split(RegExp(r'\s+')).any((w) => w.startsWith(word));
  }

  final hit = {
    for (final room in rooms)
      if (fits(room, row)) room,
  };
  if (hit.isNotEmpty) return hit;
  final generic = {
    for (final room in rooms)
      if (!all.any((r) => fits(room, r))) room,
  };
  return generic.isNotEmpty ? generic : rooms.toSet();
}

const _tick = 44.0, _name = 260.0, _minutes = 84.0, _price = 104.0;
const _room = 84.0, _delete = 44.0;

/// One service as a table row: tick, name, minutes, price, then one tick per
/// room. Typing a price ticks the row.
class PriceTableRow extends StatelessWidget {
  const PriceTableRow({
    super.key,
    required this.row,
    required this.rooms,
    required this.generation,
    required this.busy,
    required this.showErrors,
    required this.onChanged,
    required this.onRemove,
  });
  final PriceRow row;
  final List<String> rooms;
  final int generation;
  final bool busy, showErrors;
  final VoidCallback onChanged, onRemove;

  String? get problem {
    if (!showErrors || !row.selected) return null;
    return row.problem() ??
        (row.rooms == null || !row.rooms!.any(rooms.contains)
            ? 'En az bir mekan seçin.'
            : null);
  }

  Widget _field(
    String field,
    String label,
    String initial,
    double width,
    void Function(String) apply, {
    bool number = false,
    String? errorText,
  }) => SizedBox(
    width: width,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: TextFormField(
        key: ValueKey('$generation-${identityHashCode(row)}-$field'),
        initialValue: initial,
        enabled: !busy,
        keyboardType: number
            ? const TextInputType.numberWithOptions(decimal: true)
            : null,
        onChanged: (v) {
          apply(v);
          onChanged();
        },
        decoration: InputDecoration(
          labelText: label,
          isDense: true,
          errorText: errorText,
          errorMaxLines: 2,
          border: const OutlineInputBorder(),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final r = row;
    final dim = r.selected ? null : Theme.of(context).disabledColor;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: _tick,
            child: Checkbox(
              value: r.selected,
              onChanged: busy
                  ? null
                  : (v) {
                      r.selected = v ?? false;
                      onChanged();
                    },
            ),
          ),
          SizedBox(
            width: _name,
            child: Row(
              children: [
                Expanded(
                  child: _field(
                    'name',
                    'Hizmet',
                    r.name,
                    _name - 28,
                    (v) => r.name = v,
                    errorText: problem,
                  ),
                ),
                if (r.existing)
                  Tooltip(
                    message: 'Zaten tanımlı',
                    child: Icon(Icons.info_outline, size: 20, color: dim),
                  ),
              ],
            ),
          ),
          _field(
            'minutes',
            'Süre (dk)',
            _fmt(r.durationMinutes),
            _minutes,
            (v) => r.durationMinutes = int.tryParse(v.trim()),
            number: true,
          ),
          _field('price', 'Fiyat (TL)', _fmt(r.price), _price, (v) {
            r.price = v.trim().isEmpty ? null : parsePrice(v);
            if (r.price != null && !r.existing) r.selected = true;
          }, number: true),
          for (final room in rooms)
            SizedBox(
              width: _room,
              child: Checkbox(
                value: r.rooms?.contains(room) ?? false,
                onChanged: busy
                    ? null
                    : (v) {
                        r.rooms ??= {};
                        v == true ? r.rooms!.add(room) : r.rooms!.remove(room);
                        onChanged();
                      },
              ),
            ),
          SizedBox(
            width: _delete,
            child: IconButton(
              tooltip: 'Satırı sil',
              onPressed: busy ? null : onRemove,
              icon: const Icon(Icons.delete_outline, size: 20),
            ),
          ),
        ],
      ),
    );
  }
}

/// A collapsible category: select-all box, "x / y seçili" and a header row
/// whose room boxes tick that room for every service in the category.
class PriceCategoryGroup extends StatelessWidget {
  const PriceCategoryGroup({
    super.key,
    required this.title,
    required this.rows,
    required this.rooms,
    required this.initiallyExpanded,
    required this.busy,
    required this.onChanged,
    required this.children,
  });
  final String title;
  final List<PriceRow> rows;
  final List<String> rooms;
  final bool initiallyExpanded, busy;
  final VoidCallback onChanged;
  final List<Widget> children;

  bool? _state(int count) => count == 0
      ? false
      : count == rows.length
      ? true
      : null;

  @override
  Widget build(BuildContext context) {
    final selected = rows.where((r) => r.selected).length;
    final small = Theme.of(context).textTheme.labelMedium;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        initiallyExpanded: initiallyExpanded,
        leading: Checkbox(
          tristate: true,
          value: _state(selected),
          onChanged: busy
              ? null
              : (_) {
                  // Select all offered rows; a second tap clears the category.
                  final all = rows.any((r) => !r.existing && !r.selected);
                  for (final r in rows) {
                    r.selected = all && !r.existing;
                  }
                  onChanged();
                },
        ),
        title: Text(title),
        subtitle: Text('$selected / ${rows.length} seçili'),
        childrenPadding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const SizedBox(width: _tick),
                    SizedBox(
                      width: _name,
                      child: Text('Hizmet', style: small),
                    ),
                    SizedBox(
                      width: _minutes,
                      child: Text('Süre', style: small),
                    ),
                    SizedBox(
                      width: _price,
                      child: Text('Fiyat', style: small),
                    ),
                    for (final room in rooms)
                      SizedBox(
                        width: _room,
                        child: Column(
                          children: [
                            Text(
                              room,
                              style: small,
                              maxLines: 2,
                              textAlign: TextAlign.center,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Checkbox(
                              tristate: true,
                              value: _state(
                                rows
                                    .where(
                                      (r) => r.rooms?.contains(room) ?? false,
                                    )
                                    .length,
                              ),
                              onChanged: busy
                                  ? null
                                  : (_) {
                                      final add = rows.any(
                                        (r) =>
                                            !(r.rooms?.contains(room) ?? false),
                                      );
                                      for (final r in rows) {
                                        r.rooms ??= {};
                                        add
                                            ? r.rooms!.add(room)
                                            : r.rooms!.remove(room);
                                      }
                                      onChanged();
                                    },
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
                ...children,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Rooms of the organization as removable chips plus an "add room" field.
class RoomsEditor extends StatefulWidget {
  const RoomsEditor({
    super.key,
    required this.rooms,
    required this.busy,
    required this.onAdd,
    required this.onRemove,
  });
  final List<String> rooms;
  final bool busy;
  final ValueChanged<String> onAdd, onRemove;
  @override
  State<RoomsEditor> createState() => _RoomsEditorState();
}

class _RoomsEditorState extends State<RoomsEditor> {
  final _new = TextEditingController();

  @override
  void dispose() {
    _new.dispose();
    super.dispose();
  }

  void _add() {
    final name = _new.text.trim();
    if (name.isEmpty || name.length > 80) return;
    widget.onAdd(name);
    _new.clear();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('Mekanlar', style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 4),
      const Text(
        'Her mekan tabloda bir sütundur. Hizmetin yapılabildiği mekanları işaretleyin; aynı mekanda aynı saatte tek randevu olur.',
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final r in widget.rooms)
            InputChip(
              label: Text(r),
              onDeleted: widget.busy || widget.rooms.length == 1
                  ? null
                  : () => widget.onRemove(r),
            ),
          SizedBox(
            width: 200,
            child: TextField(
              controller: _new,
              enabled: !widget.busy,
              maxLength: 80,
              onSubmitted: (_) => _add(),
              decoration: InputDecoration(
                isDense: true,
                counterText: '',
                labelText: 'Mekan ekle',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: 'Mekanı ekle',
                  onPressed: widget.busy ? null : _add,
                  icon: const Icon(Icons.add),
                ),
              ),
            ),
          ),
        ],
      ),
    ],
  );
}
