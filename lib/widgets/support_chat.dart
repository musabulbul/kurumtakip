import 'package:kurum_takip/support/support_text_format.dart';
import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';

import '../controllers/institution_controller.dart';
import '../controllers/user_controller.dart';
import '../pages/danisan_profil.dart';
import '../pages/raporlar/raporlar_page.dart';
import '../pages/settings/ai_platform_settings_page.dart';
import '../pages/settings/islemler_page.dart';
import '../pages/settings/kurum_tercihleri_page.dart';
import '../pages/settings/mekanlar_page.dart';
import '../pages/settings/paketler_page.dart';
import '../pages/settings/online_booking_settings_page.dart';
import '../pages/settings/saatler_page.dart';
import '../services/support_gateway_service.dart';
import '../support/support_guide.dart';
import '../utils/membership.dart';
import '../utils/permission_utils.dart';
import 'mebs_logo.dart';

const supportWhatsAppUri = 'https://wa.me/905062397898';

/// Opens the screen a support article or the AI assistant points to.
///
/// Settings and reports open only for managers (not while impersonating);
/// a customer profile opens for any signed-in staff member, and the profile
/// itself applies the usual permissions. Returns false when nothing opened.
Future<bool> openSupportAction(
  NavigatorState navigator,
  String action, {
  String? danisanId,
}) async {
  final user = Get.isRegistered<UserController>()
      ? Get.find<UserController>()
      : null;
  if (user == null) return false;
  Future<bool> push(Widget page) async {
    await navigator.push(MaterialPageRoute<void>(builder: (_) => page));
    return true;
  }

  if (action == 'danisan_profili') {
    if (danisanId == null || !RegExp(r'^[\w-]{1,128}$').hasMatch(danisanId)) {
      return false;
    }
    return push(DanisanProfil(id: danisanId));
  }
  if (user.isImpersonating || !isManagerUser(user.data)) return false;
  switch (action) {
    case 'setup' || 'kurulum':
      await navigator.pushNamed('/kurulum');
    case 'team' || 'personel':
      await navigator.pushNamed('/kullanicilar');
    case 'account' || 'hesabim':
      await navigator.pushNamed('/hesabim');
    case 'channels' || 'kanallar':
      await navigator.pushNamed('/kanallar');
    case 'templates' || 'whatsapp_sablonlari':
      await navigator.pushNamed('/whatsapp-sablonlari');
    case 'hours' || 'saatler':
      return push(const SaatlerPage());
    case 'services' || 'islemler':
      return push(const IslemlerPage());
    case 'paketler':
      return push(const PaketlerPage());
    case 'mekanlar':
      return push(const MekanlarPage());
    case 'ai_talimatlari':
      return push(const AiPlatformSettingsPage());
    case 'hizmet_grubu':
      return push(const KurumTercihleriPage());
    case 'raporlar':
      return push(const RaporlarPage());
    case 'booking-settings' || 'online_randevu':
      return push(const OnlineBookingSettingsPage());
    default:
      return false;
  }
  return true;
}

/// The signed-in staff member's institution, resolved like the rest of the
/// app: the loaded institution, its `kurumkodu`, then the user's own record.
String supportOrgId() {
  final kurum = Get.isRegistered<InstitutionController>()
      ? Get.find<InstitutionController>()
      : null;
  final user = Get.isRegistered<UserController>()
      ? Get.find<UserController>()
      : null;
  for (final candidate in [
    kurum?.currentInstitutionId,
    kurum?.data['kurumkodu'],
    user?.data['kurumkodu'],
  ]) {
    final id = (candidate ?? '').toString().trim();
    if (RegExp(r'^[\w-]{1,128}$').hasMatch(id)) return id;
  }
  return '';
}

/// App bar button placed next to the notification bell.
/// Support closes when the organization's membership has ended.
bool supportAvailable() {
  if (!Get.isRegistered<InstitutionController>()) return true;
  return Membership.of(Get.find<InstitutionController>().data).onlineFeatures;
}

