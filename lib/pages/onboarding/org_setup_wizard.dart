import 'package:flutter/material.dart';
import '../../services/onboarding_service.dart';
import '../settings/online_booking_settings_page.dart';
import 'setup_hours_editor.dart';

class OrgSetupWizard extends StatefulWidget {
  const OrgSetupWizard({super.key, required this.orgId, this.service});
  final String orgId;
  final OnboardingService? service;
  @override
  State<OrgSetupWizard> createState() => _OrgSetupWizardState();
}

class _OrgSetupWizardState extends State<OrgSetupWizard> {
  late final OnboardingService _service = widget.service ?? OnboardingService();
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController(), _type = TextEditingController();
  final _city = TextEditingController(), _district = TextEditingController();
  final _serviceName = TextEditingController(),
      _room = TextEditingController(text: 'Ana salon');
  final _price = TextEditingController(text: '0'),
      _duration = TextEditingController(text: '30');
  Map<String, dynamic>? _state;
  Map<String, dynamic> _days = {};
  int _step = 0;
  bool _busy = false,
      _addService = false,
      _teamConfirmed = false,
      _finishConfirmed = false;
  String? _error;
  static const _keys = ['profile', 'hours', 'services', 'team', 'complete'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _type,
      _city,
      _district,
      _serviceName,
      _room,
      _price,
      _duration,
    ]) {
      c.dispose();
    }
    if (widget.service == null) _service.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final data = await _service.load(widget.orgId);
      if (!mounted) return;
      final p = Map<String, dynamic>.from(data['profile'] as Map);
      _name.text = p['kurumadi'] ?? '';
      _type.text = p['kurumturu'] ?? '';
      _city.text = p['il'] ?? '';
      _district.text = p['ilce'] ?? '';
      final completed = (data['progress']['completedSteps'] as List);
      setState(() {
        _state = data;
        _days = Map<String, dynamic>.from(data['workingHours'] as Map);
        final missing = _keys
            .take(4)
            .toList()
            .indexWhere((s) => !completed.contains(s));
        _step = missing < 0 ? 4 : missing;
        _addService = (data['services'] as List).isEmpty;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? _required(String? s) =>
      s == null || s.trim().isEmpty ? 'Bu alan gerekli.' : null;
  Widget _field(
    String label,
    TextEditingController c, {
    bool required = true,
    int max = 120,
    TextInputType? keyboard,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: c,
      maxLength: max,
      keyboardType: keyboard,
      validator: required ? _required : null,
      decoration: InputDecoration(
        labelText: label,
        counterText: '',
        border: const OutlineInputBorder(),
      ),
    ),
  );

  Map<String, dynamic> _payload() => switch (_step) {
    0 => {
      'kurumadi': _name.text.trim(),
      'kurumturu': _type.text.trim(),
      'il': _city.text.trim(),
      'ilce': _district.text.trim(),
    },
    1 => {
      'days': {for (var i = 1; i <= 7; i++) '$i': _days['$i']},
    },
    2 => {
      'items': _addService
          ? [
              {
                'name': _serviceName.text.trim(),
                'room': _room.text.trim(),
                'price':
                    double.tryParse(_price.text.replaceAll(',', '.')) ?? -1,
                'durationMinutes': int.tryParse(_duration.text) ?? -1,
              },
            ]
          : [],
    },
    _ => {'confirmed': _step == 3 ? _teamConfirmed : _finishConfirmed},
  };

  Future<void> _save() async {
    if (_busy || _state == null || !(_form.currentState?.validate() ?? false))
      return;
    if ((_step == 3 && !_teamConfirmed) || (_step == 4 && !_finishConfirmed)) {
      setState(() => _error = 'Devam etmek için kontrol ettiğinizi onaylayın.');
      return;
    }
    if (_step == 2 &&
        _addService &&
        ((double.tryParse(_price.text.replaceAll(',', '.')) ?? -1) < 0 ||
            (int.tryParse(_duration.text) ?? 0) < 5 ||
            (int.tryParse(_duration.text) ?? 0) > 720)) {
      setState(
        () => _error = 'Fiyat sıfır veya pozitif, süre 5–720 dakika olmalı.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await _service.save(
        orgId: widget.orgId,
        revision: _state!['progress']['revision'] as int,
        step: _keys[_step],
        payload: _payload(),
      );
      if (!mounted) return;
      setState(() {
        _state = result;
        if (_step < 4) _step++;
        _addService = (result['services'] as List).isEmpty;
        _serviceName.clear();
      });
      if (result['progress']['completed'] == true && _step == 4) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Kurum kurulumu kaydedildi.')),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _staff() async {
    await Navigator.of(context).pushNamed('/kullanicilar');
    if (!mounted) return;
    try {
      final data = await _service.load(widget.orgId);
      if (mounted) setState(() => _state = data);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Kurum kurulum sihirbazı'),
      actions: [
        IconButton(
          onPressed: _busy ? null : _load,
          tooltip: 'Kurulumu yenile',
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: _state == null
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_busy) const CircularProgressIndicator(),
                      if (_error != null) Text(_error!),
                      const SizedBox(height: 16),
                      if (!_busy)
                        OutlinedButton(
                          onPressed: _load,
                          child: const Text('Tekrar dene'),
                        ),
                    ],
                  ),
                )
              : Form(
                  key: _form,
                  child: Column(
                    children: [
                      const Text(
                        'Adımları kaydederek ilerleyin. İstediğiniz zaman çıkıp Destek menüsünden kaldığınız yerden devam edebilirsiniz.',
                      ),
                      if (_state!['progress']['completed'] == true)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Text(
                            'Kurulum tamamlandı. Ayarlarınızı daha sonra düzenleyebilirsiniz.',
                          ),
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
                      Expanded(
                        child: Stepper(
                          currentStep: _step,
                          onStepTapped: _busy
                              ? null
                              : (i) {
                                  if (i <= _step)
                                    setState(() {
                                      _step = i;
                                      _error = null;
                                    });
                                },
                          controlsBuilder: (context, details) =>
                              details.stepIndex == _step
                              ? Padding(
                                  padding: const EdgeInsets.only(top: 16),
                                  child: Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      FilledButton(
                                        onPressed: _busy ? null : _save,
                                        child: Text(
                                          _busy
                                              ? 'Kaydediliyor…'
                                              : _step == 4
                                              ? 'Kurulumu tamamla'
                                              : 'Kaydet ve devam et',
                                        ),
                                      ),
                                      if (_step > 0)
                                        TextButton(
                                          onPressed: _busy
                                              ? null
                                              : () => setState(() => _step--),
                                          child: const Text('Geri'),
                                        ),
                                      TextButton(
                                        onPressed: _busy
                                            ? null
                                            : () => Navigator.of(context).pop(),
                                        child: const Text(
                                          'Daha sonra devam et',
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              : const SizedBox.shrink(),
                          steps: [
                            Step(
                              title: const Text('İşletme bilgileri'),
                              isActive: _step >= 0,
                              content: _step == 0
                                  ? Column(
                                      children: [
                                        _field('Kurum adı', _name, max: 200),
                                        _field('İşletme türü', _type, max: 80),
                                        _field('Şehir', _city, max: 80),
                                        _field(
                                          'İlçe',
                                          _district,
                                          max: 80,
                                          required: false,
                                        ),
                                      ],
                                    )
                                  : const SizedBox.shrink(),
                            ),
                            Step(
                              title: const Text('Çalışma saatleri'),
                              isActive: _step >= 1,
                              content: _step == 1
                                  ? SetupHoursEditor(
                                      initial: _days,
                                      onChanged: (v) => _days = v,
                                    )
                                  : const SizedBox.shrink(),
                            ),
                            Step(
                              title: const Text('Mekan ve hizmet'),
                              isActive: _step >= 2,
                              content: _step == 2
                                  ? Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${(_state!['rooms'] as List).length} mekan, ${(_state!['services'] as List).length} hizmet tanımlı.',
                                        ),
                                        for (final s
                                            in (_state!['services'] as List)
                                                .take(6))
                                          ListTile(
                                            dense: true,
                                            contentPadding: EdgeInsets.zero,
                                            leading: const Icon(
                                              Icons.check_circle_outline,
                                            ),
                                            title: Text(s['name'].toString()),
                                          ),
                                        if ((_state!['services'] as List)
                                            .isNotEmpty)
                                          CheckboxListTile(
                                            contentPadding: EdgeInsets.zero,
                                            title: const Text(
                                              'Yeni bir hizmet de eklemek istiyorum',
                                            ),
                                            value: _addService,
                                            onChanged: _busy
                                                ? null
                                                : (v) => setState(
                                                    () => _addService =
                                                        v ?? false,
                                                  ),
                                          ),
                                        if (_addService) ...[
                                          _field('Mekan adı', _room, max: 80),
                                          _field('Hizmet adı', _serviceName),
                                          _field(
                                            'Hizmet süresi (dakika)',
                                            _duration,
                                            keyboard: TextInputType.number,
                                          ),
                                          _field(
                                            'Hizmet fiyatı (TL)',
                                            _price,
                                            keyboard:
                                                const TextInputType.numberWithOptions(
                                                  decimal: true,
                                                ),
                                          ),
                                          const Text(
                                            'Hizmet online randevuya kapalı oluşturulur. Detaylı ayarlardan personel ve online görünürlüğü belirleyebilirsiniz.',
                                          ),
                                        ],
                                      ],
                                    )
                                  : const SizedBox.shrink(),
                            ),
                            Step(
                              title: const Text('Ekip'),
                              isActive: _step >= 3,
                              content: _step == 3
                                  ? Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${_state!['staffCount']} aktif kullanıcı var. Tek başınıza çalışıyorsanız yönetici hesabınız yeterli.',
                                        ),
                                        const SizedBox(height: 8),
                                        OutlinedButton.icon(
                                          onPressed: _busy ? null : _staff,
                                          icon: const Icon(
                                            Icons.group_outlined,
                                          ),
                                          label: const Text(
                                            'Personel ve yetkileri düzenle',
                                          ),
                                        ),
                                        CheckboxListTile(
                                          contentPadding: EdgeInsets.zero,
                                          title: const Text(
                                            'Ekip ve kullanıcı yetkilerini kontrol ettim.',
                                          ),
                                          value: _teamConfirmed,
                                          onChanged: _busy
                                              ? null
                                              : (v) => setState(
                                                  () => _teamConfirmed =
                                                      v ?? false,
                                                ),
                                        ),
                                      ],
                                    )
                                  : const SizedBox.shrink(),
                            ),
                            Step(
                              title: const Text('Son kontrol'),
                              isActive: _step >= 4,
                              content: _step == 4
                                  ? Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text('${_name.text} · ${_city.text}'),
                                        const SizedBox(height: 8),
                                        const Text(
                                          'Kurulumun tamamlanması online randevuyu kendiliğinden açmaz. Hizmet/personel eşleştirmelerini ve müşteriye gösterilecek bilgileri ayrıca kontrol edin.',
                                        ),
                                        OutlinedButton(
                                          onPressed: _busy
                                              ? null
                                              : () => Navigator.of(context).push(
                                                  MaterialPageRoute<void>(
                                                    builder: (_) =>
                                                        const OnlineBookingSettingsPage(),
                                                  ),
                                                ),
                                          child: const Text(
                                            'Online randevu ayarları',
                                          ),
                                        ),
                                        CheckboxListTile(
                                          contentPadding: EdgeInsets.zero,
                                          title: const Text(
                                            'Bilgileri kontrol ettim; kurulumu tamamlamak istiyorum.',
                                          ),
                                          value: _finishConfirmed,
                                          onChanged: _busy
                                              ? null
                                              : (v) => setState(
                                                  () => _finishConfirmed =
                                                      v ?? false,
                                                ),
                                        ),
                                      ],
                                    )
                                  : const SizedBox.shrink(),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    ),
  );
}
