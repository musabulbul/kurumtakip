import 'package:flutter/material.dart';
import 'package:kurum_takip/utils/org_terms.dart';

import '../../services/billing_service.dart';
import '../../services/whatsapp_connect_service.dart';
import 'whatsapp_connect_card.dart';
import 'package:kurum_takip/core/theme/app_tokens.dart';

/// WhatsApp Business and Instagram connection status and requests.
/// Connecting these channels is part of the Mebs AI add-on. WhatsApp is
/// connected by the organization itself (Meta Embedded Signup) when the
/// platform has it configured; otherwise, and for Instagram, this screen
/// records a request that Mebs support completes.
class KanallarPage extends StatefulWidget {
  const KanallarPage({
    super.key,
    required this.orgId,
    this.service,
    this.whatsappApi,
  });
  final String orgId;
  final BillingService? service;
  final WhatsAppConnectApi? whatsappApi;
  @override
  State<KanallarPage> createState() => _KanallarPageState();
}

class _KanallarPageState extends State<KanallarPage> {
  late final BillingService _service = widget.service ?? BillingService();
  final _phone = TextEditingController(), _instagram = TextEditingController();
  Map<String, dynamic>? _data;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _run(() => _service.load(widget.orgId));
  }

  @override
  void dispose() {
    _phone.dispose();
    _instagram.dispose();
    if (widget.service == null) _service.dispose();
    super.dispose();
  }

  Future<void> _run(
    Future<Map<String, dynamic>> Function() action, {
    String? done,
  }) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final data = await action();
      if (!mounted) return;
      setState(() => _data = data);
      if (done != null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(done)));
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Map<String, dynamic> _channel(String key) =>
      ((_data?['channels'] as Map?)?[key] as Map?)?.cast<String, dynamic>() ??
      const {};

  Widget _status(String status) {
    final (label, icon, color) = switch (status) {
      'connected' => ('Bağlı', Icons.check_circle, context.status.success),
      'requested' => (
        'Talep alındı, kurulum bekleniyor',
        Icons.schedule,
        context.status.warning,
      ),
      _ => (
        'Bağlı değil',
        Icons.link_off,
        Theme.of(context).colorScheme.outline,
      ),
    };
    return Chip(
      avatar: Icon(icon, size: 18, color: color),
      label: Text(label),
    );
  }

  Widget _card({
    required String title,
    required IconData icon,
    required String status,
    required String detail,
    required String description,
    required Widget form,
  }) => Card(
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
          const SizedBox(height: 8),
          _status(status),
          if (detail.isNotEmpty) Text(detail),
          const SizedBox(height: 8),
          Text(description),
          const SizedBox(height: 12),
          if (status != 'connected') form,
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final aiActive = (_data?['aiAddon'] as Map?)?['active'] == true;
    final wa = _channel('whatsapp'), ig = _channel('instagram');
    return Scaffold(
      appBar: AppBar(title: const Text('WhatsApp ve Instagram')),
      body: SafeArea(
        child: Column(
          children: [
            if (_busy) const LinearProgressIndicator(),
            Expanded(
              child: _data == null
                  ? Center(
                      child: _busy
                          ? const SizedBox.shrink()
                          : Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (_error != null)
                                  Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: Text(_error!),
                                  ),
                                OutlinedButton(
                                  onPressed: () =>
                                      _run(() => _service.load(widget.orgId)),
                                  child: const Text('Tekrar dene'),
                                ),
                              ],
                            ),
                    )
                  : ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 760),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  'Mebs AI eklentisiyle kurumunuzun WhatsApp Business numarası ve Instagram hesabı bağlanır. '
                                  'Bağlı numaradan randevu bilgisi, hatırlatma, değişiklik ve doğum günü mesajları otomatik gönderilir; online randevu girişi WhatsApp koduyla yapılır. '
                                  'Müşterilerin yazdığı mesajları AI yanıtlar ve randevu alır; tüm konuşmaları WhatsApp Mesajları ekranından görüp devralabilirsiniz. '
                                  'Eklenti olmadan da ${Terms.yourManyDativeLower} hazır şablonla WhatsApp mesajı gönderebilirsiniz.',
                                ),
                                const SizedBox(height: 12),
                                if (_error != null)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 12),
                                    child: Text(
                                      _error!,
                                      style: TextStyle(
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.error,
                                      ),
                                    ),
                                  ),
                                if (!aiActive)
                                  Card(
                                    margin: const EdgeInsets.only(bottom: 16),
                                    child: ListTile(
                                      leading: const Icon(
                                        Icons.auto_awesome_outlined,
                                      ),
                                      title: const Text(
                                        'Mebs AI eklentisi gerekli',
                                      ),
                                      subtitle: const Text(
                                        'Bağlantı talebi göndermek için eklentiyi Hesabım ve Paketler ekranından etkinleştirin.',
                                      ),
                                      trailing: const Icon(Icons.chevron_right),
                                      onTap: () => Navigator.of(
                                        context,
                                      ).pushNamed('/hesabim'),
                                    ),
                                  ),
                                WhatsAppConnectCard(
                                  orgId: widget.orgId,
                                  api: widget.whatsappApi,
                                  fallback: _card(
                                    title: 'WhatsApp Business',
                                    icon: Icons.chat_outlined,
                                    status: (wa['status'] ?? 'none').toString(),
                                    detail: (wa['phone'] ?? '').toString(),
                                    description:
                                        'Mesajların gönderileceği kurum numaranızı girin. Kurulumu destek ekibimiz Meta (WhatsApp Business) hesap doğrulamasıyla birlikte sizinle tamamlar; bağlantı kurulunca durum "Bağlı" olur.',
                                    form: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        TextField(
                                          controller: _phone,
                                          enabled: aiActive && !_busy,
                                          keyboardType: TextInputType.phone,
                                          decoration: const InputDecoration(
                                            labelText:
                                                'WhatsApp Business numarası',
                                            hintText: '5XX XXX XX XX',
                                            prefixText: '+90 ',
                                          ),
                                        ),
                                        const SizedBox(height: 8),
                                        FilledButton.icon(
                                          onPressed: aiActive && !_busy
                                              ? () => _run(
                                                  () => _service.requestChannel(
                                                    widget.orgId,
                                                    'whatsapp',
                                                    phone: _phone.text,
                                                  ),
                                                  done:
                                                      'WhatsApp bağlantı talebiniz alındı.',
                                                )
                                              : null,
                                          icon: const Icon(Icons.link),
                                          label: const Text(
                                            'Bağlantı talebi gönder',
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                _card(
                                  title: 'Instagram',
                                  icon: Icons.camera_alt_outlined,
                                  status: (ig['status'] ?? 'none').toString(),
                                  detail:
                                      (ig['username'] ?? '').toString().isEmpty
                                      ? ''
                                      : '@${ig['username']}',
                                  description:
                                      'Instagram profesyonel (işletme) hesabınızın kullanıcı adını girin. Instagram mesaj entegrasyonu hazırlanıyor; talebiniz kaydedilir ve hazır olduğunda bağlantı kurulur.',
                                  form: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      TextField(
                                        controller: _instagram,
                                        enabled: aiActive && !_busy,
                                        decoration: const InputDecoration(
                                          labelText: 'Instagram kullanıcı adı',
                                          prefixText: '@',
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      FilledButton.icon(
                                        onPressed: aiActive && !_busy
                                            ? () => _run(
                                                () => _service.requestChannel(
                                                  widget.orgId,
                                                  'instagram',
                                                  username: _instagram.text,
                                                ),
                                                done:
                                                    'Instagram bağlantı talebiniz alındı.',
                                              )
                                            : null,
                                        icon: const Icon(Icons.link),
                                        label: const Text(
                                          'Bağlantı talebi gönder',
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                OutlinedButton.icon(
                                  onPressed: () => Navigator.of(
                                    context,
                                  ).pushNamed('/whatsapp-sablonlari'),
                                  icon: const Icon(Icons.edit_note),
                                  label: const Text(
                                    'WhatsApp mesaj şablonlarını düzenle',
                                  ),
                                ),
                              ],
                            ),
                          ),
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