const supportClosedMessage =
    'Üyelik süreniz dolduğu için destek hizmeti kapalıdır. '
    'Desteğe yeniden erişmek için üyeliğinizi yenileyin.';

class SupportChatButton extends StatelessWidget {
  const SupportChatButton({super.key});
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Destek asistanı',
    icon: const Icon(Icons.support_agent_outlined),
    onPressed: () => showSupportChat(context),
  );
}

/// [initialQuestion] is asked as soon as the chat opens (e.g. the setup
/// wizard's "Yardım al" sends a question about the current step).
Future<void> showSupportChat(
  BuildContext context, {
  SupportGatewayService? gateway,
  String? initialQuestion,
}) {
  final navigator = Navigator.of(context);
  if (!supportAvailable()) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.support_agent_outlined),
        title: const Text('Destek kapalı'),
        content: const Text(supportClosedMessage),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Tamam'),
          ),
        ],
      ),
    );
  }
  final size = MediaQuery.sizeOf(context);
  final panel = SupportChatPanel(
    navigator: navigator,
    gateway: gateway,
    initialQuestion: initialQuestion,
  );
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
  const SupportChatPanel({
    super.key,
    required this.navigator,
    this.gateway,
    this.initialQuestion,
  });
  final NavigatorState navigator;
  final SupportGatewayService? gateway;
  final String? initialQuestion;
  @override
  State<SupportChatPanel> createState() => _SupportChatPanelState();
}

