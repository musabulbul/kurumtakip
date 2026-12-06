import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:kurum_takip/widgets/home_icon_button.dart';

import '../../controllers/user_controller.dart';
import '../../utils/permission_utils.dart';
import 'ai_platform_settings_page.dart';
import 'islemler_page.dart';
import 'kurum_tercihleri_page.dart';
import 'konum_ayarlari_page.dart';
import 'rehber_ayarlari_page.dart';
import 'mekanlar_page.dart';
import 'mesajlar_page.dart';
import 'online_booking_settings_page.dart';
import 'paketler_page.dart';
import 'saatler_page.dart';

class AdminSettingsPage extends StatefulWidget {
  const AdminSettingsPage({super.key});

  @override
  State<AdminSettingsPage> createState() => _AdminSettingsPageState();
}

class _AdminSettingsPageState extends State<AdminSettingsPage> {
  final UserController _user = Get.find<UserController>();

  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!isManagerUser(_user.data)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Bu sayfaya sadece yöneticiler erişebilir.'),
          ),
        );
        Navigator.of(context).maybePop();
        return;
      }
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Yönetici Ayarları'),
        actions: const [HomeIconButton()],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : LayoutBuilder(
              builder: (context, constraints) {
                final entries = <(IconData, String, VoidCallback)>[
                  (
                    Icons.account_balance_wallet_outlined,
                    'Hesabım ve Paketler',
                    () => Navigator.of(context).pushNamed('/hesabim'),
                  ),
                  (
                    Icons.groups_outlined,
                    'Hizmet Grubu ve Terimler',
                    () => _push(const KurumTercihleriPage()),
                  ),
                  (Icons.meeting_room_outlined, 'Mekanlar', _openMekanlarPage),
                  (Icons.schedule_outlined, 'Saatler', _openSaatlerPage),
                  (Icons.category_outlined, 'İşlemler', _openIslemlerPage),
                  (Icons.chat_outlined, 'WhatsApp Şablonları', _openMesajlarPage),
                  (
                    Icons.link,
                    'WhatsApp ve Instagram',
                    () => Navigator.of(context).pushNamed('/kanallar'),
                  ),
                  (
                    Icons.event_available_outlined,
                    'Online Randevu',
                    _openOnlineBookingSettingsPage,
                  ),
                  (
                    Icons.psychology_outlined,
                    'AI Asistan Talimatları',
                    () => _push(const AiPlatformSettingsPage()),
                  ),
                  (Icons.inventory_2_outlined, 'Paketler', _openPaketlerPage),
                  (Icons.location_on_outlined, 'Konum', _openKonumAyarlariPage),
                  (
                    Icons.contacts_outlined,
                    'Telefon Rehberi',
                    _openRehberAyarlariPage,
                  ),
                ];
                return SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1120),
                      child: LayoutBuilder(
                        builder: (context, content) {
                          final columns = content.maxWidth >= 900
                              ? 3
                              : content.maxWidth >= 600
                              ? 2
                              : 1;
                          return Wrap(
                            spacing: 12,
                            runSpacing: 12,
                            children: entries
                                .map(
                                  (entry) => SizedBox(
                                    width:
                                        (content.maxWidth -
                                            (columns - 1) * 12) /
                                        columns,
                                    child: Card(
                                      margin: EdgeInsets.zero,
                                      child: ListTile(
                                        minVerticalPadding: 20,
                                        leading: Icon(entry.$1),
                                        title: Text(entry.$2),
                                        trailing: const Icon(
                                          Icons.chevron_right,
                                        ),
                                        onTap: entry.$3,
                                      ),
                                    ),
                                  ),
                                )
                                .toList(),
                          );
                        },
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }

  Future<void> _push(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    // Terim değişmiş olabilir; bu ekran da yeni kelimeyle çizilsin.
    if (mounted) setState(() {});
  }

  void _openMekanlarPage() {
    if (!mounted) {
      return;
    }
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const MekanlarPage()));
  }

  void _openSaatlerPage() {
    if (!mounted) {
      return;
    }
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const SaatlerPage()));
  }

  void _openIslemlerPage() {
    if (!mounted) {
      return;
    }
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const IslemlerPage()));
  }

  void _openPaketlerPage() {
    if (!mounted) {
      return;
    }
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const PaketlerPage()));
  }

  void _openMesajlarPage() {
    if (!mounted) {
      return;
    }
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const MesajlarPage()));
  }

  void _openOnlineBookingSettingsPage() {
    if (!mounted) {
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const OnlineBookingSettingsPage()),
    );
  }

  void _openKonumAyarlariPage() {
    if (!mounted) {
      return;
    }
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const KonumAyarlariPage()));
  }

  void _openRehberAyarlariPage() {
    if (!mounted) {
      return;
    }
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const RehberAyarlariPage()));
  }
}
