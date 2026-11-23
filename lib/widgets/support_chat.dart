import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';

import '../controllers/institution_controller.dart';
import '../controllers/user_controller.dart';
import '../pages/settings/islemler_page.dart';
import '../pages/settings/online_booking_settings_page.dart';
import '../pages/settings/saatler_page.dart';
import '../services/support_gateway_service.dart';
import '../support/support_guide.dart';
import '../utils/permission_utils.dart';
import 'mebs_logo.dart';

const supportWhatsAppUri = 'https://wa.me/905062397898';

/// Opens the screen a support article points to. Only managers may open
/// settings screens; returns false when nothing was opened.
Future<bool> openSupportAction(NavigatorState navigator, String action) async {
  final user = Get.isRegistered<UserController>()
      ? Get.find<UserController>()
      : null;
  if (user == null || user.isImpersonating || !isManagerUser(user.data)) {
    return false;
  }
  switch (action) {
    case 'setup':
      await navigator.pushNamed('/kurulum');
    case 'team':
      await navigator.pushNamed('/kullanicilar');
    case 'account':
      await navigator.pushNamed('/hesabim');
    case 'channels':
      await navigator.pushNamed('/kanallar');
    case 'templates':
      await navigator.pushNamed('/whatsapp-sablonlari');
    case 'hours':
      await navigator.push(
        MaterialPageRoute<void>(builder: (_) => const SaatlerPage()),
      );
    case 'services':
      await navigator.push(
        MaterialPageRoute<void>(builder: (_) => const IslemlerPage()),
      );
    default:
      await navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => const OnlineBookingSettingsPage(),
        ),
      );
  }
  return true;
}

/// App bar button placed next to the notification bell.
class SupportChatButton extends StatelessWidget {
  const SupportChatButton({super.key});
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Destek asistanı',
    icon: const Icon(Icons.support_agent_outlined),
    onPressed: () => showSupportChat(context),
  );
}

Future<void> showSupportChat(
  BuildContext context, {
  SupportGatewayService? gateway,
}) {
  final navigator = Navigator.of(context);
  final size = MediaQuery.sizeOf(context);
  final panel = SupportChatPanel(navigator: navigator, gateway: gateway);
  if (size.width >= 720) {
    return showDialog<void>(
      context: context,
      builder: (_) => Align(
        alignment: Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Material(
            elevation: 12,
            borderRadius: BorderRadius.circular(20),
            clipBehavior: Clip.antiAlias,
            child: SizedBox(
              width: 420,
              height: (size.height - 32).clamp(420, 720).toDouble(),
              child: panel,
            ),
          ),
        ),
      ),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => FractionallySizedBox(heightFactor: 0.92, child: panel),
  );
}

class _ChatAction {
  const _ChatAction(this.label, this.icon, this.run);
  final String label;
  final IconData icon;
  final Future<void> Function() run;
}

class _ChatMessage {
  const _ChatMessage({
    required this.fromUser,
    required this.text,
    this.source = '',
    this.actions = const [],
  });
  final bool fromUser;
  final String text, source;
  final List<_ChatAction> actions;
}

class SupportChatPanel extends StatefulWidget {
  const SupportChatPanel({super.key, required this.navigator, this.gateway});
  final NavigatorState navigator;
  final SupportGatewayService? gateway;
  @override
  State<SupportChatPanel> createState() => _SupportChatPanelState();
}

