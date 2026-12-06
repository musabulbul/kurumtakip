part of 'org_setup_wizard.dart';

/// Quick service list and "describe your business": AI-assisted shortcuts
/// that only fill the wizard. The manager still reviews and saves.
extension _SetupAi on _OrgSetupWizardState {
  /// Sector template, photo, Excel or CSV; saving there completes the step.
  Future<void> _quickList() async {
    // Platform admins may have changed the catalog since the app shipped.
    _update(() => _busy = true);
    await _catalog.refresh();
    if (!mounted) return;
    _update(() => _busy = false);
    final state = _state!;
    final type = _type.text.trim();
    final told = {for (final r in _toldServices) r.name.toLowerCase()};
    final template = [
      ..._toldServices,
      ...serviceTemplateFor(
        type,
        group: _group?.key,
      ).where((r) => !told.contains(r.name.toLowerCase())),
    ];
    final result = await Navigator.of(context).push<Map<String, dynamic>>(
      MaterialPageRoute(
        builder: (_) => PriceImportPage(
          orgId: widget.orgId,
          revision: state['progress']['revision'] as int,
          onboarding: _service,
          existingServices: [
            for (final s in state['services'] as List) s['name'].toString(),
          ],
          rooms: [for (final r in state['rooms'] as List) r['name'].toString()],
          initialRows: template.isEmpty ? null : template,
          businessType: type,
          suggestedRooms: _toldRooms,
          setupAssist: _assist,
          hint: template.isEmpty
              ? null
              : '"$type" için olası tüm hizmetleri kategorilere ayırdık. Sunduklarınızı işaretleyip fiyatını yazın; bir kategoriyi tümden seçmek için başlığındaki kutuyu kullanın.',
        ),
      ),
    );
    if (result == null || !mounted) return;
    _update(() {
      _state = result;
      _error = null;
      _addService = false;
      if (_step == 2) _step++;
    });
    _celebrate('services');
  }

  /// Fills the wizard from the manager's own description; nothing is saved.
  Future<void> _describe() async {
    final s = await showDialog<SetupSuggestion>(
      context: context,
      builder: (_) => SetupDescribeDialog(assist: _assist),
    );
    if (s == null || !mounted) return;
    final p = s.profile;
    _update(() {
      for (final (key, c) in [
        ('kurumadi', _name),
        ('kurumturu', _type),
        ('il', _city),
        ('ilce', _district),
      ]) {
        if (p[key] != null) c.text = p[key]!;
      }
      if (p['hizmetGrubu'] != null) {
        _group = ServiceGroup.fromKey(p['hizmetGrubu']);
      }
      if (p['danisanTerimi'] != null) {
        _term = ClientTerm.fromKey(p['danisanTerimi']);
      }
      if (s.hours.isNotEmpty) {
        _days = {..._days, ...s.hours};
        _hoursVersion++;
      }
      if (s.rooms.isNotEmpty) {
        _toldRooms = s.rooms;
        _room.text = s.rooms.first;
      }
      if (s.services.isNotEmpty) _toldServices = s.services;
      _error = null;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Form dolduruldu. Her adımı kontrol edip "Kaydet ve devam et" deyin.',
        ),
      ),
    );
  }
}
