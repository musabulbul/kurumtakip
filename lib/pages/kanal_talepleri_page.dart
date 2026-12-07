import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/channel_admin_service.dart';
import '../widgets/app_states.dart';

/// Platform yöneticisi: kurumların WhatsApp Business ve Instagram bağlantı
/// talepleri. Meta kimlikleri burada girilir, kanal "Bağlı" yapılır, mesaj
/// şablonları kurumun hesabına yüklenir ve test mesajı gönderilir.
class KanalTalepleriPage extends StatefulWidget {
  const KanalTalepleriPage({super.key, this.service});

  final ChannelAdminService? service;

  @override
  State<KanalTalepleriPage> createState() => _KanalTalepleriPageState();
}

class _KanalTalepleriPageState extends State<KanalTalepleriPage> {
  late final ChannelAdminService _service =
      widget.service ?? ChannelAdminService();
  late Future<List<ChannelRequest>> _future = _service.list();

  void _reload() => setState(() => _future = _service.list());

  Future<void> _open(ChannelRequest item, String channel) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => channel == 'whatsapp'
          ? _WhatsAppSheet(item: item, service: _service)
          : _InstagramSheet(item: item, service: _service),
    );
    // Sayfa kaydırılarak da kapanabilir; durum değişmiş olabilir.
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Kanal Talepleri'),
        actions: [
          IconButton(
            tooltip: 'Yenile',
            onPressed: _reload,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: FutureBuilder<List<ChannelRequest>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return AppErrorState(
              error: snapshot.error,
              title: 'Talepler yüklenemedi',
              onRetry: _reload,
            );
          }
          if (!snapshot.hasData) return const AppLoadingList(itemCount: 4);
          final items = snapshot.data!;
          if (items.isEmpty) {
            return const AppEmptyState(
              icon: Icons.mark_chat_read_outlined,
              title: 'Talep yok',
              message:
                  'Kurumlar Ayarlar → WhatsApp ve Instagram ekranından bağlantı talebi gönderdiğinde burada görünür.',
            );
          }
          return RefreshIndicator(
            onRefresh: () async => _reload(),
            child: ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (context, index) =>
                  _OrgCard(item: items[index], onOpen: _open),
            ),
          );
        },
      ),
    );
  }
}

String _formatDate(DateTime? date) =>
    date == null ? '' : DateFormat('dd.MM.yyyy HH:mm').format(date);

class _StatusChip extends StatelessWidget {
  const _StatusChip(this.status);

