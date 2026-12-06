import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../controllers/institution_controller.dart';
import '../../utils/org_terms.dart';
import '../../widgets/org_audience_fields.dart';
import '../../services/onboarding_service.dart';
import '../../services/service_catalog_service.dart';
import '../../services/setup_assist_service.dart';
import '../../utils/price_list_parser.dart';
import '../../widgets/support_chat.dart';
import '../../utils/service_templates.dart';
import 'price_import_page.dart';
import 'setup_describe_dialog.dart';
import 'setup_hours_editor.dart';
import 'setup_steps.dart';
import 'setup_widgets.dart';

part 'org_setup_wizard_ai.dart';

class OrgSetupWizard extends StatefulWidget {
  const OrgSetupWizard({
    super.key,
    required this.orgId,
    this.service,
    this.assist,
    this.catalog,
  });
  final String orgId;
  final OnboardingService? service;
  final SetupAssistService? assist;
  final ServiceCatalogService? catalog;
  @override
  State<OrgSetupWizard> createState() => _OrgSetupWizardState();
}

class _OrgSetupWizardState extends State<OrgSetupWizard> {
  late final OnboardingService _service = widget.service ?? OnboardingService();
  late final SetupAssistService _assist =
      widget.assist ?? SetupAssistService(orgId: widget.orgId);
  late final ServiceCatalogService _catalog =
      widget.catalog ?? ServiceCatalogService();

  /// From "İşletmenizi anlatın": offered on the services step.
  List<PriceRow> _toldServices = [];
  List<String> _toldRooms = [];
  int _hoursVersion = 0; // re-creates the hours editor after a fill-in
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController(), _type = TextEditingController();
  final _city = TextEditingController(), _district = TextEditingController();
  final _serviceName = TextEditingController(),
      _room = TextEditingController(text: 'Ana salon');
  final _price = TextEditingController(text: '0'),
      _duration = TextEditingController(text: '30');
  ServiceGroup? _group;
  ClientTerm? _term;
  Map<String, dynamic>? _state;
  Map<String, dynamic> _days = {};
  int _step = 0;
  bool _busy = false, _addService = false, _done = false;
  String? _error;
  static const _keys = [
    'profile',
    'hours',
    'services',
    'team',
    'channels', // informational, not stored by the backend
    'complete',
  ];
  static const _channelsStep = 4, _finalStep = 5;

