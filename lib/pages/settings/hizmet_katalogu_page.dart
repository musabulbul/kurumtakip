import 'package:flutter/material.dart';

import '../../services/service_catalog_service.dart';
import '../../utils/service_templates.dart';

class _Service {
  _Service(this.name, this.minutes);
  String name;
  int? minutes;
}

class _Category {
  _Category(this.name, this.services);
  String name;
  final List<_Service> services;
}

class _Sector {
  _Sector(this.id, this.label, this.keywords, this.categories);
  final String id;
  String label, keywords;
  final List<_Category> categories;

  factory _Sector.from(ServiceSector s) =>
      _Sector(s.id, s.label, s.keywords.join(', '), [
        for (final (name, services) in s.categories)
          _Category(name, [for (final (n, m) in services) _Service(n, m)]),
      ]);

  ServiceSector toSector() => ServiceSector(
    id,
    label.trim(),
    [
      for (final k in keywords.split(','))
        if (k.trim().isNotEmpty)
          k.trim().replaceAll('İ', 'i').replaceAll('I', 'ı').toLowerCase(),
    ],
    [
      for (final c in categories)
        (
          c.name.trim(),
          [for (final s in c.services) (s.name.trim(), s.minutes ?? 0)],
        ),
    ],
  );

  int get serviceCount => categories.fold(0, (n, c) => n + c.services.length);
}

/// Mebs platform admins edit the setup wizard's sector → category → service
/// catalog here. Saved to the server, so salons see changes without an app
/// update.
class HizmetKataloguPage extends StatefulWidget {
  const HizmetKataloguPage({super.key, this.service});
  final ServiceCatalogService? service;
  @override
  State<HizmetKataloguPage> createState() => _HizmetKataloguPageState();
}

