import 'package:flutter/material.dart';

/// Collects invoice details. Returns the profile map, or null when cancelled.
/// The T.C. identity number is never sent back by the server; leaving it empty
/// keeps the stored one. It is required only when [requireIdentity] is set
/// (the iyzico payment provider needs it).
Future<Map<String, dynamic>?> showBillingProfileForm(
  BuildContext context,
  Map<String, dynamic>? current, {
  bool requireIdentity = false,
}) => showDialog<Map<String, dynamic>>(
  context: context,
  builder: (_) => _BillingProfileDialog(
    current: current ?? const {},
    requireIdentity: requireIdentity,
  ),
);

class _BillingProfileDialog extends StatefulWidget {
  const _BillingProfileDialog({
    required this.current,
    required this.requireIdentity,
  });
  final Map<String, dynamic> current;
  final bool requireIdentity;
  @override
  State<_BillingProfileDialog> createState() => _BillingProfileDialogState();
}

class _BillingProfileDialogState extends State<_BillingProfileDialog> {
  final _form = GlobalKey<FormState>();
  late String _type = widget.current['type'] == 'kurumsal'
      ? 'kurumsal'
      : 'bireysel';
  late final Map<String, TextEditingController> _c = {
    for (final k in [
      'name',
      'surname',
      'identityNumber',
      'email',
      'phone',
      'address',
      'city',
      'district',
      'companyTitle',
      'taxOffice',
      'taxNumber',
    ])
      k: TextEditingController(
        text: k == 'identityNumber'
            ? ''
            : (widget.current[k] ?? '').toString().replaceFirst('+90', ''),
      ),
  };

  bool get _hasStoredId =>
      (widget.current['identityNumberHint'] ?? '').toString().isNotEmpty;

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  String? _required(String? v) =>
      v == null || v.trim().isEmpty ? 'Bu alan gerekli.' : null;

  Widget _field(
    String key,
    String label, {
    String? Function(String?)? validator,
    TextInputType? keyboard,
    String? helper,
    int max = 120,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: _c[key],
      keyboardType: keyboard,
      maxLength: max,
      validator: validator ?? _required,
      decoration: InputDecoration(
        labelText: label,
        helperText: helper,
        counterText: '',
        border: const OutlineInputBorder(),
      ),
    ),
  );

  void _submit() {
    if (!(_form.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop({
      'type': _type,
      for (final e in _c.entries) e.key: e.value.text.trim(),
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Fatura bilgileri'),
    content: SizedBox(
      width: 520,
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'bireysel', label: Text('Bireysel')),
                  ButtonSegment(value: 'kurumsal', label: Text('Şirket')),
                ],
                selected: {_type},
                onSelectionChanged: (v) => setState(() => _type = v.first),
              ),
              const SizedBox(height: 16),
              if (_type == 'kurumsal') ...[
                _field('companyTitle', 'Şirket unvanı', max: 200),
                _field('taxOffice', 'Vergi dairesi', max: 80),
                _field(
                  'taxNumber',
                  'Vergi numarası',
                  keyboard: TextInputType.number,
                  max: 10,
                  validator: (v) => RegExp(r'^\d{10}$').hasMatch(v ?? '')
                      ? null
                      : '10 haneli vergi numarası girin.',
                ),
              ],
              _field('name', 'Yetkili adı', max: 60),
              _field('surname', 'Yetkili soyadı', max: 60),
              _field(
                'identityNumber',
                widget.requireIdentity
                    ? 'T.C. kimlik no'
                    : 'T.C. kimlik no (isteğe bağlı)',
                keyboard: TextInputType.number,
                max: 11,
                helper: _hasStoredId
                    ? 'Kayıtlı: ${widget.current['identityNumberHint']}. Değiştirmeyecekseniz boş bırakın.'
                    : widget.requireIdentity
                    ? 'Ödeme sağlayıcısı tarafından zorunlu tutulur.'
                    : 'Bireysel faturada isterseniz yazdırılır.',
                validator: (v) {
                  final s = (v ?? '').trim();
                  if (s.isEmpty && (_hasStoredId || !widget.requireIdentity)) {
                    return null;
                  }
                  return RegExp(r'^[1-9]\d{10}$').hasMatch(s)
                      ? null
                      : '11 haneli T.C. kimlik numarası girin.';
                },
              ),
              _field(
                'email',
                'E-posta (fatura gönderimi)',
                keyboard: TextInputType.emailAddress,
                max: 160,
                validator: (v) =>
                    RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(v ?? '')
                    ? null
                    : 'Geçerli bir e-posta girin.',
              ),
              _field(
                'phone',
                'Cep telefonu (5XX XXX XX XX)',
                keyboard: TextInputType.phone,
                max: 16,
                validator: (v) {
                  final d = (v ?? '')
                      .replaceAll(RegExp(r'\D'), '')
                      .replaceFirst(RegExp(r'^(90|0)'), '');
                  return RegExp(r'^5\d{9}$').hasMatch(d)
                      ? null
                      : 'Geçerli bir cep telefonu girin.';
                },
              ),
              _field('address', 'Fatura adresi', max: 300),
              _field('city', 'İl', max: 60),
              _field('district', 'İlçe', max: 60, validator: (_) => null),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Vazgeç'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Kaydet')),
    ],
  );
}