class _SupportChatPanelState extends State<SupportChatPanel> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final List<_ChatMessage> _messages = [];
  SupportGatewayService? _gateway;
  bool _ownsGateway = false, _busy = false;

  bool get _manager =>
      Get.isRegistered<UserController>() &&
      !Get.find<UserController>().isImpersonating &&
      isManagerUser(Get.find<UserController>().data);

  @override
  void initState() {
    super.initState();
    _gateway = widget.gateway ?? _createGateway();
    _messages.add(
      _ChatMessage(
        fromUser: false,
        text:
            'Merhaba! Ben Mebs destek asistanıyım. Uygulamada takıldığınız konuyu yazın ya da aşağıdan bir konu seçin.',
        actions: _suggestions(const [
          'setup',
          'booking',
          'account',
          'notifications',
          'team',
        ]),
      ),
    );
  }

  SupportGatewayService? _createGateway() {
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      final org = Get.isRegistered<InstitutionController>()
          ? Get.find<InstitutionController>().currentInstitutionId ?? ''
          : '';
      if (uid == null || org.isEmpty) return null;
      final gateway = SupportGatewayService(
        orgId: org,
        token: () async => FirebaseAuth.instance.currentUser?.uid == uid
            ? FirebaseAuth.instance.currentUser?.getIdToken()
            : null,
      );
      if (!gateway.configured) {
        gateway.dispose();
        return null;
      }
      _ownsGateway = true;
      return gateway;
    } catch (_) {
      return null; // The local guide works without Firebase.
    }
  }

  @override
  void dispose() {
    if (_ownsGateway) _gateway?.dispose();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  List<_ChatAction> _suggestions(Iterable<String> ids) => [
    for (final a in supportArticles.where((a) => ids.contains(a.id)))
      _ChatAction(
        a.title,
        Icons.chat_bubble_outline,
        () => _ask(a.title, article: a),
      ),
  ];

  List<_ChatAction> _articleActions(SupportArticle article) => [
    if (_manager && article.action != null)
      _ChatAction('İlgili ekranı aç', Icons.open_in_new, () async {
        final nav = widget.navigator;
        Navigator.of(context).pop();
        await openSupportAction(nav, article.action!);
      }),
  ];

  _ChatAction get _humanSupport =>
      _ChatAction('WhatsApp ile destek', Icons.chat_outlined, () async {
        await launchUrl(
          Uri.parse(supportWhatsAppUri),
          mode: LaunchMode.externalApplication,
        );
      });

  _ChatMessage _localAnswer(String question) {
    final words = normalizeSupportText(
      question,
    ).split(RegExp(r'\s+')).where((w) => w.length > 2);
    final results = words.isEmpty
        ? const <SupportArticle>[]
        : searchSupport(question);
    if (results.isEmpty) {
      return _ChatMessage(
        fromUser: false,
        text:
            'Bu konuda hazır bir rehber bulamadım. Sorunuzu farklı kelimelerle yazabilir, aşağıdaki konulardan birini seçebilir ya da destek ekibimize WhatsApp üzerinden ulaşabilirsiniz.',
        source: 'Kullanım rehberi',
        actions: [
          ..._suggestions(const ['booking', 'account', 'login']),
          _humanSupport,
        ],
      );
    }
    final best = results.first;
    return _ChatMessage(
      fromUser: false,
      text: '${best.title}\n\n${best.text}',
      source: 'Kullanım rehberi',
      actions: [
        ..._articleActions(best),
        ..._suggestions(results.skip(1).take(2).map((a) => a.id)),
      ],
    );
  }

  Future<void> _ask(String text, {SupportArticle? article}) async {
    final question = text.trim();
    if (question.isEmpty || _busy) return;
    _input.clear();
    setState(() => _messages.add(_ChatMessage(fromUser: true, text: question)));
    _scrollToEnd();
    if (article != null) {
      setState(
        () => _messages.add(
          _ChatMessage(
            fromUser: false,
            text: article.text,
            source: 'Kullanım rehberi',
            actions: _articleActions(article),
          ),
        ),
      );
      _scrollToEnd();
      return;
    }
    final gateway = _gateway;
    if (gateway == null) {
      setState(() => _messages.add(_localAnswer(question)));
      _scrollToEnd();
      return;
    }
    setState(() => _busy = true);
    _scrollToEnd();
    try {
      final response = await gateway.send(question);
      final answer = response['message'];
      if (answer is! Map || answer['text'] is! String)
        throw StateError('invalid');
      if (!mounted) return;
      setState(
        () => _messages.add(
          _ChatMessage(
            fromUser: false,
            text: answer['text'] as String,
            source: 'Destek asistanı',
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      // Never present the local guide as a live AI answer.
      final local = _localAnswer(question);
      setState(
        () => _messages.add(
          _ChatMessage(
            fromUser: false,
            text:
                'Destek asistanına şu an ulaşılamadı; kullanım rehberinden yanıtlıyorum.\n\n${local.text}',
            source: local.source,
            actions: local.actions,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
      _scrollToEnd();
    }
  }

  void _scrollToEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (_scroll.hasClients) {
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
  });

  Widget _bubble(_ChatMessage m) {
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: m.fromUser ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: m.fromUser ? scheme.primary : scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(16),
              topRight: const Radius.circular(16),
              bottomLeft: Radius.circular(m.fromUser ? 16 : 4),
              bottomRight: Radius.circular(m.fromUser ? 4 : 16),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(
                m.text,
                style: TextStyle(
                  color: m.fromUser ? scheme.onPrimary : scheme.onSurface,
                ),
              ),
              if (m.source.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    m.source,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
              if (m.actions.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final a in m.actions)
                      ActionChip(
                        avatar: Icon(a.icon, size: 16),
                        label: Text(a.label),
                        onPressed: _busy ? null : () => a.run(),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            ListTile(
              leading: const MebsLogo(size: 40),
              title: const Text('Destek asistanı'),
              subtitle: Text(
                _gateway == null ? 'Kullanım rehberi' : 'Mebs destek',
              ),
              trailing: IconButton(
                tooltip: 'Kapat',
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView(
                controller: _scroll,
                padding: const EdgeInsets.all(12),
                children: [
                  for (final m in _messages) _bubble(m),
                  if (_busy)
                    const Padding(
                      padding: EdgeInsets.all(8),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                'Şifre, doğrulama kodu veya müşteri bilgisi paylaşmayın.',
                style: theme.textTheme.labelSmall,
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                12,
                8,
                8,
                12 + MediaQuery.viewInsetsOf(context).bottom,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _input,
                      maxLength: 500,
                      minLines: 1,
                      maxLines: 3,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (v) => _ask(v),
                      decoration: const InputDecoration(
                        hintText: 'Sorunuzu yazın…',
                        counterText: '',
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton.filled(
                    tooltip: 'Gönder',
                    onPressed: _busy ? null : () => _ask(_input.text),
                    icon: const Icon(Icons.send),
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
