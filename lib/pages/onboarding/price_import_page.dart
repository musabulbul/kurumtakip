import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../services/onboarding_service.dart';
import '../../services/price_import_service.dart';
import '../../services/setup_assist_service.dart';
import '../../utils/price_list_parser.dart';
import '../../utils/service_templates.dart';
import 'price_import_rows.dart';
import 'setup_widgets.dart';

/// Onboarding: import services and prices from a photo or an Excel/CSV
/// file, review and correct them, then save through the wizard's API.
/// Pops with the new onboarding state after a successful save.
class PriceImportPage extends StatefulWidget {
  const PriceImportPage({
    super.key,
    required this.orgId,
    required this.revision,
    required this.onboarding,
    this.existingServices = const [],
    this.rooms = const [],
    this.importer,
    this.initialRows,
    this.hint,
    this.businessType = '',
    this.suggestedRooms = const [],
    this.setupAssist,
  });
  final String orgId;
  final int revision;
  final OnboardingService onboarding;
  final List<String> existingServices, rooms;
  final PriceImportService? importer;

  /// Rows to start with (used by tests and by callers that parsed already).
  final List<PriceRow>? initialRows;

  /// Shown above the rows, e.g. when they come from a sector template.
  final String? hint;

  /// Prefills the "Yapay zekâ ile öner" question.
  final String businessType;

  /// Rooms the manager described (e.g. "Koltuk 1-3"); default for the field.
  final List<String> suggestedRooms;
  final SetupAssistService? setupAssist;
  @override
  State<PriceImportPage> createState() => _PriceImportPageState();
}

class _PriceImportPageState extends State<PriceImportPage> {
  late final PriceImportService _importer =
      widget.importer ?? PriceImportService(orgId: widget.orgId);
  late final SetupAssistService _assist =
      widget.setupAssist ?? SetupAssistService(orgId: widget.orgId);

