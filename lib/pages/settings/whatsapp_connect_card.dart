import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart' as launcher;

import '../../services/whatsapp_connect_service.dart';

/// Meta's billing settings, where the organization adds the payment method
/// for its WhatsApp template messages.
final metaBillingUrl = Uri.parse(
  'https://business.facebook.com/billing_hub/payment_settings',
);

Future<bool> _openExternal(Uri uri) => launcher.launchUrl(
  uri,
  mode: launcher.LaunchMode.externalApplication,
  webOnlyWindowName: '_blank',
);

/// WhatsApp Business on the organization's channel screen: the manager connects
/// the number themselves (Meta Embedded Signup in a browser tab) and sees the
/// display name review, template approvals and payment method warnings.
/// When self-service is not configured on the platform, [fallback] (the
/// request form) is shown instead.
class WhatsAppConnectCard extends StatefulWidget {
  const WhatsAppConnectCard({
    super.key,
    required this.orgId,
    required this.fallback,
    this.api,
    this.openUrl,
  });

  final String orgId;
  final Widget fallback;
  final WhatsAppConnectApi? api;
  final Future<bool> Function(Uri uri)? openUrl;

  @override
  State<WhatsAppConnectCard> createState() => _WhatsAppConnectCardState();
}

class _WhatsAppConnectCardState extends State<WhatsAppConnectCard>
    with WidgetsBindingObserver {
  late final WhatsAppConnectApi _api = widget.api ?? WhatsAppConnectService();
  late final Future<bool> Function(Uri) _open = widget.openUrl ?? _openExternal;
  WhatsAppConnectStatus? _status;
  String? _error;
  bool _busy = false;
  _NumberUse? _numberUse;

  /// A number used in the normal WhatsApp app leaves it: the manager confirms.
  bool _leaveAccepted = false;

  /// The signup page was opened; the status is refreshed when the app is back.
  bool _waiting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _waiting) _load();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final status = await _api.status(widget.orgId);
      if (!mounted) return;
      setState(() {
        _status = status;
        if (status.connected) _waiting = false;
      });
    } catch (error) {
      if (mounted) {
        setState(
          () =>
              _error = error is StateError ? error.message : 'Durum alınamadı.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _show(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _connect() async {
    setState(() => _busy = true);
    try {
      // Only a WhatsApp Business app number can stay in the phone app (coexistence).
      final url = await _api.start(
        widget.orgId,
        coexistence: _numberUse == _NumberUse.businessApp,
      );
      final opened = await _open(url);
      if (!mounted) return;
      if (!opened) {
        _show('Bağlantı sayfası açılamadı.');
      } else {
        setState(() => _waiting = true);
      }
    } catch (error) {
      if (mounted) {
        _show(error is StateError ? error.message : 'İşlem tamamlanamadı.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnect() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('WhatsApp bağlantısı kaldırılsın mı?'),
        content: const Text(
          'Otomatik bildirimler ve AI yanıtları durur, gelen mesajlar artık uygulamaya düşmez. '
          'Numaranızı yeniden telefondaki WhatsApp uygulamasında kullanabilirsiniz. '
          'İstediğiniz zaman tekrar bağlayabilirsiniz.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Bağlantıyı kaldır'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _busy = true);
    try {
      await _api.disconnect(widget.orgId);
      await _load();
      if (mounted) _show('WhatsApp bağlantısı kaldırıldı.');
    } catch (error) {
      if (mounted) {
        _show(error is StateError ? error.message : 'İşlem tamamlanamadı.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    // Status unknown (e.g. offline): the request form still works.
    if (status == null && _error != null) return widget.fallback;
    if (status == null) {
      return Card(
        margin: const EdgeInsets.only(bottom: 16),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: const Center(child: CircularProgressIndicator()),
        ),
      );
    }
    // Self-service off, or a number set up by support: the existing card.
    if (!status.signupAvailable && !status.connected) return widget.fallback;
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.chat_outlined),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'WhatsApp Business',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (_busy)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (status.connected)
              ..._connected(status)
            else
              ..._notConnected(status),
          ],
        ),
      ),
    );
  }

  List<Widget> _connected(WhatsAppConnectStatus s) {
    final cs = Theme.of(context).colorScheme;
    final name = switch (s.nameStatus) {
      'APPROVED' || 'AVAILABLE_WITHOUT_REVIEW' => null,
      'PENDING_REVIEW' || 'PENDING' =>
        'Müşterilerin göreceği ad Meta tarafından inceleniyor (genelde 1–2 gün). Bu sürede mesajlar gider; müşteri adınız yerine numaranızı görebilir.',
      'DECLINED' =>
        'Müşterilerin göreceği ad Meta tarafından reddedildi. Meta\'nın WhatsApp Yöneticisi\'nden tabelanızdaki adla aynı bir ad girin (ör. "Mebs Güzellik"); yalnızca "Güzellik Salonu" gibi genel adlar kabul edilmez.',
      _ => null,
    };
    final allApproved =
        s.templatesTotal != null && s.templatesApproved == s.templatesTotal;
    final templates = s.templatesTotal == null
        ? null
        : allApproved
        ? 'Otomatik mesajlar Meta onayından geçti; hatırlatma ve bildirimler gidiyor.'
        : 'Otomatik mesajlar Meta onayında: ${s.templatesApproved}/${s.templatesTotal} onaylandı'
              '${(s.templatesRejected ?? 0) > 0 ? ', ${s.templatesRejected} reddedildi (destek ekibimiz ilgileniyor)' : ''}. '
              'Onay genelde birkaç dakika, en fazla bir gün sürer; onaylanan mesajlar hemen gitmeye başlar.';
    return [
      Row(
        children: [
          const Icon(Icons.check_circle, color: Colors.green, size: 20),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              [
                'Bağlı',
                if (s.phone.isNotEmpty) s.phone,
                if (s.verifiedName.isNotEmpty) s.verifiedName,
              ].join(' • '),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      const Text(
        'Müşterilerinize hatırlatma ve randevu mesajları bu numaradan otomatik gider; size yazdıklarında AI yanıtlar. '
        'Tüm konuşmaları menüdeki WhatsApp Mesajları ekranında görebilirsiniz.',
      ),
      if (name != null) ...[const SizedBox(height: 8), Text(name)],
      if (templates != null) ...[const SizedBox(height: 8), Text(templates)],
      const SizedBox(height: 12),
      if (s.paymentIssue)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          margin: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(
            color: cs.errorContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            'Hatırlatma ve bildirim mesajlarınız gönderilemedi: Meta hesabınızda ödeme yöntemi yok. '
            'Aşağıdaki düğmeyle Meta\'da kartınızı ekleyin; mesajlar kendiliğinden yeniden gitmeye başlar.',
            style: TextStyle(color: cs.onErrorContainer),
          ),
        )
      else
        Text(
          'Hatırlatma, randevu bilgisi ve doğum günü mesajlarının ücretini Meta kartınızdan çeker. '
          'Kartınızı Meta\'da eklemediyseniz bu mesajlar gitmez. Müşterilerinizin yazdığı mesajlara verilen yanıtlar ücretsizdir.',
          style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
        ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            onPressed: () => _open(metaBillingUrl),
            icon: const Icon(Icons.credit_card),
            label: const Text('Meta\'da ödeme yöntemi'),
          ),
          TextButton.icon(
            onPressed: _busy ? null : _load,
            icon: const Icon(Icons.refresh),
            label: const Text('Durumu yenile'),
          ),
          TextButton(
            onPressed: _busy ? null : _disconnect,
            style: TextButton.styleFrom(foregroundColor: cs.error),
            child: const Text('Bağlantıyı kaldır'),
          ),
        ],
      ),
    ];
  }

  Widget _numberOption(_NumberUse value, String title, String detail) =>
      RadioListTile<_NumberUse>(
        contentPadding: EdgeInsets.zero,
        value: value,
        enabled: !_busy,
        title: Text(title),
        subtitle: Text(detail),
      );

  List<Widget> _notConnected(WhatsAppConnectStatus s) {
    final cs = Theme.of(context).colorScheme;
    final small = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);
    final ready =
        _numberUse != null &&
        (_numberUse != _NumberUse.personalApp || _leaveAccepted);
    return [
      if (s.setupError != null)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: cs.errorContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            'Son bağlama denemesi tamamlanamadı: ${s.setupError}. '
            'Aşağıdaki adımları kontrol edip tekrar deneyebilirsiniz; destek ekibimiz de bilgilendirildi.',
            style: TextStyle(color: cs.onErrorContainer),
          ),
        ),
      const Text(
        'Kurumunuzun WhatsApp numarasını birkaç dakikada kendiniz bağlayabilirsiniz. '
        'Bağlandığında hatırlatma ve randevu mesajları bu numaradan otomatik gider, müşterilerinizin yazdığı mesajları AI yanıtlar.',
      ),
      const SizedBox(height: 12),
      Text(
        'Başlamadan önce hazırlayın',
        style: Theme.of(context).textTheme.titleSmall,
      ),
      const SizedBox(height: 4),
      for (final line in const [
        'Facebook hesabınız ve şifreniz. İşletmenizin Facebook sayfasını yöneten kişinin bağlaması en kolayıdır. '
            'Meta işletme hesabınız yoksa açılan pencerede birkaç adımda oluşturabilirsiniz.',
        'Bağlayacağınız numaranın telefonu yanınızda olsun; doğrulama kodu SMS ile gelir.',
        'Müşterilerin göreceği ad: tabelanızdaki adla aynı olmalı (ör. "Mebs Güzellik"). '
            'Yalnızca "Güzellik Salonu" gibi genel adları veya kişi adlarını Meta onaylamaz.',
        'Yurt dışı alışverişe açık bir kredi/banka kartı. Hatırlatma ve bildirim mesajlarının ücretini Meta bu karttan çeker; '
            'müşterilerinizin yazdığı mesajlara verilen yanıtlar ücretsizdir.',
      ])
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('•  '),
              Expanded(child: Text(line, style: small)),
            ],
          ),
        ),
      const SizedBox(height: 12),
      Text(
        'Bu numara şu an nerede kullanılıyor?',
        style: Theme.of(context).textTheme.titleSmall,
      ),
      RadioGroup<_NumberUse>(
        groupValue: _numberUse,
        onChanged: (v) => setState(() {
          _numberUse = v;
          _leaveAccepted = false;
        }),
        child: Column(
          children: [
            _numberOption(
              _NumberUse.businessApp,
              'Telefonumdaki WhatsApp Business uygulamasında',
              'Uygulamayı kullanmaya devam edersiniz; mesajlar hem telefonunuzda hem burada görünür. '
                  'Kurulumda telefonunuzdaki WhatsApp Business uygulamasıyla bir QR kod okutmanız istenir.',
            ),
            _numberOption(
              _NumberUse.personalApp,
              'Telefonumdaki normal WhatsApp uygulamasında',
              'Normal WhatsApp ile birlikte kullanılamaz. Önerimiz: numaranızı önce WhatsApp Business uygulamasına geçirin '
                  '(sohbetleriniz korunur), sonra yukarıdaki seçenekle bağlayın.',
            ),
            if (_numberUse == _NumberUse.personalApp)
              CheckboxListTile(
                contentPadding: const EdgeInsets.only(left: 16),
                controlAffinity: ListTileControlAffinity.leading,
                value: _leaveAccepted,
                onChanged: _busy
                    ? null
                    : (v) => setState(() => _leaveAccepted = v ?? false),
                title: const Text(
                  'WhatsApp Business\'a geçmek istemiyorum; numaranın telefondaki WhatsApp\'tan çıkmasını kabul ediyorum',
                ),
                subtitle: const Text(
                  'Önce telefonunuzda WhatsApp → Ayarlar → Hesap → Hesabımı sil adımıyla bu numaranın hesabını silin. '
                  'Sonrasında mesajlarınızı yalnızca bu uygulamadan yönetirsiniz.',
                ),
              ),
            _numberOption(
              _NumberUse.unused,
              'Hiçbir yerde kullanılmıyor (yeni numara)',
              'Doğrudan bağlanır; SMS ile gelen kodu girmeniz yeterlidir. Numara SMS alabilen bir hat olmalıdır.',
            ),
          ],
        ),
      ),
      const SizedBox(height: 8),
      if (!s.aiActive)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            'Bağlamak için Mebs AI eklentisinin aktif olması gerekir.',
            style: TextStyle(color: cs.error),
          ),
        ),
      FilledButton.icon(
        onPressed: s.aiActive && ready && !_busy ? _connect : null,
        icon: const Icon(Icons.link),
        label: const Text('WhatsApp\'ı bağla'),
      ),
      const SizedBox(height: 6),
      Text(
        'Düğmeye basınca tarayıcıda Meta (Facebook) sayfası açılır. Pencere açılmazsa tarayıcınızın açılır pencere iznini verin.',
        style: small,
      ),
      if (_waiting) ...[
        const SizedBox(height: 12),
        Text(
          'Açılan sayfada kurulumu tamamlayın, sonra buraya dönüp "Durumu yenile"ye basın.',
          style: TextStyle(color: cs.onSurfaceVariant),
        ),
        TextButton.icon(
          onPressed: _busy ? null : _load,
          icon: const Icon(Icons.refresh),
          label: const Text('Durumu yenile'),
        ),
      ],
    ];
  }
}

/// Where the number is used today; decides how Meta connects it.
enum _NumberUse { businessApp, personalApp, unused }
