import 'package:flutter/material.dart';

import '../../services/setup_assist_service.dart';
import '../../utils/price_list_parser.dart';

const _dayNames = ['Pzt', 'Sal', 'Çar', 'Per', 'Cum', 'Cmt', 'Paz'];
const _fieldNames = {
  'kurumadi': 'Kurum adı',
  'kurumturu': 'İşletme türü',
  'il': 'Şehir',
  'ilce': 'İlçe',
  'hizmetGrubu': 'Hizmet grubu',
  'danisanTerimi': 'Müşteri terimi',
};

/// "İşletmenizi anlatın": the manager writes a few sentences, the assistant
/// suggests wizard values, and the manager confirms before anything is
/// filled in. Pops with the [SetupSuggestion] to apply.
class SetupDescribeDialog extends StatefulWidget {
  const SetupDescribeDialog({super.key, required this.assist});
  final SetupAssistService assist;
  @override
  State<SetupDescribeDialog> createState() => _SetupDescribeDialogState();
}

class _SetupDescribeDialogState extends State<SetupDescribeDialog> {
  final _text = TextEditingController();
  SetupSuggestion? _result;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _ask() async {
    final text = _text.text.trim();
    if (text.length < 10) {
      setState(() => _error = 'Birkaç cümleyle biraz daha anlatın.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await widget.assist.describe(text);
      if (mounted) setState(() => _result = r);
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = e is PriceImportException
              ? e.toString()
              : const PriceImportException('assist_failed').toString(),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _hours(SetupSuggestion s) => [
    for (var d = 1; d <= 7; d++)
      if (s.hours['$d'] case final h?)
        h['isOpen'] == true
            ? '${_dayNames[d - 1]} ${h['windows'][0]['start']}–${h['windows'][0]['end']}'
            : '${_dayNames[d - 1]} kapalı',
  ].join(', ');

  Widget _summary(SetupSuggestion s) {
    Widget line(IconData icon, String text) => ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, size: 20),
      title: Text(text),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Şunları anladım. Formu bunlarla dolduralım mı?'),
        const SizedBox(height: 8),
        for (final e in s.profile.entries)
          line(
            Icons.storefront_outlined,
            '${_fieldNames[e.key] ?? e.key}: ${e.value}',
          ),
        if (s.hours.isNotEmpty) line(Icons.schedule_outlined, _hours(s)),
        if (s.rooms.isNotEmpty)
          line(Icons.chair_outlined, 'Mekanlar: ${s.rooms.join(', ')}'),
        if (s.services.isNotEmpty)
          line(
            Icons.content_cut_outlined,
            'Hizmetler: ${s.services.map((r) => r.price == null ? r.name : '${r.name} (${r.price!.toStringAsFixed(0)} TL)').join(', ')}',
          ),
        const SizedBox(height: 8),
        Text(
          'Hiçbir şey kaydedilmez; her adımı yine siz kontrol edip kaydedersiniz.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    return AlertDialog(
      title: const Text('İşletmenizi anlatın, formu biz dolduralım'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: result != null
              ? _summary(result)
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: _text,
                      enabled: !_busy,
                      autofocus: true,
                      minLines: 4,
                      maxLines: 8,
                      maxLength: 1500,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        hintText:
                            'Örn. Antalya Muratpaşa\'da "Salon Bella" adında bir kuaförüz, kadın ve erkek müşterilere bakıyoruz. 3 koltuğumuz var. Hafta içi 09:00-19:00, cumartesi 10:00-17:00 açığız, pazar kapalı. Saç kesimi 400 TL, fön 250 TL, boya 1.200 TL.',
                        hintMaxLines: 6,
                      ),
                    ),
                    Text(
                      'Yazdıklarınız forma yerleştirilmek üzere Mebs yapay zekâ servisine gönderilir. Müşteri bilgisi yazmayın.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (_busy)
                      const Padding(
                        padding: EdgeInsets.only(top: 12),
                        child: LinearProgressIndicator(),
                      ),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          _error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Vazgeç'),
        ),
        if (result != null) ...[
          TextButton(
            onPressed: () => setState(() => _result = null),
            child: const Text('Düzelt'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, result),
            child: const Text('Formu doldur'),
          ),
        ] else
          FilledButton(
            onPressed: _busy ? null : _ask,
            child: Text(_busy ? 'Anlıyorum…' : 'Devam et'),
          ),
      ],
    );
  }
}