  final String status;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (label, color) = switch (status) {
      'connected' => ('Bağlı', Colors.green),
      'requested' => ('Talep bekliyor', Colors.orange),
      _ => ('Yok', cs.outline),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _OrgCard extends StatelessWidget {
  const _OrgCard({required this.item, required this.onOpen});

  final ChannelRequest item;
  final void Function(ChannelRequest item, String channel) onOpen;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget row(
      String channel,
      IconData icon,
      String title,
      ChannelState state,
    ) {
      final details = [
        if (state.label.isNotEmpty) state.label,
        if (state.status == 'requested' && state.requestedAt != null)
          'Talep: ${_formatDate(state.requestedAt)}',
        if (state.status == 'connected' && state.connectedAt != null)
          'Bağlandı: ${_formatDate(state.connectedAt)}',
        if (channel == 'whatsapp' && item.selfService) 'Kurum kendisi bağladı',
        if (channel == 'whatsapp' && item.setupError != null)
          'Kurulum hatası: ${item.setupError}',
      ].join(' • ');
      return ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(icon),
        title: Row(
          children: [
            Flexible(child: Text(title)),
            const SizedBox(width: 8),
            _StatusChip(state.status),
          ],
        ),
        subtitle: details.isEmpty ? null : Text(details),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => onOpen(item, channel),
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    item.orgName,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (!item.aiActive)
                  Tooltip(
                    message:
                        'Otomatik WhatsApp mesajları Mebs AI eklentisiyle çalışır.',
                    child: Text(
                      'AI eklentisi yok',
                      style: TextStyle(fontSize: 12, color: cs.error),
                    ),
                  ),
              ],
            ),
            row(
              'whatsapp',
              Icons.chat_rounded,
              'WhatsApp Business',
              item.whatsapp,
            ),
            row(
              'instagram',
              Icons.camera_alt_outlined,
              'Instagram',
              item.instagram,
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusSelector extends StatelessWidget {
  const _StatusSelector({required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<String>(
      segments: const [
        ButtonSegment(value: 'none', label: Text('Yok')),
        ButtonSegment(value: 'requested', label: Text('Talep')),
        ButtonSegment(value: 'connected', label: Text('Bağlı')),
      ],
      selected: {value},
      onSelectionChanged: (v) => onChanged(v.first),
    );
  }
}

String _errorText(Object error) =>
    error is StateError ? error.message : 'İşlem tamamlanamadı.';

class _WhatsAppSheet extends StatefulWidget {
  const _WhatsAppSheet({required this.item, required this.service});

  final ChannelRequest item;
  final ChannelAdminService service;

  @override
  State<_WhatsAppSheet> createState() => _WhatsAppSheetState();
}

class _WhatsAppSheetState extends State<_WhatsAppSheet> {
  late final _phone = TextEditingController(text: widget.item.whatsapp.label);
  late final _phoneNumberId = TextEditingController(
    text: widget.item.phoneNumberId,
  );
  late final _wabaId = TextEditingController(text: widget.item.wabaId);
  final _token = TextEditingController();
  final _appSecret = TextEditingController();
  final _testPhone = TextEditingController();
  late String _status = widget.item.whatsapp.status;
  bool _busy = false;
  List<Map<String, dynamic>>? _templates;

  @override
  void dispose() {
    for (final c in [
      _phone,
      _phoneNumberId,
      _wabaId,
      _token,
      _appSecret,
      _testPhone,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_errorText(error))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() => _run(() async {
    await widget.service.update(
      orgId: widget.item.orgId,
      channel: 'whatsapp',
      status: _status,
      phone: _phone.text.trim(),
      phoneNumberId: _phoneNumberId.text.trim(),
      wabaId: _wabaId.text.trim(),
      accessToken: _token.text.trim(),
      appSecret: _appSecret.text.trim(),
    );
    _token.clear();
    _appSecret.clear();
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Kaydedildi.')));
    }
  });

  Future<void> _upload() => _run(() async {
    final results = await widget.service.uploadTemplates(widget.item.orgId);
    if (!mounted) return;
    final failed = results.where((r) => r['result'] == 'failed').toList();
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Şablon yükleme'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final r in results)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Text(
                    '${switch (r['result']) {
                      'submitted' => '✔',
                      'exists' => '•',
                      _ => '✖',
                    }} ${r['name']}: ${switch (r['result']) {
                      'submitted' => 'onaya gönderildi',
                      'exists' => 'zaten var',
                      _ => r['message'] ?? 'hata',
                    }}',
                  ),
                ),
              const SizedBox(height: 8),
              Text(
                failed.isEmpty
                    ? 'Meta incelemesi birkaç dakika ile bir gün sürer. Durumu "Şablon durumu" ile izleyin.'
                    : 'Bazı şablonlar gönderilemedi.',
                style: const TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Tamam'),
          ),
        ],
      ),
    );
  });

  Future<void> _checkStatuses() => _run(() async {
    final templates = await widget.service.templateStatuses(widget.item.orgId);
    if (mounted) setState(() => _templates = templates);
  });

  Future<void> _test() => _run(() async {
    await widget.service.sendTest(widget.item.orgId, _testPhone.text.trim());
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Test mesajı gönderildi.')));
    }
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final item = widget.item;
    Widget field(
      TextEditingController controller,
      String label, {
      String? hint,
      String? helper,
      bool obscure = false,
      TextInputType? keyboard,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: controller,
        obscureText: obscure,
        keyboardType: keyboard,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          helperText: helper,
          helperMaxLines: 3,
        ),
      ),
    );

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          bottom: MediaQuery.viewInsetsOf(context).bottom + 16,
        ),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${item.orgName} • WhatsApp Business',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (!item.aiActive) ...[
                const SizedBox(height: 6),
                Text(
                  'Kurumun Mebs AI eklentisi aktif değil; bağlansa da otomatik mesajlar ve WhatsApp girişi çalışmaz.',
                  style: TextStyle(fontSize: 12, color: cs.error),
                ),
              ],
              const SizedBox(height: 16),
              _StatusSelector(
                value: _status,
                onChanged: (v) => setState(() => _status = v),
              ),
              const SizedBox(height: 16),
              field(
                _phone,
                'Kurumun WhatsApp numarası',
                keyboard: TextInputType.phone,
              ),
              field(
                _phoneNumberId,
                'Phone number ID',
                helper:
                    'WhatsApp Manager → Telefon numaraları → numaranın kimliği.',
                keyboard: TextInputType.number,
              ),
              field(
                _wabaId,
                'WhatsApp Business hesap kimliği (WABA ID)',
                helper:
                    'Şablonları yüklemek ve durumlarını görmek için gerekir.',
                keyboard: TextInputType.number,
              ),
              field(
                _token,
                'Erişim anahtarı (access token)',
                obscure: true,
                helper: item.ownToken
                    ? 'Kuruma özel anahtar kayıtlı. Değiştirmek için yenisini girin.'
                    : item.hasToken
                    ? 'Ortak (platform) anahtar kullanılıyor. Kuruma özel anahtar için girin.'
                    : 'Anahtar yok. Bağlamak için girin.',
              ),
              field(
                _appSecret,
                'Meta uygulama sırrı (gelen mesajlar)',
                obscure: true,
                helper: item.ownAppSecret
                    ? 'Kuruma özel uygulama sırrı kayıtlı. Değiştirmek için yenisini girin.'
                    : item.hasAppSecret
                    ? 'Platform uygulamasının sırrı kullanılıyor. Numara başka bir Meta uygulamasındaysa onun sırrını girin.'
                    : 'Uygulama sırrı yok: gelen mesajlar alınamaz. Meta uygulamasının sırrını girin.',
              ),
              FilledButton(
                onPressed: _busy ? null : _save,
                child: const Text('Kaydet'),
              ),
              const Divider(height: 32),
              Text(
                'Mesaj şablonları',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _upload,
                    icon: const Icon(Icons.upload_rounded, size: 18),
                    label: const Text('Şablonları yükle'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _checkStatuses,
                    icon: const Icon(Icons.fact_check_outlined, size: 18),
                    label: const Text('Şablon durumu'),
                  ),
                ],
              ),
              if (_templates != null) ...[
                const SizedBox(height: 8),
                for (final t in _templates!)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(t['name'].toString()),
                    subtitle: t['rejectedReason'] == null
                        ? null
                        : Text('Ret nedeni: ${t['rejectedReason']}'),
                    trailing: Text(
                      switch (t['status']) {
                        'APPROVED' => 'Onaylı',
                        'PENDING' || 'IN_APPEAL' => 'İncelemede',
                        'REJECTED' => 'Reddedildi',
                        'PAUSED' || 'DISABLED' => 'Durduruldu',
                        'MISSING' => 'Yüklenmedi',
                        _ => t['status'].toString(),
                      },
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: switch (t['status']) {
                          'APPROVED' => Colors.green,
                          'REJECTED' || 'PAUSED' || 'DISABLED' => cs.error,
                          'MISSING' => cs.outline,
                          _ => Colors.orange,
                        },
                      ),
                    ),
                  ),
              ],
              const Divider(height: 32),
              Text(
                'Test mesajı',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 4),
              Text(
                '"randevu_bilgi" şablonu örnek bilgilerle gönderilir; şablon onaylı olmalıdır.',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _testPhone,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(
                        labelText: 'Telefon',
                        hintText: '05xx xxx xx xx',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: _busy ? null : _test,
                    child: const Text('Gönder'),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Kapat'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InstagramSheet extends StatefulWidget {
  const _InstagramSheet({required this.item, required this.service});

  final ChannelRequest item;
  final ChannelAdminService service;

  @override
  State<_InstagramSheet> createState() => _InstagramSheetState();
}

class _InstagramSheetState extends State<_InstagramSheet> {
  late final _username = TextEditingController(
    text: widget.item.instagram.label,
  );
  late String _status = widget.item.instagram.status;
  bool _busy = false;

  @override
  void dispose() {
    _username.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      await widget.service.update(
        orgId: widget.item.orgId,
        channel: 'instagram',
        status: _status,
        username: _username.text.trim(),
      );
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(_errorText(error))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          bottom: MediaQuery.viewInsetsOf(context).bottom + 16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${widget.item.orgName} • Instagram',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              'Instagram mesaj entegrasyonu henüz yok. Durumu "Bağlı" yapmak kurumda yalnızca durumu gösterir.',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            _StatusSelector(
              value: _status,
              onChanged: (v) => setState(() => _status = v),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _username,
              decoration: const InputDecoration(
                labelText: 'Instagram kullanıcı adı',
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _busy ? null : _save,
              child: const Text('Kaydet'),
            ),
          ],
        ),
      ),
    );
  }
}
