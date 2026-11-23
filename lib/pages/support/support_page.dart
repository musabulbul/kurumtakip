import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../controllers/institution_controller.dart';
import '../../controllers/user_controller.dart';
import '../../services/support_gateway_service.dart';
import '../../support/support_guide.dart';
import '../../utils/permission_utils.dart';
import '../settings/islemler_page.dart';
import '../settings/online_booking_settings_page.dart';
import '../settings/saatler_page.dart';

class SupportPage extends StatefulWidget {
  const SupportPage({super.key});
  @override
  State<SupportPage> createState() => _SupportPageState();
}

class _SupportPageState extends State<SupportPage> {
  final _search = TextEditingController(), _message = TextEditingController();
  final List<({String role, String text, String source})> _messages = [];
  SupportGatewayService? _gateway;
  StreamSubscription<User?>? _auth;
  bool _busy = false;
  String? _error;
  String get _org => Get.isRegistered<InstitutionController>()
      ? Get.find<InstitutionController>().currentInstitutionId ?? ''
      : '';
  bool get _manager =>
      Get.isRegistered<UserController>() &&
      !Get.find<UserController>().isImpersonating &&
      isManagerUser(Get.find<UserController>().data);

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid != null && _org.isNotEmpty)
        _gateway = SupportGatewayService(
          orgId: _org,
          token: () async => FirebaseAuth.instance.currentUser?.uid == uid
              ? FirebaseAuth.instance.currentUser?.getIdToken()
              : null,
        );
      _auth = FirebaseAuth.instance.authStateChanges().listen((user) {
        if (user?.uid != uid) {
          _gateway?.dispose();
          _gateway = null;
          if (mounted)
            setState(() {
              _messages.clear();
              _busy = false;
              _error = 'Oturum değişti. Destek ekranını yeniden açın.';
            });
        }
      });
    } catch (_) {
      /* The local guide also works before Firebase initialization. */
    }
  }

  @override
  void dispose() {
    _auth?.cancel();
    _gateway?.dispose();
    _search.dispose();
    _message.dispose();
    super.dispose();
  }

  Future<void> _open(String action) async {
    if (!_manager) return;
    if (action == 'setup') {
      await Navigator.of(context).pushNamed('/kurulum');
      return;
    }
    if (action == 'team') {
      await Navigator.of(context).pushNamed('/kullanicilar');
      return;
    }
    if (action == 'account') {
      await Navigator.of(context).pushNamed('/hesabim');
      return;
    }
    final Widget page = switch (action) {
      'hours' => const SaatlerPage(),
      'services' => const IslemlerPage(),
      _ => const OnlineBookingSettingsPage(),
    };
    if (mounted)
      await Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  Future<void> _send() async {
    if (_busy || _message.text.trim().isEmpty || _gateway == null) return;
    final gateway = _gateway!, text = _message.text.trim();
    setState(() {
      _busy = true;
      _error = null;
      _message.clear();
      _messages.add((role: 'Siz', text: text, source: ''));
    });
    try {
      final response = await gateway.send(text);
      if (!mounted || _gateway != gateway) return;
      final answer = response['message'];
      if (answer is! Map ||
          answer['text'] is! String ||
          response['source'] != 'approved-guide') {
        throw StateError(
          'Destek yanıtı doğrulanamadı. Kullanım rehberi ile devam edebilirsiniz.',
        );
      }
      setState(
        () => _messages.add((
          role: 'Destek',
          text: answer['text'] as String,
          source: 'Merkezi kullanım rehberi',
        )),
      );
    } catch (e) {
      if (mounted && _gateway == gateway)
        setState(() => _error = e.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted && _gateway == gateway) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final articles = searchSupport(_search.text);
    return Scaffold(
      appBar: AppBar(title: const Text('Destek ve kurulum')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 100),
              children: [
                Text(
                  'Nasıl yardımcı olabiliriz?',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Kurulum ve günlük kullanım için doğrulanmış rehber. Bu ekran işletme kayıtlarınızı kendiliğinden değiştirmez.',
                ),
                const SizedBox(height: 20),
                if (_manager && _org.isNotEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Kurumunuzu adım adım hazırlayın',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Bilgiler, çalışma saatleri, hizmetler ve ekip. Kaydedilen adımlar kurumunuza bağlı olarak korunur.',
                          ),
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            onPressed: () => _open('setup'),
                            icon: const Icon(Icons.auto_fix_high_outlined),
                            label: const Text('Kurulum sihirbazını aç'),
                          ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 16),
                TextField(
                  controller: _search,
                  decoration: const InputDecoration(
                    labelText: 'Rehberde ara',
                    hintText: 'Örneğin: personel, çalışma saatleri, paket',
                    prefixIcon: Icon(Icons.search),
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                if (articles.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: Text(
                      'Bu konuda hazır rehber bulunamadı. Merkezi destek veya iletişim seçeneğini kullanabilirsiniz.',
                    ),
                  ),
                for (final article in articles)
                  Card(
                    child: ExpansionTile(
                      title: Text(article.title),
                      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      expandedCrossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SelectableText(article.text),
                        if (_manager && article.action != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: OutlinedButton(
                              onPressed: () => _open(article.action!),
                              child: const Text('İlgili ekranı aç'),
                            ),
                          ),
                      ],
                    ),
                  ),
                const SizedBox(height: 24),
                Text(
                  'Merkezi destek',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                Text(
                  _gateway?.configured == true
                      ? 'Merkezi kullanım rehberine soru sorabilirsiniz. Yanıtlar onaylı rehberden gelir; bu sürümde model üretimi ve işletme işlemleri yoktur.'
                      : 'Merkezi sohbet bu sürümde bağlı değil. Yukarıdaki kullanım rehberi ve iletişim bağlantısı kullanılabilir.',
                ),
                const SizedBox(height: 8),
                const Text(
                  'Şifre, doğrulama kodu, müşteri adı/telefonu, kimlik veya sağlık bilgisi paylaşmayın.',
                ),
                for (final m in _messages)
                  Card(
                    color: m.role == 'Siz'
                        ? null
                        : Theme.of(context).colorScheme.secondaryContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            m.role,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 4),
                          SelectableText(m.text),
                          if (m.source.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text(m.source),
                            ),
                        ],
                      ),
                    ),
                  ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                TextField(
                  controller: _message,
                  maxLength: 2000,
                  minLines: 1,
                  maxLines: 4,
                  enabled: !_busy && _gateway?.configured == true,
                  decoration: const InputDecoration(
                    labelText: 'Kullanım sorunuz',
                    border: OutlineInputBorder(),
                  ),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton(
                    onPressed: !_busy && _gateway?.configured == true
                        ? _send
                        : null,
                    child: Text(
                      _busy ? 'Yanıt bekleniyor…' : 'Merkezi desteğe sor',
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                OutlinedButton.icon(
                  onPressed: () async {
                    final opened = await launchUrl(
                      Uri.https('wa.me', '/905062397898'),
                      mode: LaunchMode.externalApplication,
                    );
                    if (!opened && context.mounted)
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'WhatsApp açılamadı. İletişim: +90 506 239 78 98',
                          ),
                        ),
                      );
                  },
                  icon: const Icon(Icons.chat_outlined),
                  label: const Text('WhatsApp ile iletişim'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