  /// Same key the home page checks before opening the wizard automatically.
  static String dismissedKey(String orgId) =>
      'setup_wizard_dismissed_v1_$orgId';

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
    if (widget.assist == null) _assist.dispose();
    if (widget.catalog == null) _catalog.dispose();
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
      final g = (p['hizmetGrubu'] ?? '').toString();
      final t = (p['danisanTerimi'] ?? '').toString();
      _group = g.isEmpty ? null : ServiceGroup.fromKey(g);
      _term = t.isEmpty ? null : ClientTerm.fromKey(t);
      final completed = (data['progress']['completedSteps'] as List);
      setState(() {
        _state = data;
        _days = Map<String, dynamic>.from(data['workingHours'] as Map);
        final missing = _keys
            .take(4)
            .toList()
            .indexWhere((s) => !completed.contains(s));
        _step = missing >= 0
            ? missing
            : data['progress']['completed'] == true
            ? _finalStep
            : _channelsStep;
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
      'hizmetGrubu': _group?.key,
      'danisanTerimi': _term?.key,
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
    // Pressing the button is the confirmation; no extra checkbox needed.
    _ => {'confirmed': true},
  };

  Future<void> _save() async {
    if (_busy || _state == null || !(_form.currentState?.validate() ?? false))
      return;
    if (_step == _channelsStep) {
      setState(() {
        _step = _finalStep;
        _error = null;
      });
      return;
    }
    if (_step == 0 && (_group == null || _term == null)) {
      setState(
        () => _error =
            'Hizmet verdiğiniz grubu ve bu grubu nasıl tanımladığınızı seçin.',
      );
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
    final step = _keys[_step];
    try {
      final result = await _service.save(
        orgId: widget.orgId,
        revision: _state!['progress']['revision'] as int,
        step: step,
        payload: _payload(),
      );
      if (!mounted) return;
      if (_step == 0) _syncInstitution();
      final finished =
          step == 'complete' && result['progress']['completed'] == true;
      setState(() {
        _state = result;
        if (_step < _finalStep) _step++;
        _addService = (result['services'] as List).isEmpty;
        _serviceName.clear();
        _done = finished;
      });
      if (!finished) _celebrate(step);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _celebrate(String step) => showSetupCelebration(context, step);

  /// Seçilen terim ve grup uygulamanın geri kalanında hemen kullanılsın.
  void _syncInstitution() {
    if (!Get.isRegistered<InstitutionController>()) return;
    final kurum = Get.find<InstitutionController>();
    if (kurum.currentInstitutionId != widget.orgId) return;
    kurum.data.value = {
      ...kurum.data,
      'hizmetGrubu': _group?.key,
      'danisanTerimi': _term?.key,
    };
  }

  Future<void> _later() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(dismissedKey(widget.orgId), true);
    } catch (_) {
      // The wizard stays reachable from the menu even if this is not stored.
    }
    if (mounted) Navigator.of(context).pop();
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

  /// Lets the AI helpers in the part file update state.
  void _update(VoidCallback change) => setState(change);

  int get _openDays =>
      _days.values.where((d) => d is Map && d['isOpen'] == true).length;

  Widget _profileStep() => Column(
    children: [
      SetupDescribeCard(busy: _busy, onTap: _describe),
      const SetupHint(
        'Kurum adınız online randevu sayfanızda ve gönderdiğiniz WhatsApp mesajlarında görünür. İşletme türünü (örneğin kuaför, güzellik salonu, klinik) yazarsanız hizmet listenizi sizin için hazırlarız.',
      ),
      _field('Kurum adı', _name, max: 200),
      _field('İşletme türü', _type, max: 80),
      _field('Şehir', _city, max: 80),
      _field('İlçe', _district, max: 80, required: false),
      const SizedBox(height: 8),
      OrgAudienceFields(
        group: _group,
        term: _term,
        enabled: !_busy,
        onGroupChanged: (g) => setState(() => _group = g),
        onTermChanged: (t) => setState(() => _term = t),
      ),
      const SizedBox(height: 8),
    ],
  );

  Widget _servicesStep() => SetupServicesStep(
    services: _state!['services'] as List,
    roomCount: (_state!['rooms'] as List).length,
    busy: _busy,
    addService: _addService,
    onAddServiceChanged: (v) => setState(() => _addService = v),
    onQuickList: _quickList,
    manualFields: [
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
        keyboard: const TextInputType.numberWithOptions(decimal: true),
      ),
    ],
  );

  String get _buttonLabel => _busy
      ? 'Kaydediliyor…'
      : switch (_step) {
          3 => 'Ekip tamam, devam et',
          _channelsStep => 'Devam et',
          _finalStep => 'Kurulumu tamamla',
          _ => 'Kaydet ve devam et',
        };

  Step _stepOf(int i, String title, Widget Function() content) => Step(
    title: Text(title),
    isActive: _step >= i,
    state: _step > i ? StepState.complete : StepState.indexed,
    content: _step == i ? content() : const SizedBox.shrink(),
  );

  Widget _wizard() => Form(
    key: _form,
    // One scroll view for header and steps, so small screens keep room.
    child: ListView(
      children: [
        SetupProgressHeader(step: _step),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            'Her adım kaydedilir; istediğiniz zaman çıkıp kaldığınız yerden devam edebilirsiniz.',
          ),
        ),
        Stepper(
          physics: const NeverScrollableScrollPhysics(),
          currentStep: _step,
          onStepTapped: _busy
              ? null
              : (i) {
                  if (i <= _step) {
                    setState(() {
                      _step = i;
                      _error = null;
                    });
                  }
                },
          controlsBuilder: (context, details) => details.stepIndex == _step
              ? SetupControls(
                  error: _error,
                  busy: _busy,
                  label: _buttonLabel,
                  onSave: _save,
                  onBack: _step > 0 ? () => setState(() => _step--) : null,
                  onLater: _later,
                  onHelp: () => showSupportChat(
                    context,
                    initialQuestion: setupHelpQuestions[_step],
                  ),
                )
              : const SizedBox.shrink(),
          steps: [
            _stepOf(0, 'İşletme bilgileri', _profileStep),
            _stepOf(
              1,
              'Çalışma saatleri',
              () => Column(
                children: [
                  SetupHint(
                    '${Terms.yourMany} yalnız açık olduğunuz saatlerde online randevu alabilir. Öğle arası ve tatilleri sonra Ayarlar → Online Randevu ekranından ekleyebilirsiniz.',
                  ),
                  SetupHoursEditor(
                    key: ValueKey(_hoursVersion),
                    initial: _days,
                    onChanged: (v) => _days = v,
                  ),
                ],
              ),
            ),
            _stepOf(2, 'Mekan ve hizmet', _servicesStep),
            _stepOf(
              3,
              'Ekip',
              () => SetupTeamStep(
                staffCount: _state!['staffCount'] as int? ?? 1,
                busy: _busy,
                onEditStaff: _staff,
              ),
            ),
            _stepOf(
              _channelsStep,
              'İletişim kanalları (isteğe bağlı)',
              () => SetupChannelsContent(busy: _busy),
            ),
            _stepOf(
              _finalStep,
              'Son kontrol',
              () => SetupSummaryStep(
                state: _state!,
                openDays: _openDays,
                busy: _busy,
                onEdit: (i) => setState(() {
                  _step = i;
                  _error = null;
                }),
              ),
            ),
          ],
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Kurum kurulum sihirbazı'),
      actions: [
        if (!_done)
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
          child: _done
              ? SetupDoneView(onClose: () => Navigator.of(context).maybePop())
              : _state == null
              ? SetupLoadingView(busy: _busy, error: _error, onRetry: _load)
              : _wizard(),
        ),
      ),
    ),
  );
}