  /// Table columns: the organization's rooms (or the ones just described).
  late final List<String> _rooms = {
    ...(widget.suggestedRooms.isNotEmpty
        ? widget.suggestedRooms
        : widget.rooms),
  }.toList().ifEmpty(['Ana salon']);
  final _menuKey = GlobalKey<PopupMenuButtonState<String>>();
  final _defaultDuration = TextEditingController(text: '30');
  List<PriceRow> _rows = [];
  int _generation = 0; // new key set per import so fields show fresh values
  bool _busy = false, _showErrors = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.initialRows != null) _setRows(widget.initialRows!);
    // Nothing to review yet: start with the ready-made lists.
    if (_rows.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _menuKey.currentState?.showButtonMenu(),
      );
    }
  }

  @override
  void dispose() {
    if (widget.setupAssist == null) _assist.dispose();
    _defaultDuration.dispose();
    if (widget.importer == null) _importer.dispose();
    super.dispose();
  }

  void _setRows(List<PriceRow> rows) {
    markExisting(rows, widget.existingServices);
    _rows = rows;
    _assignRooms(rows);
    _generation++;
    _showErrors = false;
  }

  /// New rows (photo, file or catalog) join the list; same names are skipped
  /// so ticks and prices already entered are kept.
  /// Aynı adlı satırlar yeniden eklenmez; dosyadaki fiyat ve süre mevcut
  /// satıra işlenir ve satır seçilir (H12).
  ({int added, int updated}) _addRows(List<PriceRow> rows) {
    markExisting(rows, widget.existingServices);
    final before = _rows.length;
    final merged = [..._rows];
    final result = mergePriceRows(merged, rows);
    _rows = merged;
    _assignRooms(_rows.sublist(before));
    _generation++;
    _showErrors = false;
    return result;
  }

  void _assignRooms(List<PriceRow> rows) {
    for (final r in rows) {
      r.rooms ??= defaultRoomsFor(r, _rooms, _rows);
    }
  }

  void _addRoom(String name) => setState(() {
    if (_rooms.any((r) => r.toLowerCase() == name.toLowerCase())) return;
    _rooms.add(name);
  });

  void _removeRoom(String name) => setState(() {
    _rooms.remove(name);
    for (final r in _rows) {
      r.rooms?.remove(name);
    }
  });

  void _addSector(String id) {
    final sector = sectorById(id);
    if (sector == null) return;
    setState(() => _addRows(catalogRows([sector])));
  }

  Future<void> _run(Future<List<PriceRow>?> Function() load) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final rows = await load();
      if (rows != null && mounted) {
        late ({int added, int updated}) result;
        setState(() => result = _addRows(rows));
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${rows.length} hizmet okundu: ${result.added} yeni eklendi, '
              '${result.updated} mevcut satır fiyat/süreyle güncellendi.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = e is PriceImportException
              ? e.toString()
              : const PriceImportException('request_failed').toString(),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickSpreadsheet() => _run(() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['xlsx', 'csv'],
      withData: true,
    );
    final file = picked?.files.single;
    if (file == null) return null;
    if (file.size > maxSpreadsheetBytes) {
      throw const PriceImportException('file_too_large');
    }
    final bytes = file.bytes;
    if (bytes == null) throw const PriceImportException('unreadable_file');
    return parseSpreadsheet(bytes, file.name);
  });

  Future<void> _pickPhoto(ImageSource source) => _run(() async {
    // Downscaling keeps phone photos well under the 5 MB limit and turns
    // HEIC into JPEG on iOS.
    final image = await ImagePicker().pickImage(
      source: source,
      maxWidth: 2400,
      maxHeight: 2400,
      imageQuality: 85,
    );
    if (image == null) return null;
    return _importer.readPhoto(await image.readAsBytes());
  });

  int get _selected => _rows.where((r) => r.selected).length;

  Future<void> _save() async {
    final fallback = int.tryParse(_defaultDuration.text.trim());
    final chosen = _rows.where((r) => r.selected).toList();
    List<String> roomsOf(PriceRow r) =>
        _rooms.where((m) => r.rooms?.contains(m) ?? false).toList();
    String? error;
    if (_rooms.length > 20) {
      error = 'En fazla 20 mekan tanımlayabilirsiniz.';
    } else if (fallback == null || fallback < 5 || fallback > 720) {
      error = 'Varsayılan süre 5–720 dakika olmalı.';
    } else if (chosen.isEmpty) {
      error = 'Kaydetmek için en az bir satır seçin.';
    } else if (chosen.length > maxSaveRows) {
      error =
          'Bir kerede en fazla $maxSaveRows hizmet kaydedilebilir. Seçimi azaltın; kalanları sonra ekleyebilirsiniz.';
    } else if (chosen.any((r) => r.problem() != null || roomsOf(r).isEmpty)) {
      error = 'İşaretli satırlardaki hataları düzeltin.';
    }
    if (error != null) {
      setState(() {
        _error = error;
        _showErrors = true;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.onboarding.save(
        orgId: widget.orgId,
        revision: widget.revision,
        step: 'services',
        payload: {
          'items': [
            for (final r in chosen)
              {
                'name': r.name.trim(),
                'rooms': roomsOf(r),
                'price': r.price,
                'durationMinutes': r.durationMinutes ?? fallback,
                'category': r.category.trim(),
              },
          ],
        },
      );
      if (mounted) Navigator.of(context).pop(result);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Map<String, List<PriceRow>> get _groups {
    final groups = <String, List<PriceRow>>{};
    for (final r in _rows) {
      final c = r.category.trim();
      groups.putIfAbsent(c.isEmpty ? 'Diğer' : c, () => []).add(r);
    }
    return groups;
  }

  static const _aiItem = '__ai';

  /// Asks the assistant for typical services of a business type that the
  /// built-in catalog may not cover. Suggestions arrive unticked.
  Future<void> _suggestWithAi() async {
    final type = await showDialog<String>(
      context: context,
      builder: (context) {
        final c = TextEditingController(text: widget.businessType);
        return AlertDialog(
          title: const Text('Yapay zekâ ile hizmet öner'),
          content: TextField(
            controller: c,
            autofocus: true,
            maxLength: 80,
            decoration: const InputDecoration(
              labelText: 'İşletme türünüz',
              hintText: 'Örn. pet kuaförü, kaş-kirpik stüdyosu',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Vazgeç'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, c.text.trim()),
              child: const Text('Öner'),
            ),
          ],
        );
      },
    );
    if (type == null || type.length < 2) return;
    await _run(() => _assist.suggestServices(type));
  }

  Widget _catalogMenu() => PopupMenuButton<String>(
    key: _menuKey,
    enabled: !_busy,
    tooltip: 'Hazır listeden ekle',
    onSelected: (id) => id == _aiItem ? _suggestWithAi() : _addSector(id),
    itemBuilder: (_) => [
      const PopupMenuItem(
        value: _aiItem,
        child: ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.auto_awesome_outlined),
          title: Text('Yapay zekâ ile öner…'),
        ),
      ),
      const PopupMenuDivider(),
      for (final s in serviceSectors)
        PopupMenuItem(value: s.id, child: Text(s.label)),
    ],
    child: FilledButton.icon(
      onPressed: _busy ? null : () => _menuKey.currentState?.showButtonMenu(),
      icon: const Icon(Icons.playlist_add),
      label: const Text('Hazır listeden ekle'),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final mobile =
        !kIsWeb &&
        [
          TargetPlatform.android,
          TargetPlatform.iOS,
        ].contains(defaultTargetPlatform);
    return Scaffold(
      appBar: AppBar(title: const Text('Fiyat listesini içe aktar')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 980),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (widget.hint != null)
                  SetupHint(widget.hint!, icon: Icons.auto_awesome_outlined),
                const SetupHint(
                  'Fiyat listenizin fotoğrafını ya da Excel/CSV dosyanızı yükleyin veya hazır listeden sektörünüzü seçin. Hepsi aşağıdaki listede birleşir; kontrol edip düzeltin, kaydetmeden hiçbir şey eklenmez. Excel\'de ilk satıra "Hizmet, Fiyat, Süre, Kategori" başlıklarını yazabilirsiniz.',
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _catalogMenu(),
                    FilledButton.tonalIcon(
                      onPressed: _busy
                          ? null
                          : () => _pickPhoto(ImageSource.gallery),
                      icon: const Icon(Icons.photo_outlined),
                      label: const Text('Fotoğraf yükle'),
                    ),
                    if (mobile)
                      FilledButton.tonalIcon(
                        onPressed: _busy
                            ? null
                            : () => _pickPhoto(ImageSource.camera),
                        icon: const Icon(Icons.photo_camera_outlined),
                        label: const Text('Fotoğraf çek'),
                      ),
                    FilledButton.tonalIcon(
                      onPressed: _busy ? null : _pickSpreadsheet,
                      icon: const Icon(Icons.table_chart_outlined),
                      label: const Text('Excel / CSV yükle'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Fotoğraf: JPG, PNG veya WebP, en fazla 5 MB. Excel (.xlsx) veya CSV: en fazla 2 MB. Fotoğraflar okunması için Mebs yapay zekâ servisine gönderilir.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: LinearProgressIndicator(),
                  ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                if (_rows.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  RoomsEditor(
                    rooms: _rooms,
                    busy: _busy,
                    onAdd: _addRoom,
                    onRemove: _removeRoom,
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      SizedBox(
                        width: 240,
                        child: TextField(
                          controller: _defaultDuration,
                          enabled: !_busy,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Süresi yazmayanlar için (dk)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${_rows.length} hizmet listede, $_selected seçili. Sunduklarınızı işaretleyip fiyatını yazın.'
                    '${_rows.any((r) => r.existing) ? ' "Zaten tanımlı" olanlar varsayılan olarak eklenmez.' : ''}',
                  ),
                  for (final (i, MapEntry(key: title, value: rows))
                      in _groups.entries.indexed)
                    PriceCategoryGroup(
                      key: ValueKey('$_generation-$title'),
                      title: title,
                      rows: rows,
                      rooms: _rooms,
                      busy: _busy,
                      initiallyExpanded:
                          i == 0 ||
                          _rows.length <= 30 ||
                          rows.any((r) => r.selected),
                      onChanged: () => setState(() {}),
                      children: [
                        for (final r in rows)
                          PriceTableRow(
                            row: r,
                            rooms: _rooms,
                            generation: _generation,
                            busy: _busy,
                            showErrors: _showErrors,
                            onChanged: () => setState(() {}),
                            onRemove: () => setState(() => _rows.remove(r)),
                          ),
                      ],
                    ),
                  TextButton.icon(
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                            _rows.add(
                              PriceRow(name: '', price: null)
                                ..rooms = _rooms.toSet(),
                            );
                            _generation++; // re-open the group it lands in
                          }),
                    icon: const Icon(Icons.add),
                    label: const Text('Satır ekle'),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _busy ? null : _save,
                    child: Text(
                      _busy
                          ? 'Kaydediliyor…'
                          : 'Seçili $_selected hizmeti kaydet',
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

extension on List<String> {
  List<String> ifEmpty(List<String> fallback) => isEmpty ? fallback : this;
}
