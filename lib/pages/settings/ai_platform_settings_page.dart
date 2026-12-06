import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:kurum_takip/widgets/app_states.dart';
import 'package:kurum_takip/widgets/home_icon_button.dart';

import '../../controllers/institution_controller.dart';
import '../../controllers/user_controller.dart';
import '../../utils/org_terms.dart';
import '../../utils/permission_utils.dart';

/// AI asistanına yalnız bu kuruma özel talimatların girildiği ekran.
///
/// Talimatlar `kurumlar/{id}.bookingSettings.aiExtraContext` alanında saklanır
/// ve asistanın sistem talimatına eklenir.
class AiPlatformSettingsPage extends StatefulWidget {
  const AiPlatformSettingsPage({super.key});

  @override
  State<AiPlatformSettingsPage> createState() => _AiPlatformSettingsPageState();
}

class _AiPlatformSettingsPageState extends State<AiPlatformSettingsPage> {
  static const _maxLength = 1500;

  final InstitutionController _kurum = Get.find<InstitutionController>();
  final UserController _user = Get.find<UserController>();
  final _promptCtrl = TextEditingController();

  bool _isLoading = true;
  bool _isSaving = false;
  String? _errorMessage;

  String get _orgId =>
      _kurum.currentInstitutionId ?? (_user.data['kurumkodu'] ?? '').toString();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _promptCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      if (_orgId.isEmpty) throw StateError('Kurum bilgisine ulaşılamadı.');
      final doc = await FirebaseFirestore.instance
          .collection('kurumlar')
          .doc(_orgId)
          .get();
      final settings = doc.data()?['bookingSettings'];
      _promptCtrl.text = settings is Map
          ? (settings['aiExtraContext'] ?? '').toString()
          : '';
    } catch (e) {
      _errorMessage = 'Talimatlar yüklenemedi: ${friendlyError(e)}';
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _save() async {
    if (_isSaving) return;
    if (!isManagerUser(_user.data)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Talimatları yalnız yöneticiler değiştirebilir.'),
        ),
      );
      return;
    }
    setState(() => _isSaving = true);
    try {
      await FirebaseFirestore.instance.collection('kurumlar').doc(_orgId).set({
        'bookingSettings': {'aiExtraContext': _promptCtrl.text.trim()},
      }, SetOptions(merge: true));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('AI talimatları kaydedildi.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Kaydetme başarısız: ${friendlyError(e)}')),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  void _insert(String text) {
    final current = _promptCtrl.text.trimRight();
    final next = current.isEmpty ? text : '$current\n$text';
    if (next.length > _maxLength) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Talimat alanı dolu; önce metni kısaltın.'),
        ),
      );
      return;
    }
    setState(() {
      _promptCtrl.text = next;
      _promptCtrl.selection = TextSelection.collapsed(offset: next.length);
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI Asistan Talimatları'),
        actions: const [HomeIconButton()],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _errorMessage != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_errorMessage!, style: TextStyle(color: cs.error)),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: _load,
                      child: const Text('Tekrar dene'),
                    ),
                  ],
                ),
              ),
            )
          : SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 820),
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      _ExplanationCard(cs: cs, onInsert: _insert),
                      const SizedBox(height: 16),
                      Card(
                        margin: EdgeInsets.zero,
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                'Kuruma özel talimatlar',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: _promptCtrl,
                                minLines: 8,
                                maxLines: 16,
                                maxLength: _maxLength,
                                onChanged: (_) => setState(() {}),
                                decoration: const InputDecoration(
                                  hintText:
                                      'Asistanın kurumunuz hakkında bilmesi ve '
                                      'uyması gereken her şeyi madde madde yazın.',
                                  alignLabelWithHint: true,
                                  border: OutlineInputBorder(),
                                ),
                              ),
                              const SizedBox(height: 12),
                              FilledButton(
                                onPressed: _isSaving ? null : _save,
                                child: Text(
                                  _isSaving ? 'Kaydediliyor…' : 'Kaydet',
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

class _ExplanationCard extends StatelessWidget {
  const _ExplanationCard({required this.cs, required this.onInsert});
  final ColorScheme cs;
  final void Function(String text) onInsert;

  List<({String title, String example})> get _examples => [
    (
      title: 'Kurum ve uzmanlık bilgisi',
      example:
          '• Kurumumuz 2015\'ten beri lazer epilasyon ve cilt bakımı alanında hizmet veriyor.',
    ),
    (
      title: 'Kullanılan cihaz / ürünler',
      example:
          '• Lazer epilasyonda Candela GentleMax Pro (755 nm Alexandrite + 1064 nm Nd:YAG) kullanıyoruz.',
    ),
    (
      title: 'Öne çıkarılacak hizmet',
      example:
          '• ${Terms.manyDative} ilk olarak ücretsiz cilt analizi randevusunu öner.',
    ),
    (
      title: 'Özel kurallar',
      example:
          '• 18 yaş altı ${Terms.manyLower} için velinin yazılı onayı gereklidir.\n'
          '• İlk seanstan önce yama testi zorunludur.',
    ),
    (
      title: 'Seans aralıkları',
      example:
          '• Lazer epilasyon seansları arasında en az 4 hafta olmalıdır; daha erken tarih önerme.',
    ),
    (
      title: 'Kampanya / avantaj',
      example: '• Paket alan ${Terms.manyDativeLower} %10 indirim uygulanır.',
    ),
    (
      title: 'Hitap ve üslup',
      example:
          '• ${Terms.manyDative} "siz" diye hitap et, kısa ve sıcak cümleler kur.',
    ),
    (
      title: 'Yönlendirme',
      example:
          '• Fiyat pazarlığı veya şikâyet olursa kurumu telefonla aramasını öner.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.psychology_rounded, color: cs.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Bu alana ne yazabilirim?',
                    style: text.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Buraya yazdıklarınız yalnız sizin kurumunuzun AI asistanına '
              'eklenir. Asistan ${Terms.manyDativeLower} randevu verirken ve '
              'sorularını yanıtlarken bu bilgileri kullanır. Kısa, net ve '
              'madde madde yazın. Kişisel veri (telefon, kimlik, sağlık '
              'bilgisi) veya şifre yazmayın.',
              style: text.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            for (final e in _examples)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(e.title, style: text.labelLarge),
                          const SizedBox(height: 2),
                          Text(
                            e.example,
                            style: text.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Örneği ekle',
                      icon: const Icon(Icons.add_circle_outline),
                      onPressed: () => onInsert(e.example),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