class _HizmetKataloguPageState extends State<HizmetKataloguPage> {
  late final ServiceCatalogService _service =
      widget.service ?? ServiceCatalogService();
  List<_Sector> _sectors = [];
  int _generation = 0;
  bool _busy = true, _dirty = false, _fromServer = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    if (widget.service == null) _service.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final sectors = await _service.load();
      _fromServer = ServiceCatalog.version > 0;
      _sectors = [for (final s in sectors) _Sector.from(s)];
      _dirty = false;
      _generation++;
    } catch (e) {
      _error = e.toString();
      if (_sectors.isEmpty) {
        _sectors = [for (final s in ServiceCatalog.current) _Sector.from(s)];
        _generation++;
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  String? _problem() {
    for (final s in _sectors) {
      if (s.label.trim().isEmpty) return 'Sektör adı boş olamaz.';
      for (final c in s.categories) {
        if (c.name.trim().isEmpty) return '${s.label}: kategori adı boş.';
        for (final x in c.services) {
          if (x.name.trim().isEmpty) return '${c.name}: hizmet adı boş.';
          final m = x.minutes;
          if (m == null || m < 5 || m > 720) {
            return '${x.name}: süre 5–720 dakika olmalı.';
          }
        }
      }
    }
    return null;
  }

  Future<void> _save() async {
    final problem = _problem();
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _service.save([for (final s in _sectors) s.toSector()]);
      _fromServer = true;
      _dirty = false;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Katalog kaydedildi. Kurulumda hemen kullanılır.'),
          ),
        );
      }
    } catch (e) {
      _error = e.toString();
    }
    if (mounted) setState(() => _busy = false);
  }

  void _edit(VoidCallback change) => setState(() {
    change();
    _dirty = true;
  });

  String _newId(String label) {
    final base = label
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    var id = base.isEmpty ? 'sektor' : base;
    if (id.length > 30) id = id.substring(0, 30);
    var n = 1;
    final taken = {for (final s in _sectors) s.id};
    final first = id;
    while (taken.contains(id)) {
      id = '$first-${++n}';
    }
    return id;
  }

  Widget _text(
    String key,
    String label,
    String value,
    ValueChanged<String> set, {
    double? width,
    bool number = false,
    int max = 120,
  }) {
    final field = TextFormField(
      key: ValueKey('$_generation-$key'),
      initialValue: value,
      enabled: !_busy,
      maxLength: max,
      keyboardType: number ? TextInputType.number : null,
      onChanged: (v) => _edit(() => set(v)),
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        counterText: '',
        border: const OutlineInputBorder(),
      ),
    );
    return width == null ? field : SizedBox(width: width, child: field);
  }

  Widget _category(_Sector s, _Category c) {
    final key = '${s.id}-${identityHashCode(c)}';
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ExpansionTile(
        title: Text(c.name.isEmpty ? '(adsız kategori)' : c.name),
        subtitle: Text('${c.services.length} hizmet'),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        children: [
          Row(
            children: [
              Expanded(
                child: _text('$key-name', 'Kategori adı', c.name, (v) {
                  c.name = v;
                }, max: 80),
              ),
              IconButton(
                tooltip: 'Kategoriyi sil',
                onPressed: _busy
                    ? null
                    : () => _edit(() => s.categories.remove(c)),
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final x in c.services)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  Expanded(
                    child: _text(
                      '$key-${identityHashCode(x)}-n',
                      'Hizmet',
                      x.name,
                      (v) => x.name = v,
                    ),
                  ),
                  const SizedBox(width: 8),
                  _text(
                    '$key-${identityHashCode(x)}-m',
                    'Süre (dk)',
                    '${x.minutes ?? ''}',
                    (v) => x.minutes = int.tryParse(v.trim()),
                    width: 100,
                    number: true,
                    max: 3,
                  ),
                  IconButton(
                    tooltip: 'Hizmeti sil',
                    onPressed: _busy
                        ? null
                        : () => _edit(() => c.services.remove(x)),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _busy
                  ? null
                  : () => _edit(() => c.services.add(_Service('', 30))),
              icon: const Icon(Icons.add),
              label: const Text('Hizmet ekle'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sector(_Sector s) => Card(
    margin: const EdgeInsets.symmetric(vertical: 6),
    child: ExpansionTile(
      title: Text(s.label.isEmpty ? '(adsız sektör)' : s.label),
      subtitle: Text(
        '${s.categories.length} kategori · ${s.serviceCount} hizmet · kimlik: ${s.id}',
      ),
      childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      children: [
        Row(
          children: [
            Expanded(
              child: _text('${s.id}-label', 'Sektör adı', s.label, (v) {
                s.label = v;
              }, max: 60),
            ),
            IconButton(
              tooltip: 'Sektörü sil',
              onPressed: _busy ? null : () => _edit(() => _sectors.remove(s)),
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _text(
          '${s.id}-kw',
          'Eşleşen işletme türleri (virgülle)',
          s.keywords,
          (v) => s.keywords = v,
          max: 1200,
        ),
        const SizedBox(height: 4),
        Text(
          'Kurulumda yazılan işletme türü bu kelimelerden birini içerirse bu sektörün listesi önerilir.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        for (final c in s.categories) _category(s, c),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _busy
                ? null
                : () => _edit(() => s.categories.add(_Category('', []))),
            icon: const Icon(Icons.add),
            label: const Text('Kategori ekle'),
          ),
        ),
      ],
    ),
  );

  Future<void> _addSector() async {
    final c = TextEditingController();
    final label = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Yeni sektör'),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLength: 60,
          decoration: const InputDecoration(labelText: 'Sektör adı'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, c.text.trim()),
            child: const Text('Ekle'),
          ),
        ],
      ),
    );
    if (label == null || label.isEmpty) return;
    _edit(() => _sectors.add(_Sector(_newId(label), label, '', [])));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Hizmet kataloğu'),
      actions: [
        IconButton(
          tooltip: 'Yenile',
          onPressed: _busy ? null : _load,
          icon: const Icon(Icons.refresh),
        ),
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: FilledButton(
            onPressed: _busy || !_dirty ? null : _save,
            child: Text(_busy ? 'Bekleyin…' : 'Kaydet'),
          ),
        ),
      ],
    ),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: _busy ? null : _addSector,
      icon: const Icon(Icons.add),
      label: const Text('Sektör ekle'),
    ),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
          children: [
            Text(
              _fromServer
                  ? 'Kurulum sihirbazındaki hazır listeler. Kaydettiğiniz değişiklikler tüm kurumlara uygulama güncellemesi gerekmeden yansır.'
                  : 'Sunucuda henüz katalog yok; aşağıda uygulamadaki varsayılan liste görünüyor. İlk kaydınızla sunucuya yazılır ve bundan sonra buradan yönetilir.',
            ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: LinearProgressIndicator(),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 8),
            for (final s in _sectors) _sector(s),
          ],
        ),
      ),
    ),
  );
}
