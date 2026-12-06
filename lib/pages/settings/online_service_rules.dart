import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../utils/org_terms.dart';

/// Online randevuda hangi hizmeti kimin alabileceği.
///
/// Kurallar hizmet (işlem) kaydında tutulur ve backend tarafından randevu
/// oluşturulurken denetlenir (server/service_eligibility.js):
///   onlineKimler: 'herkes' | 'yeni' | 'mevcut'
///   onlineOnKosul: { islemIds: [...], kategoriIds: [...] }
class OnlineServiceRulesCard extends StatelessWidget {
  const OnlineServiceRulesCard({super.key, required this.orgId});

  final String orgId;

  static const whoLabels = {
    'herkes': 'Herkes',
    'yeni': 'Sadece yeni müşteri',
    'mevcut': 'Sadece mevcut müşteri',
  };

  Future<_Catalog> _load() async {
    final categories = await FirebaseFirestore.instance
        .collection('kurumlar')
        .doc(orgId)
        .collection('islemKategorileri')
        .get();
    final catalog = _Catalog();
    for (final category in categories.docs) {
      final name = (category.data()['adi'] ?? '').toString();
      catalog.categories[category.id] = name;
      final ops = await category.reference.collection('islemler').get();
      for (final op in ops.docs) {
        catalog.operations.add(
          _Operation(
            id: op.id,
            categoryId: category.id,
            categoryName: name,
            ref: op.reference,
            data: op.data(),
          ),
        );
      }
    }
    catalog.operations.sort((a, b) {
      final byCategory = a.categoryName.compareTo(b.categoryName);
      return byCategory != 0 ? byCategory : a.name.compareTo(b.name);
    });
    return catalog;
  }

  @override
  Widget build(BuildContext context) {
    return _RulesBody(load: _load);
  }
}

class _RulesBody extends StatefulWidget {
  const _RulesBody({required this.load});

  final Future<_Catalog> Function() load;

  @override
  State<_RulesBody> createState() => _RulesBodyState();
}

class _RulesBodyState extends State<_RulesBody> {
  late Future<_Catalog> _future = widget.load();

  void _reload() => setState(() => _future = widget.load());

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return FutureBuilder<_Catalog>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Text(
            'Hizmetler yüklenemedi.',
            style: TextStyle(color: cs.error),
          );
        }
        if (!snapshot.hasData) {
          return const Padding(
            padding: EdgeInsets.all(12),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final catalog = snapshot.data!;
        final online = catalog.operations.where((op) => op.online).toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Örneğin "Deneme Atışı" yalnızca yeni ${Terms.manyLower} için, '
              'lazer hizmetleri ise daha önce herhangi bir lazer işlemi yapılmış '
              '${Terms.manyLower} için açılabilir. Aktif paketinde hizmet bulunan '
              '${Terms.lower} ön koşula takılmaz. Kurallar yalnızca online randevuda geçerlidir; '
              'takvimden elle randevu verebilirsiniz.',
              style: const TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 12),
            if (online.isEmpty)
              Text(
                'Online randevuya açık hizmet yok. Hizmetleri Ayarlar → İşlemler ekranından online randevuya açabilirsiniz.',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              )
            else
              for (final op in online)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(op.name),
                  subtitle: Text(
                    op.summary(catalog),
                    style: TextStyle(
                      color: op.hasRule ? cs.primary : cs.onSurfaceVariant,
                    ),
                  ),
                  trailing: const Icon(Icons.edit_outlined, size: 18),
                  onTap: () async {
                    final saved = await showModalBottomSheet<bool>(
                      context: context,
                      isScrollControlled: true,
                      showDragHandle: true,
                      builder: (_) => _RuleEditor(operation: op, catalog: catalog),
                    );
                    if (saved == true && mounted) _reload();
                  },
                ),
          ],
        );
      },
    );
  }
}

class _RuleEditor extends StatefulWidget {
  const _RuleEditor({required this.operation, required this.catalog});

  final _Operation operation;
  final _Catalog catalog;

  @override
  State<_RuleEditor> createState() => _RuleEditorState();
}

class _RuleEditorState extends State<_RuleEditor> {
  late String _who = widget.operation.who;
  late final Set<String> _categoryIds = {...widget.operation.categoryIds};
  late final Set<String> _operationIds = {...widget.operation.operationIds};
  bool _saving = false;

