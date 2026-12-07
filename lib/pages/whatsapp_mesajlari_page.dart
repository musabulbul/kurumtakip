import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/whatsapp_inbox_service.dart';
import '../widgets/app_states.dart';

/// Conversations with customers on the organization's WhatsApp number.
///
/// With the Mebs AI add-on the AI answers customers; staff see every message
/// here, answer themselves (the AI then stays quiet in that conversation for
/// 12 hours) and are notified when the AI hands a conversation over.
class WhatsAppMesajlariPage extends StatefulWidget {
  const WhatsAppMesajlariPage({
    super.key,
    required this.orgId,
    required this.canToggleAi,
    this.aiAvailable = true,
    this.source,
    this.openCustomer,
  });

  final String orgId;

  /// Managers turn AI replies on or off for the organization.
  final bool canToggleAi;

  /// Mebs AI eklentisi etkin değilse AI yanıtı çalışmaz; anahtar kapalı ve pasif görünür.
  final bool aiAvailable;
  final WhatsAppInboxSource? source;

  /// Opens the customer's profile (null: no link).
  final void Function(BuildContext context, String customerId)? openCustomer;

  @override
  State<WhatsAppMesajlariPage> createState() => _WhatsAppMesajlariPageState();
}

enum _Filter { all, waiting, unread }

class _WhatsAppMesajlariPageState extends State<WhatsAppMesajlariPage> {
  late final WhatsAppInboxSource _source =
      widget.source ?? WhatsAppInboxService();
  late final Stream<List<WhatsAppConversation>> _conversations = _source
      .conversations(widget.orgId)
      .asBroadcastStream();
  late final Stream<bool> _aiEnabled = _source.aiEnabled(widget.orgId);
  _Filter _filter = _Filter.all;