class _SupportChatPanelState extends State<SupportChatPanel> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final List<_ChatMessage> _messages = [];
  SupportGatewayService? _gateway;
  bool _ownsGateway = false, _busy = false;

  /// Mebs platform admins can pick the model to compare answers.
  bool get _platformAdmin =>
      Get.isRegistered<UserController>() &&
      Get.find<UserController>().data['ustyonetici']
              ?.toString()
              .toLowerCase() ==
          'admin';
  List<SupportModelOption> _models = const [];
  String? _selectedModel;

  Future<void> _loadModels() async {
    final gateway = _gateway;
    if (gateway == null || !_platformAdmin) return;
    final models = await gateway.loadModels();
    if (!mounted || models.isEmpty) return;
    setState(() {
      _models = models;
      _selectedModel ??= gateway.activeModel;
    });
  }

  void _chooseModel(String? id) {
    final gateway = _gateway;
    if (gateway == null || id == null || id == _selectedModel) return;
    gateway.selectModel(id);
    final label = _models
        .firstWhere((m) => m.id == id, orElse: () => SupportModelOption(id, id))
        .label;
    setState(() {
      _selectedModel = id;
      _messages.add(
        _ChatMessage(
          fromUser: false,
          text:
              'Model değiştirildi: $label. Sonraki sorular bu modelle yanıtlanır.',
          source: 'Test',
        ),
      );
    });
    _scrollToEnd();
  }

  String _replySource(SupportReply reply) {
    if (reply.simulated) return 'Simülasyon (gerçek AI değil)';
    if (!_platformAdmin) return 'Mebs AI asistanı';
    final model =
        _models
            .where((m) => m.id == reply.model)
            .map((m) => m.label)
            .firstOrNull ??
        reply.model;
    final seconds = reply.duration == null
        ? null
        : (reply.duration!.inMilliseconds / 1000)
              .toStringAsFixed(1)
              .replaceAll('.', ',');
    return [
      'Mebs AI asistanı',
      if (model != null) model,
      if (seconds != null) '$seconds sn',
    ].join(' · ');
  }

  bool get _manager =>
      Get.isRegistered<UserController>() &&
      !Get.find<UserController>().isImpersonating &&
      isManagerUser(Get.find<UserController>().data);

  @override
  void initState() {
    super.initState();
    _gateway = widget.gateway ?? _createGateway();
    _loadModels();
    _messages.add(
      _ChatMessage(
        fromUser: false,
        text:
            'Merhaba! Ben Mebs destek asistanıyım. Uygulamanın kullanımını anlatabilir, ilgili ekranı açabilir; bağlantı açıksa randevu, danışan, paket ve hizmet bilgilerinize bakabilirim. Bu aşamada kayıt değiştirmem.',
        actions: _suggestions(const [
          'setup',
          'booking',
          'account',
          'notifications',
          'team',
        ]),
      ),
    );
    final question = widget.initialQuestion?.trim();
    if (question != null && question.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _ask(question);
      });
    }
  }

  /// Why the AI connection is unavailable; shown under the title.
  String? _offlineReason;

  SupportGatewayService? _createGateway() {
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      final org = supportOrgId();
      if (uid == null) {
        _offlineReason = 'Oturum bulunamadı';
        return null;
      }
      if (org.isEmpty) {
        _offlineReason = 'Kurum bilgisi yüklenmedi';
        return null;
      }
      final gateway = SupportGatewayService(
        orgId: org,
        token: () async => FirebaseAuth.instance.currentUser?.uid == uid
            ? FirebaseAuth.instance.currentUser?.getIdToken()
            : null,
      );
      if (!gateway.configured) {
        gateway.dispose();
        _offlineReason = 'AI bağlantısı bu sürümde yok';
        return null;
      }
      _ownsGateway = true;
      _offlineReason = null;
      return gateway;
    } catch (_) {
      _offlineReason = 'AI bağlantısı başlatılamadı';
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

  List<_ChatAction> _screenActions(List<SupportScreenAction> actions) => [
    for (final a in actions)
      if (a.screen == 'danisan_profili' || _manager)
        _ChatAction(a.label, Icons.open_in_new, () async {
          final nav = widget.navigator;
          Navigator.of(context).pop();
          await openSupportAction(nav, a.screen, danisanId: a.danisanId);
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
    // Session or institution data may finish loading after the panel opened.
    if (_gateway == null && widget.gateway == null) {
      _gateway = _createGateway();
      if (_gateway != null) _loadModels();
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
      final reply = await gateway.send(question);
      if (!mounted) return;
      setState(
        () => _messages.add(
          _ChatMessage(
            fromUser: false,
            text: reply.text,
            source: _replySource(reply),
            actions: _screenActions(reply.actions),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      // Never present the local guide as a live AI answer.
      final local = _localAnswer(question);
      final reason = e is StateError
          ? e.message.toString()
          : 'Destek asistanına şu an ulaşılamadı.';
      setState(
        () => _messages.add(
          _ChatMessage(
            fromUser: false,
            text: '$reason Kullanım rehberinden yanıtlıyorum.\n\n${local.text}',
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
              m.fromUser
                  ? SelectableText(
                      m.text,
                      style: TextStyle(color: scheme.onPrimary),
                    )
                  : SelectableText.rich(
                      supportReplySpan(m.text, TextStyle(color: scheme.onSurface)),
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
                _gateway != null
                    ? 'Mebs AI destek'
                    : 'Kullanım rehberi${_offlineReason == null ? '' : ' · $_offlineReason'}',
              ),
              trailing: IconButton(
                tooltip: 'Kapat',
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            if (_models.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Row(
                  children: [
                    const Text('Model (test):'),
                    const SizedBox(width: 8),
                    Expanded(
                      child: DropdownButton<String>(
                        isExpanded: true,
                        value: _models.any((m) => m.id == _selectedModel)
                            ? _selectedModel
                            : null,
                        hint: const Text('Asistan ayarındaki model'),
                        items: [
                          for (final m in _models)
                            DropdownMenuItem(value: m.id, child: Text(m.label)),
                        ],
                        onChanged: _busy ? null : _chooseModel,
                      ),
                    ),
                  ],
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
                'Şifre, doğrulama kodu, kimlik veya sağlık bilgisi paylaşmayın.',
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
