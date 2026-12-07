import 'package:flutter/foundation.dart';
import 'package:kurum_takip/utils/org_terms.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/billing_service.dart';
import 'billing_profile_form.dart';
import 'package:kurum_takip/core/theme/app_tokens.dart';
import 'package:kurum_takip/widgets/app_states.dart';

/// Account area: current package, Mebs AI add-on, usage, invoice details and
/// payments. Purchases happen only on the web admin app.
class HesabimPage extends StatefulWidget {
  const HesabimPage({
    super.key,
    required this.orgId,
    this.paymentResult,
    this.service,
    this.isWeb = kIsWeb,
  });
  final String orgId;
  final String? paymentResult;
  final BillingService? service;
  final bool isWeb;
  @override
  State<HesabimPage> createState() => _HesabimPageState();
}

class _HesabimPageState extends State<HesabimPage> {
  late final BillingService _service = widget.service ?? BillingService();
  Map<String, dynamic>? _data;
  String? _error;
  bool _busy = false;
  static final _money = NumberFormat.decimalPattern('tr_TR');
  static final _date = DateFormat('dd.MM.yyyy');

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

  Future<void> _run(Future<Map<String, dynamic>?> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final data = await action();
      if (mounted && data != null) setState(() => _data = data);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load() => _run(() => _service.load(widget.orgId));

  Future<void> _editProfile() async {
    final profile = await showBillingProfileForm(
      context,
      (_data?['billingProfile'] as Map?)?.cast<String, dynamic>(),
      requireIdentity: _data?['paymentProvider'] == 'iyzico',
    );
    if (profile == null || !mounted) return;
    await _run(() => _service.saveProfile(widget.orgId, profile));
  }

  Future<void> _buy(Map<String, dynamic> item) async {
    if (!widget.isWeb) {
      // Mobile stores restrict in-app sales of digital services: continue on the web.
      final opened = await launchUrl(
        Uri.parse('$adminWebUrl/?hesap=ac'),
        mode: LaunchMode.externalApplication,
      );
      if (!opened && mounted) {
        setState(() => _error = 'Tarayıcı açılamadı: $adminWebUrl');
      }
      return;
    }
    if (_data?['billingProfile'] == null) {
      await _editProfile();
      if (_data?['billingProfile'] == null) return;
    }
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => _PurchaseDialog(
        item: item,
        price: _money.format(item['price']),
        provider: _data?['paymentProvider']?.toString(),
        openLegal: _openLegal,
      ),
    );
    if (confirmed != true) return;
    await _run(() async {
      final url = await _service.checkout(
        widget.orgId,
        item['code'] as String,
        acceptTerms: true,
      );
      await launchUrl(Uri.parse(url), webOnlyWindowName: '_self');
      return null;
    });
  }

  Future<void> _openLegal(String page) async {
    final opened = await launchUrl(
      legalPageUrl(page),
      mode: LaunchMode.externalApplication,
      webOnlyWindowName: '_blank',
    );
    if (!opened && mounted) {
      setState(() => _error = 'Sayfa açılamadı: ${legalPageUrl(page)}');
    }
  }

  /// "2026-12" → "Aralık 2026".
  String _fmtPeriod(Object? period) {
    final d = DateTime.tryParse('${period ?? ''}-01');
    if (d == null) return '${period ?? ''}';
    const months = [
      'Ocak',
      'Şubat',
      'Mart',
      'Nisan',
      'Mayıs',
      'Haziran',
      'Temmuz',
      'Ağustos',
      'Eylül',
      'Ekim',
      'Kasım',
      'Aralık',
    ];
    return '${months[d.month - 1]} ${d.year}';
  }

  /// Ücretli paket alınmamışsa (kod yok) süre ücretsiz denemedir.
  String _planActiveLabel(Map<String, dynamic> plan) {
    final ends = DateTime.tryParse(plan['endsAt']?.toString() ?? '')?.toLocal();
    if (plan['code'] == null && ends != null) {
      final days = ends.difference(DateTime.now()).inDays.clamp(0, 9999);
      return 'Ücretsiz deneme · $days gün kaldı (bitiş ${_fmtDate(plan['endsAt'])})';
    }
    return 'Aktif · bitiş ${_fmtDate(plan['endsAt'])}';
  }

  String _fmtDate(Object? iso) {
    final d = DateTime.tryParse(iso?.toString() ?? '');
    return d == null ? '-' : _date.format(d.toLocal());
  }