  Future<void> _toggleAi(bool enabled) async {
    try {
      await _source.setAiEnabled(widget.orgId, enabled);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Ayar kaydedilemedi. Tekrar deneyin.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('WhatsApp Mesajları')),
      body: Column(
        children: [
          StreamBuilder<bool>(
            stream: _aiEnabled,
            builder: (context, snapshot) {
              if (!widget.aiAvailable) {
                return const SwitchListTile(
                  secondary: Icon(Icons.smart_toy_outlined),
                  title: Text('AI otomatik yanıt'),
                  subtitle: Text(
                    'Kullanılamıyor: Mebs AI eklentisi etkin değil. Eklentiyi Ayarlar → Hesabım ve Paketler '
                    'ekranından alın, WhatsApp numaranızı Ayarlar → WhatsApp ve Instagram ekranından bağlayın.',
                  ),
                  value: false,
                  onChanged: null,
                );
              }
              final enabled = snapshot.data ?? true;
              return SwitchListTile(
                secondary: const Icon(Icons.smart_toy_outlined),
                title: const Text('AI otomatik yanıt'),
                subtitle: Text(
                  enabled
                      ? 'AI müşterilere yanıt verir, randevu alır. Siz yazınca o konuşmada 12 saat susar.'
                      : 'Kapalı: gelen mesajları personel yanıtlar.',
                ),
                value: enabled,
                onChanged: widget.canToggleAi && snapshot.hasData
                    ? _toggleAi
                    : null,
              );
            },
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: SegmentedButton<_Filter>(
              segments: const [
                ButtonSegment(value: _Filter.all, label: Text('Tümü')),
                ButtonSegment(
                  value: _Filter.waiting,
                  label: Text('Personel bekleyen'),
                ),
                ButtonSegment(value: _Filter.unread, label: Text('Okunmamış')),
              ],
              selected: {_filter},
              onSelectionChanged: (v) => setState(() => _filter = v.first),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: StreamBuilder<List<WhatsAppConversation>>(
              stream: _conversations,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return AppErrorState(
                    error: snapshot.error,
                    title: 'Mesajlar yüklenemedi',
                  );
                }
                if (!snapshot.hasData) {
                  return const AppLoadingList(itemCount: 6);
                }
                final all = snapshot.data!;
                final items = switch (_filter) {
                  _Filter.all => all,
                  _Filter.waiting =>
                    all.where((c) => c.waitingForStaff).toList(),
                  _Filter.unread => all.where((c) => c.unread > 0).toList(),
                };
                if (items.isEmpty) {
                  return AppEmptyState(
                    icon: Icons.chat_outlined,
                    title: all.isEmpty
                        ? 'Henüz mesaj yok'
                        : 'Bu filtrede konuşma yok',
                    message: all.isEmpty
                        ? 'Müşteriler WhatsApp numaranıza yazdığında konuşmalar burada görünür.'
                        : null,
                  );
                }
                return ListView.separated(
                  itemCount: items.length,
                  separatorBuilder: (_, _) =>
                      const Divider(height: 1, indent: 72),
                  itemBuilder: (context, index) => _ConversationTile(
                    conversation: items[index],
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => WhatsAppConversationPage(
                          orgId: widget.orgId,
                          initial: items[index],
                          source: _source,
                          conversations: _conversations,
                          openCustomer: widget.openCustomer,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// The admin app does not load Turkish date symbols; names are spelled out here.
const _weekdays = ['Pzt', 'Sal', 'Çar', 'Per', 'Cum', 'Cmt', 'Paz'];
const _months = [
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

String _timeLabel(DateTime? at, DateTime now) {
  if (at == null) return '';
  final sameDay =
      at.year == now.year && at.month == now.month && at.day == now.day;
  if (sameDay) return DateFormat('HH:mm').format(at);
  if (now.difference(at).inDays < 7) {
    return _weekdays[at.weekday - 1];
  }
  return DateFormat('dd.MM.yy').format(at);
}

class _ConversationTile extends StatelessWidget {
  const _ConversationTile({required this.conversation, required this.onTap});

  final WhatsAppConversation conversation;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = conversation;
    final unread = c.unread > 0;
    final prefix = c.lastDirection == 'out' ? 'Siz: ' : '';
    return ListTile(
      onTap: onTap,
      leading: CircleAvatar(
        backgroundColor: cs.primaryContainer,
        foregroundColor: cs.onPrimaryContainer,
        child: Text(c.displayName.characters.first.toUpperCase()),
      ),
      title: Row(
        children: [
          Expanded(
            child: Text(
              c.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: unread ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
          Text(
            _timeLabel(c.lastMessageAt, DateTime.now()),
            style: TextStyle(
              fontSize: 12,
              color: unread ? cs.primary : cs.onSurfaceVariant,
            ),
          ),
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '$prefix${c.lastMessageText}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (unread)
                Container(
                  margin: const EdgeInsets.only(left: 8),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: cs.primary,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '${c.unread}',
                    style: TextStyle(
                      color: cs.onPrimary,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
          if (c.waitingForStaff)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                'Personel bekleniyor: ${c.handoffReason}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: cs.error,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class WhatsAppConversationPage extends StatefulWidget {
  const WhatsAppConversationPage({
    super.key,
    required this.orgId,
    required this.initial,
    required this.source,
    required this.conversations,
    this.openCustomer,
  });

  final String orgId;

  /// The conversation as the list showed it; later changes come from [conversations].
  final WhatsAppConversation initial;
  final WhatsAppInboxSource source;
  final Stream<List<WhatsAppConversation>> conversations;
  final void Function(BuildContext context, String customerId)? openCustomer;

  @override
  State<WhatsAppConversationPage> createState() =>
      _WhatsAppConversationPageState();
}

class _WhatsAppConversationPageState extends State<WhatsAppConversationPage> {
  final _text = TextEditingController();
  late final Stream<List<WhatsAppMessage>> _messages = widget.source.messages(
    widget.orgId,
    widget.initial.waId,
  );
  StreamSubscription<List<WhatsAppConversation>>? _subscription;
  WhatsAppConversation? _conversation;
  bool _sending = false;
  bool _markingRead = false;

  @override
  void initState() {
    super.initState();
    _conversation = widget.initial;
    _markRead(widget.initial);
    _subscription = widget.conversations.listen((list) {
      final match = list.where((c) => c.waId == widget.initial.waId);
      if (match.isEmpty || !mounted) return;
      setState(() => _conversation = match.first);
      _markRead(match.first);
    });
  }

  /// Messages arriving while the conversation is open count as read.
  void _markRead(WhatsAppConversation conversation) {
    if (conversation.unread <= 0 || _markingRead) return;
    _markingRead = true;
    widget.source
        .action(widget.orgId, conversation.waId, 'read')
        .catchError((_) {})
        .whenComplete(() => _markingRead = false);
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _show(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  String _error(Object error) =>
      error is StateError ? error.message : 'İşlem tamamlanamadı.';

  Future<void> _send() async {
    final text = _text.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await widget.source.send(widget.orgId, widget.initial.waId, text);
      _text.clear();
    } catch (error) {
      if (mounted) _show(_error(error));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _action(String action, String done) async {
    try {
      await widget.source.action(widget.orgId, widget.initial.waId, action);
      if (mounted) _show(done);
    } catch (error) {
      if (mounted) _show(_error(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = _conversation;
    final now = DateTime.now();
    final aiQuiet = c != null && (c.aiPaused(now) || c.waitingForStaff);
    final windowOpen = c?.windowOpen(now) ?? false;
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(c?.displayName ?? ''),
            if (c != null && c.displayName != c.phoneLabel)
              Text(c.phoneLabel, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
        actions: [
          if (c?.customerId != null && widget.openCustomer != null)
            IconButton(
              tooltip: 'Müşteri kartı',
              icon: const Icon(Icons.person_outline),
              onPressed: () => widget.openCustomer!(context, c!.customerId!),
            ),
          if (c != null)
            PopupMenuButton<String>(
              onSelected: (value) => value == 'resume'
                  ? _action(
                      'resume_ai',
                      'AI bu konuşmada yeniden yanıt verecek.',
                    )
                  : _action(
                      'pause_ai',
                      'AI bu konuşmada 12 saat yanıt vermeyecek.',
                    ),
              itemBuilder: (_) => [
                if (aiQuiet)
                  const PopupMenuItem(
                    value: 'resume',
                    child: Text('AI yanıtlamaya devam etsin'),
                  )
                else
                  const PopupMenuItem(
                    value: 'pause',
                    child: Text('AI bu konuşmada sussun'),
                  ),
              ],
            ),
        ],
      ),
      body: Column(
        children: [
          if (c != null && c.waitingForStaff)
            _Banner(
              color: cs.errorContainer,
              textColor: cs.onErrorContainer,
              icon: Icons.support_agent,
              text:
                  'Personel bekleniyor: ${c.handoffReason}. Yanıt verdiğinizde ya da "AI yanıtlamaya devam etsin" dediğinizde kapanır.',
            )
          else if (c != null && c.aiPaused(now))
            _Banner(
              color: cs.secondaryContainer,
              textColor: cs.onSecondaryContainer,
              icon: Icons.pause_circle_outline,
              text:
                  'AI bu konuşmada ${DateFormat('dd.MM HH:mm').format(c.aiPausedUntil!)} saatine kadar yanıt vermiyor.',
            ),
          Expanded(
            child: StreamBuilder<List<WhatsAppMessage>>(
              stream: _messages,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return AppErrorState(
                    error: snapshot.error,
                    title: 'Mesajlar yüklenemedi',
                  );
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final messages = snapshot.data!;
                return ListView.builder(
                  reverse: true,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  itemCount: messages.length,
                  itemBuilder: (context, index) {
                    final message = messages[messages.length - 1 - index];
                    final previous = index + 1 < messages.length
                        ? messages[messages.length - 2 - index]
                        : null;
                    final newDay =
                        message.at != null &&
                        (previous?.at == null ||
                            !DateUtils.isSameDay(previous!.at, message.at));
                    return Column(
                      children: [
                        if (newDay) _DayLabel(date: message.at!),
                        _Bubble(message: message),
                      ],
                    );
                  },
                );
              },
            ),
          ),
          const Divider(height: 1),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
              child: windowOpen || c == null
                  ? Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _text,
                            minLines: 1,
                            maxLines: 5,
                            maxLength: 4000,
                            textCapitalization: TextCapitalization.sentences,
                            decoration: const InputDecoration(
                              hintText: 'Mesaj yazın',
                              counterText: '',
                            ),
                          ),
                        ),
                        IconButton.filled(
                          tooltip: 'Gönder',
                          onPressed: _sending || c == null ? null : _send,
                          icon: _sending
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.send_rounded),
                        ),
                      ],
                    )
                  : Text(
                      'Müşterinin son mesajının üzerinden 24 saat geçti. WhatsApp kuralları gereği müşteri tekrar yazana kadar buradan mesaj gönderilemez.',
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.color,
    required this.textColor,
    required this.icon,
    required this.text,
  });

  final Color color;
  final Color textColor;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    color: color,
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    child: Row(
      children: [
        Icon(icon, color: textColor, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Text(text, style: TextStyle(color: textColor)),
        ),
      ],
    ),
  );
}

class _DayLabel extends StatelessWidget {
  const _DayLabel({required this.date});

  final DateTime date;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final now = DateTime.now();
    final label = DateUtils.isSameDay(date, now)
        ? 'Bugün'
        : DateUtils.isSameDay(date, now.subtract(const Duration(days: 1)))
        ? 'Dün'
        : '${date.day} ${_months[date.month - 1]} ${date.year}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(label, style: const TextStyle(fontSize: 12)),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.message});

  final WhatsAppMessage message;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final m = message;
    final (label, background, foreground) = switch (m.from) {
      'customer' => (null, cs.surfaceContainerHighest, cs.onSurface),
      'ai' => ('AI', cs.primaryContainer, cs.onPrimaryContainer),
      'staff' => (
        (m.staffName ?? '').isEmpty ? 'Personel' : m.staffName,
        cs.tertiaryContainer,
        cs.onTertiaryContainer,
      ),
      _ => ('Otomatik mesaj', cs.surfaceContainer, cs.onSurfaceVariant),
    };
    final statusIcon = switch (m.status) {
      'read' => Icons.done_all,
      'delivered' => Icons.done_all,
      'failed' => Icons.error_outline,
      'sent' => Icons.check,
      _ => null,
    };
    return Align(
      alignment: m.incoming ? Alignment.centerLeft : Alignment.centerRight,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.8,
        ),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 3),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (label != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: foreground.withValues(alpha: 0.8),
                    ),
                  ),
                ),
              SelectableText(m.text, style: TextStyle(color: foreground)),
              const SizedBox(height: 2),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    m.at == null ? '' : DateFormat('HH:mm').format(m.at!),
                    style: TextStyle(
                      fontSize: 10,
                      color: foreground.withValues(alpha: 0.7),
                    ),
                  ),
                  if (!m.incoming && statusIcon != null) ...[
                    const SizedBox(width: 4),
                    Icon(
                      statusIcon,
                      size: 13,
                      color: m.status == 'read'
                          ? Colors.blue
                          : m.status == 'failed'
                          ? cs.error
                          : foreground.withValues(alpha: 0.7),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