  Future<void> _save() async {
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      // "Sadece yeni müşteri" hizmetinde ön koşul anlamsızdır.
      final keepPrerequisites = _who != 'yeni';
      await widget.operation.ref.update({
        'onlineKimler': _who,
        'onlineOnKosul': {
          'kategoriIds': keepPrerequisites ? _categoryIds.toList() : <String>[],
          'islemIds': keepPrerequisites ? _operationIds.toList() : <String>[],
        },
      });
      navigator.pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      messenger.showSnackBar(
        const SnackBar(content: Text('Kural kaydedilemedi.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final catalog = widget.catalog;
    final others = catalog.operations
        .where((op) => op.id != widget.operation.id)
        .toList();
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          bottom: MediaQuery.viewInsetsOf(context).bottom + 16,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.85,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.operation.name,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 16),
              const Text(
                'Kimler alabilir',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              SegmentedButton<String>(
                segments: [
                  for (final entry in OnlineServiceRulesCard.whoLabels.entries)
                    ButtonSegment(value: entry.key, label: Text(entry.value)),
                ],
                selected: {_who},
                onSelectionChanged: (v) => setState(() => _who = v.first),
              ),
              if (_who == 'yeni') ...[
                const SizedBox(height: 8),
                Text(
                  'Daha önce hizmet almamış ${Terms.manyLower} görür. Aynı anda en fazla bir bekleyen randevu alınabilir.',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ] else ...[
                const SizedBox(height: 16),
                const Text(
                  'Önce yapılmış olmalı (isteğe bağlı)',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  'Seçtiklerinizden herhangi biri yapılmışsa hizmet açılır.',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 4),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final category in catalog.categories.entries) ...[
                        CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          value: _categoryIds.contains(category.key),
                          title: Text(
                            'Herhangi bir ${category.value} işlemi',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          onChanged: (v) => setState(
                            () => v == true
                                ? _categoryIds.add(category.key)
                                : _categoryIds.remove(category.key),
                          ),
                        ),
                        for (final op in others.where(
                          (op) => op.categoryId == category.key,
                        ))
                          CheckboxListTile(
                            dense: true,
                            contentPadding: const EdgeInsets.only(left: 24),
                            value:
                                _categoryIds.contains(category.key) ||
                                _operationIds.contains(op.id),
                            title: Text(op.name),
                            onChanged: _categoryIds.contains(category.key)
                                ? null
                                : (v) => setState(
                                    () => v == true
                                        ? _operationIds.add(op.id)
                                        : _operationIds.remove(op.id),
                                  ),
                          ),
                      ],
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Kaydet'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Catalog {
  final Map<String, String> categories = {};
  final List<_Operation> operations = [];
}

class _Operation {
  _Operation({
    required this.id,
    required this.categoryId,
    required this.categoryName,
    required this.ref,
    required Map<String, dynamic> data,
  }) : name = (data['adi'] ?? '').toString(),
       online = data['onlineAktif'] == true,
       who = OnlineServiceRulesCard.whoLabels.containsKey(data['onlineKimler'])
           ? data['onlineKimler'] as String
           : 'herkes',
       categoryIds = _ids(data['onlineOnKosul'], 'kategoriIds'),
       operationIds = _ids(data['onlineOnKosul'], 'islemIds');

  final String id;
  final String categoryId;
  final String categoryName;
  final DocumentReference<Map<String, dynamic>> ref;
  final String name;
  final bool online;
  final String who;
  final List<String> categoryIds;
  final List<String> operationIds;

  static List<String> _ids(dynamic raw, String key) {
    if (raw is! Map || raw[key] is! List) return const [];
    return (raw[key] as List).whereType<String>().toList();
  }

  bool get hasRule =>
      who != 'herkes' || categoryIds.isNotEmpty || operationIds.isNotEmpty;

  String summary(_Catalog catalog) {
    final parts = <String>[];
    if (who != 'herkes') parts.add(OnlineServiceRulesCard.whoLabels[who]!);
    final names = [
      for (final id in categoryIds)
        if (catalog.categories[id] != null)
          'herhangi bir ${catalog.categories[id]} işlemi',
      for (final id in operationIds)
        ...catalog.operations.where((op) => op.id == id).map((op) => op.name),
    ];
    if (names.isNotEmpty) parts.add('Önce: ${names.join(' veya ')}');
    return parts.isEmpty ? 'Herkes alabilir' : parts.join(' • ');
  }
}