  Widget _section(String title, IconData icon, List<Widget> children) => Card(
    margin: const EdgeInsets.only(bottom: 16),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    ),
  );

  Widget _status(bool active, String activeText, String passiveText) => Chip(
    avatar: Icon(
      active ? Icons.check_circle : Icons.info_outline,
      size: 18,
      color: active ? context.status.success : context.status.warning,
    ),
    label: Text(active ? activeText : passiveText),
  );

  Widget _buyButton(Map<String, dynamic> item, {bool enabled = true}) =>
      OutlinedButton(
        onPressed: _busy || !enabled ? null : () => _buy(item),
        child: Text(
          '${item['name']} · ${_money.format(item['price'])} TL'
          '${_perMonthNote(item)}'
          '${widget.isWeb ? '' : ' (web)'}',
        ),
      );

  /// Yearly items show their monthly equivalent, which is the discount.
  String _perMonthNote(Map<String, dynamic> item) {
    final months = (item['months'] as num?)?.toInt() ?? 1;
    if (months <= 1) return '';
    final perMonth = (item['price'] as num) / months;
    return ' (aylık ${_money.format(perMonth)} TL)';
  }

  Widget? _paymentBanner() {
    final text = switch (widget.paymentResult) {
      'basarili' => 'Ödemeniz alındı, paketiniz güncellendi.',
      'hata' =>
        'Ödeme tamamlanamadı. Kartınızdan çekim yapılmadıysa tekrar deneyebilirsiniz.',
      'inceleme' =>
        'Ödemeniz alındı ancak otomatik işlenemedi. Destek ekibimiz kısa sürede kontrol edecek.',
      'bekliyor' =>
        'Ödemeniz işleniyor. Onaylanınca paketiniz otomatik güncellenir; birkaç dakika sonra sayfayı yenileyin.',
      'iptal' => 'Ödeme iptal edildi. Kartınızdan çekim yapılmadı.',
      _ => null,
    };
    if (text == null) return null;
    return MaterialBanner(
      content: Text(text),
      leading: Icon(
        widget.paymentResult == 'basarili' ? Icons.check_circle : Icons.info,
      ),
      actions: const [SizedBox.shrink()],
    );
  }

  List<Widget> _content() {
    final d = _data!;
    final plan = (d['plan'] as Map).cast<String, dynamic>();
    final ai = (d['aiAddon'] as Map).cast<String, dynamic>();
    final usage = (d['usage'] as Map).cast<String, dynamic>();
    final catalog = (d['catalog'] as List)
        .cast<Map>()
        .map((e) => e.cast<String, dynamic>())
        .toList();
    final profile = (d['billingProfile'] as Map?)?.cast<String, dynamic>();
    final orders = (d['orders'] as List).cast<Map>();
    final planActive = plan['active'] == true, aiActive = ai['active'] == true;
    final included = (usage['whatsappIncluded'] as num).toInt();
    final used = (usage['whatsappUsed'] as num).toInt();
    final paymentsEnabled = d['paymentsEnabled'] == true;
    bool canBuyPlan(Map<String, dynamic> item) =>
        !planActive || plan['code'] == null || plan['code'] == item['plan'];
    return [
      if (!paymentsEnabled)
        const Padding(
          padding: EdgeInsets.only(bottom: 16),
          child: Text(
            'Online ödeme henüz etkin değil. Paket işlemleri için destek ekibimizle iletişime geçebilirsiniz.',
          ),
        ),
      _section('Ana paket', Icons.workspace_premium_outlined, [
        Text(
          plan['name'].toString(),
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 8),
        _status(
          planActive,
          _planActiveLabel(plan),
          plan['endsAt'] == null
              ? 'Paket tanımlı değil'
              : 'Süresi doldu · ${_fmtDate(plan['endsAt'])}',
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final item in catalog.where((i) => i['kind'] == 'plan'))
              _buyButton(item, enabled: paymentsEnabled && canBuyPlan(item)),
          ],
        ),
        const SizedBox(height: 8),
        const Text(
          'Aylık veya yıllık alabilirsiniz; indirimli fiyat yıllık alımda geçerlidir. Alınan süre mevcut bitiş tarihinin üzerine eklenir. Aktif paket sürerken paket değişikliği ve çok şubeli Kurumsal paket için destek ekibimizle iletişime geçin.',
        ),
      ]),
      _section('Mebs AI eklentisi', Icons.auto_awesome_outlined, [
        _status(
          aiActive,
          'Aktif · bitiş ${_fmtDate(ai['endsAt'])}',
          'Etkin değil',
        ),
        const SizedBox(height: 8),
        Text(
          'AI paketiyle ${Terms.lower} bildirimleri kurumunuzun WhatsApp numarasından otomatik gönderilir. Paket yokken mesajlar hazır şablonla WhatsApp üzerinden elle gönderilir.',
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final item in catalog.where((i) => i['kind'] == 'ai'))
              _buyButton(item, enabled: paymentsEnabled && planActive),
          ],
        ),
        if (!planActive)
          const Text('Eklenti için aktif bir ana paket gerekir.'),
      ]),
      _section(
        'Kullanım (${_fmtPeriod(usage['period'])})',
        Icons.data_usage_outlined,
        [
          Text(
            included == 0
                ? 'WhatsApp servis yanıtı hakkı yok (Mebs AI eklentisi ile gelir).'
                : 'WhatsApp servis yanıtı: $used / $included · kalan ${(included - used).clamp(0, included)}',
          ),
          if (included > 0) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: (used / included).clamp(0, 1).toDouble(),
            ),
          ],
          const SizedBox(height: 8),
          Text('Kredi bakiyesi: ${_money.format(d['credits']['balance'])}'),
          if (aiActive)
            const Text(
              'Metin AI kullanımı makul kullanım kapsamında sınırsızdır. Aylık WhatsApp hakkı sonraki aya devretmez.',
            ),
        ],
      ),
      _section('Fatura bilgileri', Icons.receipt_long_outlined, [
        if (profile == null)
          const Text('Henüz fatura bilgisi girilmedi.')
        else ...[
          Text(
            profile['type'] == 'kurumsal'
                ? '${profile['companyTitle']} · VKN ${profile['taxNumber']}'
                : '${profile['name']} ${profile['surname']}',
          ),
          Text('${profile['email']} · ${profile['phone']}'),
          Text('${profile['address']}, ${profile['city']}'),
        ],
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _busy ? null : _editProfile,
          icon: const Icon(Icons.edit_outlined),
          label: Text(profile == null ? 'Fatura bilgisi ekle' : 'Düzenle'),
        ),
      ]),
      _section('Ödeme geçmişi', Icons.history, [
        if (orders.isEmpty)
          const AppEmptyState(
            icon: Icons.receipt_long_outlined,
            title: 'Henüz ödeme yok',
            message:
                'Satın aldığınız paketler ve ödemeleriniz burada listelenir.',
            compact: true,
          ),
        for (final o in orders)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(o['name'].toString()),
            subtitle: Text(_fmtDate(o['paidAt'] ?? o['createdAt'])),
            trailing: Text(
              '${_money.format(o['total'])} TL\n${_orderStatus(o['status'])}',
              textAlign: TextAlign.end,
            ),
          ),
      ]),
      Wrap(
        alignment: WrapAlignment.center,
        children: [
          for (final e in legalPages.entries)
            TextButton(
              onPressed: () => _openLegal(e.key),
              child: Text(e.value),
            ),
        ],
      ),
    ];
  }

  String _orderStatus(Object? s) => switch (s) {
    'paid' => 'Ödendi',
    'pending' || 'initializing' => 'Bekliyor',
    'needs_review' => 'İnceleniyor',
    _ => 'Tamamlanmadı',
  };

  @override
  Widget build(BuildContext context) {
    final banner = _paymentBanner();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Hesabım ve paketler'),
        actions: [
          IconButton(
            onPressed: _busy ? null : _load,
            tooltip: 'Yenile',
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (banner != null) banner,
            if (_busy) const LinearProgressIndicator(),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            Expanded(
              child: _data == null
                  ? Center(
                      child: _busy
                          ? const SizedBox.shrink()
                          : OutlinedButton(
                              onPressed: _load,
                              child: const Text('Tekrar dene'),
                            ),
                    )
                  : SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 860),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: _content(),
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Confirms a purchase. The pay button stays disabled until the terms are
/// accepted; the acceptance is recorded with the order on the server.
class _PurchaseDialog extends StatefulWidget {
  const _PurchaseDialog({
    required this.item,
    required this.price,
    required this.provider,
    required this.openLegal,
  });
  final Map<String, dynamic> item;
  final String price;
  final String? provider;
  final Future<void> Function(String page) openLegal;

  @override
  State<_PurchaseDialog> createState() => _PurchaseDialogState();
}

class _PurchaseDialogState extends State<_PurchaseDialog> {
  bool _accepted = false;

  @override
  Widget build(BuildContext context) {
    final stripe = widget.provider != 'iyzico';
    return AlertDialog(
      title: Text(widget.item['name'].toString()),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Tutar: ${widget.price} TL',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              Text(
                stripe
                    ? 'Ödemenizi Stripe güvenli ödeme sayfasında kartla yaparsınız; kart bilgileriniz bize ulaşmaz. Ödeme tamamlanınca bu sayfaya geri dönersiniz.\n\nSatıcı ve faturayı düzenleyen: Mebs Tech OÜ (Estonya). Faturada Türkiye KDV\'si yer almaz; ayrıntılar hizmet sözleşmesindedir. Bazı bankalar yurt dışı satıcıya yapılan ödemelerden ayrıca komisyon alabilir.'
                    : 'Güvenli ödeme için iyzico ödeme sayfasına yönlendirileceksiniz. Ödeme tamamlanınca bu sayfaya geri dönersiniz.',
              ),
              const SizedBox(height: 8),
              Wrap(
                children: [
                  for (final page in ['sozlesme', 'iade', 'gizlilik'])
                    TextButton(
                      onPressed: () => widget.openLegal(page),
                      child: Text(legalPages[page]!),
                    ),
                ],
              ),
              CheckboxListTile(
                value: _accepted,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                onChanged: (v) => setState(() => _accepted = v ?? false),
                title: const Text(
                  'Hizmet sözleşmesini, ön bilgilendirmeyi ve iptal-iade koşullarını okudum, kabul ediyorum.',
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Vazgeç'),
        ),
        FilledButton(
          onPressed: _accepted ? () => Navigator.pop(context, true) : null,
          child: const Text('Ödemeye geç'),
        ),
      ],
    );
  }
}
