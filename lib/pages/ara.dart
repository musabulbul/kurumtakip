import 'package:kurum_takip/utils/reservation_status.dart';
import '../services/admin_reservation_service.dart';
import 'package:kurum_takip/utils/org_terms.dart';
import 'dart:async';
import 'dart:io' show exit;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart' as launcher;

import 'package:kurum_takip/controllers/institution_controller.dart';
import 'package:kurum_takip/controllers/user_controller.dart';

import 'package:kurum_takip/pages/kullanicilar.dart';
import 'package:kurum_takip/pages/kurumlar.dart';
import 'package:kurum_takip/pages/sms_providers.dart';
import 'package:kurum_takip/pages/kanal_talepleri_page.dart';
import 'package:kurum_takip/pages/whatsapp_mesajlari_page.dart';
import 'package:kurum_takip/widgets/institution_switch_dialog.dart';
import '../widgets/day_navigation.dart';

import 'danisan_ekle.dart';
import 'danisan_profil.dart';
import '../services/notification_service.dart';
import '../utils/phone_utils.dart';
import '../utils/student_utils.dart';
import '../utils/permission_utils.dart';
import '../utils/membership.dart';
import '../utils/text_utils.dart';
import 'settings/admin_settings_page.dart';
import 'settings/ai_platform_settings_page.dart';
import 'settings/gizlilik_politikasi_page.dart';
import 'settings/hizmet_katalogu_page.dart';
import 'package:kurum_takip/widgets/support_chat.dart';
import 'package:kurum_takip/widgets/mebs_logo.dart';
import 'package:kurum_takip/widgets/appearance_sheet.dart';
import 'package:kurum_takip/widgets/app_states.dart';

class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class Ara extends SearchPage {
  const Ara({super.key});
}

class _SearchPageState extends State<SearchPage> {
  final FocusNode _searchFocus = FocusNode();
  final TextEditingController _aramaController = TextEditingController();
  final RxList<Map<dynamic, dynamic>> _aramaSonucu =
      <Map<dynamic, dynamic>>[].obs;
  RxList<Map<dynamic, dynamic>> danisanlar = <Map<dynamic, dynamic>>[].obs;
  final RxString _searchQuery = ''.obs;
  UserController user = Get.find<UserController>();
  InstitutionController kurum = Get.find<InstitutionController>();
  Worker? _institutionWatcher;
  String? _listeningInstitutionId;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _mekanSubscription;

  DateTime _selectedDay = DateUtils.dateOnly(DateTime.now());
  bool? _preferredListMode;
  bool get _reservationListMode =>
      _preferredListMode ?? MediaQuery.sizeOf(context).width < 760;
  final List<String> _fallbackLocations = const [
    'Mekan1',
    'Mekan2',
    'Mekan3',
    'Mekan4',
    'Mekan5',
  ];
  List<String> _locations = [];
  Map<String, String> _locationNameToId = {};
  String? _selectedLocationForCreate;
  final Set<int> _selectedStartMinutesForCreate = <int>{};
  Reservation? _blockedSelection;

  final EdgeInsets _pagePadding = const EdgeInsets.symmetric(horizontal: 16);

  Map<String, dynamic> _asStringMap(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return const <String, dynamic>{};
  }

  void filtre(String kelime) {
    final query = normalizeTr(kelime);
    _aramaSonucu.value =
        danisanlar.where((e) {
          final name = normalizeTr((e['adi'] ?? '').toString());
          final surname = normalizeTr((e['soyadi'] ?? '').toString());
          final phone = normalizeTr(_resolvePhone(e));
          return name.contains(query) ||
              surname.contains(query) ||
              phone.contains(query);
        }).toList()..sort(
          (a, b) => (a['adi'] ?? '').toString().compareTo(
            (b['adi'] ?? '').toString(),
          ),
        );
  }

  String _resolvePhone(Map<dynamic, dynamic> data) {
    final phone = normalizePhone((data['telefon'] ?? '').toString());
    if (phone.isNotEmpty) {
      return phone;
    }
    return normalizePhone((data['ogrencitel'] ?? '').toString());
  }

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>?
  _studentsSubscription;

  void _listenToFirestoreChanges() {
    final kurumkodu = kurum.data["kurumkodu"]?.toString();
    if (kurumkodu == null || kurumkodu.isEmpty) {
      return;
    }
    _listeningInstitutionId = kurumkodu;
    final studentsRef = FirebaseFirestore.instance
        .collection("kurumlar")
        .doc(kurumkodu)
        .collection("danisanlar");

    _studentsSubscription = studentsRef.snapshots().listen((snapshot) {
      final updatedStudents = snapshot.docs
          .where((doc) => doc.data()['arsivlendi'] != true)
          .map((doc) {
            final data = Map<String, dynamic>.from(doc.data());
            data["id"] = doc.id;

            final rawNo = data["no"];
            if (rawNo is! int) {
              data["no"] = int.tryParse(rawNo?.toString() ?? "0") ?? 0;
            }

            return data;
          })
          .toList();

      updatedStudents.sort((a, b) {
        final nameA = (a['adi'] ?? '').toString();
        final nameB = (b['adi'] ?? '').toString();
        return nameA.compareTo(nameB);
      });

      danisanlar.assignAll(updatedStudents);

      if (_aramaController.text.isNotEmpty) {
        filtre(_aramaController.text);
      }
    });
  }

  void _listenToMekanChanges() {
    final kurumkodu = kurum.data["kurumkodu"]?.toString();
    if (kurumkodu == null || kurumkodu.isEmpty) {
      return;
    }
    _listeningInstitutionId = kurumkodu;
    final mekanRef = FirebaseFirestore.instance
        .collection("kurumlar")
        .doc(kurumkodu)
        .collection("mekanlar");

    _mekanSubscription = mekanRef.snapshots().listen((snapshot) {
      final mekanlar =
          snapshot.docs
              .map((doc) {
                final data = Map<String, dynamic>.from(doc.data());
                final name = (data['adi'] ?? '').toString().trim();
                final sequence = _parseSequenceNo(data['siraNo']);
                return _MekanLocation(
                  id: doc.id,
                  name: name,
                  sequence: sequence,
                );
              })
              .where((mekan) => mekan.name.isNotEmpty)
              .toList()
            ..sort(_compareMekanLocations);

      if (!mounted) {
        return;
      }
      setState(() {
        _locations = mekanlar.map((mekan) => mekan.name).toList();
        _locationNameToId = {for (final m in mekanlar) m.name: m.id};
      });
    });
  }

  @override
  void initState() {
    super.initState();
    _listenToFirestoreChanges();
    _listenToMekanChanges();
    _institutionWatcher = ever(kurum.data, (_) {
      final yeniKurumKodu = kurum.data["kurumkodu"]?.toString();
      if (yeniKurumKodu == null || yeniKurumKodu.isEmpty) {
        return;
      }
      if (yeniKurumKodu == _listeningInstitutionId) {
        return;
      }
      _studentsSubscription?.cancel();
      _mekanSubscription?.cancel();
      _listenToFirestoreChanges();
      _listenToMekanChanges();
    });
  }

  @override
  void dispose() {
    _studentsSubscription?.cancel();
    _mekanSubscription?.cancel();
    _aramaController.dispose();
    _searchFocus.dispose();
    _institutionWatcher?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return WillPopScope(
      onWillPop: _confirmExitOnBack,
      child: Scaffold(
        appBar: AppBar(
          toolbarHeight: 64,
          title: Obx(
            () => Row(
              children: [
                const MebsLogo(size: 34),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Takvim',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        [kurum.data['kisaad'], user.data['kisaad']]
                            .map((value) => (value ?? '').toString())
                            .where((value) => value.isNotEmpty)
                            .join(' • '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            const SupportChatButton(),
            Obx(
              () => _NotificationBell(
                userId: (user.data['uid'] ?? '').toString(),
              ),
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.keyK, control: true):
                _searchFocus.requestFocus,
            const SingleActivator(LogicalKeyboardKey.keyK, meta: true):
                _searchFocus.requestFocus,
          },
          child: SafeArea(
            top: false,
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1600),
                child: Column(
                  children: [
                    Padding(
                      padding: _pagePadding.copyWith(top: 4, bottom: 8),
                      child: _buildSearchField(),
                    ),
                    Expanded(
                      child: Obx(() {
                        if (!_canSearchStudents) {
                          return _buildReservationSection();
                        }
                        final query = _searchQuery.value.trim();
                        if (query.isEmpty) {
                          return _buildReservationSection();
                        }
                        if (_aramaSonucu.isEmpty) {
                          return _buildSearchEmptyState();
                        }
                        return _buildResultList();
                      }),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        // Koyu başlığın üstünde saat ve pil beyaz görünsün (iOS ve Android).
        drawer: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.light,
          child: Drawer(
          child: ListView(
            padding: const EdgeInsets.all(0.0),
            children: <Widget>[
              UserAccountsDrawerHeader(
                accountName: Text("${user.data["adi"]} ${user.data["soyadi"]}"),
                accountEmail: Text("${user.data["email"]}"),
                currentAccountPicture: const CircleAvatar(
                  backgroundImage: AssetImage("assets/images/profile.png"),
                  radius: 50.0,
                ),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: const Text('Profilim'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.pushNamed(
                    context,
                    '/kullaniciprofil',
                    arguments: (user.data['uid'] ?? '').toString(),
                  );
                },
              ),
              if (canManageWhatsAppMessages(user.data))
                ListTile(
                  leading: const Icon(Icons.chat_outlined),
                  title: const Text('WhatsApp Mesajları'),
                  onTap: () {
                    Navigator.pop(context);
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => WhatsAppMesajlariPage(
                          orgId: (kurum.data['kurumkodu'] ?? '').toString(),
                          canToggleAi: isManagerUser(user.data),
                          aiAvailable: Membership.of(kurum.data).aiActive,
                          openCustomer: (context, customerId) => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => DanisanProfil(id: customerId),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              if (isManagerUser(user.data) &&
                  Membership.of(kurum.data).userManagement)
                ListTile(
                  leading: const Icon(Icons.badge_outlined),
                  title: const Text("Personel Yönetimi"),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const Kullanicilar(),
                      ),
                    );
                  },
                ),
              if (user.data['ustyonetici']?.toString().toLowerCase() == 'admin')
                ListTile(
                  leading: const Icon(Icons.apartment_outlined),
                  title: const Text('Kurumlar'),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const KurumlarPage(),
                      ),
                    );
                  },
                ),
              if (user.data['ustyonetici']?.toString().toLowerCase() == 'admin')
                ListTile(
                  leading: const Icon(Icons.menu_book_outlined),
                  title: const Text('Hizmet Kataloğu (kurulum)'),
                  onTap: () {
                    Navigator.pop(context);
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const HizmetKataloguPage(),
                      ),
                    );
                  },
                ),
              if (user.data['ustyonetici']?.toString().toLowerCase() == 'admin')
                ListTile(
                  leading: const Icon(Icons.swap_horiz),
                  title: const Text('Kurum Değiştir'),
                  onTap: () async {
                    Navigator.pop(context);
                    final result = await showInstitutionSwitchDialog(
                      context: context,
                      userController: user,
                      institutionController: kurum,
                    );
                    if (!mounted || result == null) {
                      return;
                    }
                    final message = result.reset
                        ? 'Varsayılan kurum ve role dönüldü.'
                        : '${result.institutionName ?? ''} kurumunda ${result.role ?? ''} rolüyle devam ediyorsunuz.';
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(SnackBar(content: Text(message.trim())));
                  },
                ),
              if (user.data['ustyonetici']?.toString().toLowerCase() == 'admin')
                ListTile(
                  leading: const Icon(Icons.sms_outlined),
                  title: const Text('SMS Sağlayıcılar (kurum kaydı)'),
                  onTap: () {
                    Navigator.pop(context);
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const SmsProvidersPage(),
                      ),
                    );
                  },
                ),
              if (user.data['ustyonetici']?.toString().toLowerCase() == 'admin')
                ListTile(
                  leading: const Icon(Icons.forum_outlined),
                  title: const Text('Kanal Talepleri (WhatsApp / Instagram)'),
                  onTap: () {
                    Navigator.pop(context);
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const KanalTalepleriPage(),
                      ),
                    );
                  },
                ),
              // Kuruma özel AI talimatları — kurum yöneticileri düzenler
              if (isManagerUser(user.data))
                ListTile(
                  leading: const Icon(Icons.smart_toy_outlined),
                  title: const Text('AI Asistan Talimatları'),
                  onTap: () {
                    Navigator.pop(context);
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const AiPlatformSettingsPage(),
                      ),
                    );
                  },
                ),
              if (isManagerUser(user.data))
                ListTile(
                  leading: const Icon(Icons.settings_outlined),
                  title: const Text("Ayarlar"),
                  onTap: () {
                    Navigator.pop(context);
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const AdminSettingsPage(),
                      ),
                    );
                  },
                ),
              if (isManagerUser(user.data))
                ListTile(
                  leading: const Icon(Icons.auto_fix_high_outlined),
                  title: const Text('Kurulum Sihirbazı'),
                  onTap: () {
                    Navigator.pop(context);
                    Navigator.of(context).pushNamed('/kurulum');
                  },
                ),
              ListTile(
                leading: const Icon(Icons.palette_outlined),
                title: const Text('Görünüm'),
                onTap: () {
                  Navigator.pop(context);
                  showAppearanceSheet(context);
                },
              ),
              ListTile(
                leading: const Icon(Icons.help_outline),
                title: const Text('Yardım'),
                onTap: () async {
                  Navigator.pop(context);
                  final uri = Uri.parse('https://kurumtakip-docs.web.app');
                  if (await launcher.canLaunchUrl(uri)) {
                    // Kılavuz yeni sekmede açılır; uygulamadan çıkılmaz.
                    await launcher.launchUrl(
                      uri,
                      mode: launcher.LaunchMode.externalApplication,
                      webOnlyWindowName: '_blank',
                    );
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.privacy_tip_outlined),
                title: const Text('Gizlilik Politikası'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const GizlilikPolitikasiPage(),
                    ),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.lock_reset_outlined),
                title: const Text('Şifre Değiştir'),
                onTap: () async {
                  Navigator.pop(context);
                  await _showChangePasswordDialog();
                },
              ),
              ListTile(
                leading: const Icon(Icons.logout),
                title: const Text("Çıkış Yap"),
                onTap: () async {
                  Navigator.pop(context);
                  await _performLogout();
                },
              ),
              ListTile(
                leading: const Icon(Icons.close),
                title: const Text("Kapat"),
                onTap: () async {
                  Navigator.pop(context);
                  await _requestAppExit();
                },
              ),
            ],
          ),
        ),
        ),
      ),
    );
  }

  Future<void> _requestAppExit() async {
    final shouldExit = await _showExitConfirmationDialog();
    if (!shouldExit) {
      return;
    }
    if (!mounted) {
      return;
    }
    if (kIsWeb) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Web sürümünde uygulamayı kapatmak için sekmeyi kapatın.',
          ),
        ),
      );
      return;
    }
    if (GetPlatform.isIOS || GetPlatform.isMacOS) {
      exit(0);
    }
    SystemNavigator.pop();
  }

  Future<void> _performLogout() async {
    try {
      await FirebaseAuth.instance.signOut();
    } catch (_) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Çıkış yapılırken bir sorun oluştu. Lütfen tekrar deneyin.',
          ),
        ),
      );
      return;
    }

    danisanlar.clear();
    user.data.value = {};
    kurum.data.value = {};
    kurum.currentInstitutionId = null;

    if (!mounted) {
      return;
    }

    Navigator.of(context).pushNamedAndRemoveUntil('/login', (route) => false);
  }

  Future<bool> _confirmExitOnBack() async {
    final query = _searchQuery.value.trim();
    if (query.isNotEmpty) {
      _aramaController.clear();
      _aramaSonucu.clear();
      _searchQuery.value = '';
      if (mounted) {
        FocusScope.of(context).unfocus();
      }
      return false;
    }
    return await _showExitConfirmationDialog();
  }

  Future<bool> _showExitConfirmationDialog() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Çıkış Onayı'),
          content: const Text('Uygulamadan çıkmak istediğinize emin misiniz?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Hayır'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Evet'),
            ),
          ],
        );
      },
    );
    return result ?? false;
  }

  Future<String?> _openDanisanEklePage({
    String? initialFullName,
    bool openProfileAfterCreate = true,
  }) async {
    if (!mounted) {
      return null;
    }
    FocusScope.of(context).unfocus();
    final result = await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DanisanEklePage(initialFullName: initialFullName),
      ),
    );
    if (!mounted ||
        result == null ||
        result is! String ||
        result.trim().isEmpty) {
      return null;
    }
    final newStudentId = result.trim();
    if (openProfileAfterCreate) {
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => DanisanProfil(id: newStudentId)),
      );
      if (!mounted) {
        return newStudentId;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('${Terms.one} kaydedildi.')));
    }
    return newStudentId;
  }

  bool get _isManager => isManagerUser(user.data);

  bool get _canCreateReservation => canCreateReservation(user.data);

  bool get _canSearchStudents => canSearchStudents(user.data);

  bool get _canViewContactInfo => canViewContactInfo(user.data);

  bool get _canViewAllReservations => canViewAllReservations(user.data);

  bool get _canUpdateReservation => canUpdateReservation(user.data);

  String _currentUserId() {
    return (user.data['email'] ?? user.data['uid'] ?? '').toString();
  }

  void _updateSelectedDay(DateTime day) {
    setState(() {
      _selectedDay = DateUtils.dateOnly(day);
      _selectedLocationForCreate = null;
      _selectedStartMinutesForCreate.clear();
      _blockedSelection = null;
    });
  }

  void _toggleCreateSlot(String location, int startMinutes) {
    setState(() {
      _blockedSelection = null;
      if (_selectedLocationForCreate != location) {
        _selectedLocationForCreate = location;
        _selectedStartMinutesForCreate
          ..clear()
          ..add(startMinutes);
        return;
      }
      if (_selectedStartMinutesForCreate.contains(startMinutes)) {
        _selectedStartMinutesForCreate.remove(startMinutes);
        if (_selectedStartMinutesForCreate.isEmpty) {
          _selectedLocationForCreate = null;
        }
        return;
      }
      _selectedStartMinutesForCreate.add(startMinutes);
    });
  }

  Future<void> _blockSelectedSlots() async {
    final location = _selectedLocationForCreate;
    if (location == null || _selectedStartMinutesForCreate.isEmpty) return;
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    if (kurumkodu.isEmpty) return;
    final sessionHours = _asMap(_asMap(kurum.data['settings'])['sessionHours']);
    final sessionConfig = _resolveSessionHours(sessionHours, _selectedDay);
    final interval = sessionConfig.intervalMinutes > 0
        ? sessionConfig.intervalMinutes
        : _slotDurationMinutes;
    final sorted = _selectedStartMinutesForCreate.toList()..sort();
    final startMinutes = sorted.first;
    final endMinutes = sorted.last + interval;
    final slotDateTime = DateTime(
      _selectedDay.year,
      _selectedDay.month,
      _selectedDay.day,
    ).add(Duration(minutes: startMinutes));
    final locationId = _locationNameToId[location];
    await AdminReservationService().save(
      orgId: kurumkodu,
      customerId: '__blocked__',
      reservationId: FirebaseFirestore.instance
          .collection('kurumlar')
          .doc(kurumkodu)
          .collection('rezervasyonlar')
          .doc()
          .id,
      update: false,
      action: 'block',
      payload: {
        'date': Timestamp.fromDate(slotDateTime),
        'startMinutes': startMinutes,
        'endMinutes': endMinutes,
        'locationName': location,
        if (locationId != null) 'locationId': locationId,
        'customerId': '__blocked__',
        'customerName': 'Kapalı',
        'status': 'blocked',
        'createdAt': FieldValue.serverTimestamp(),
      },
    );
    setState(() {
      _selectedLocationForCreate = null;
      _selectedStartMinutesForCreate.clear();
    });
  }

  /// Taşır; müşteriye WhatsApp mesajı arka planda gittiyse true döner.
  Future<bool> _saveMove(
    String kurumkodu,
    Reservation reservation,
    String location,
    int startMinutes, {
    bool notify = false,
  }) async {
    final day = DateUtils.dateOnly(reservation.date ?? _selectedDay);
    final endMinutes =
        startMinutes + (reservation.endMinutes - reservation.startMinutes);
    final locationId = _locationNameToId[location];
    final result = await AdminReservationService().save(
      orgId: kurumkodu,
      customerId: reservation.customerId,
      reservationId: reservation.id,
      update: true,
      action: 'move',
      payload: {
        if (notify) 'notify': true,
        'date': Timestamp.fromDate(day.add(Duration(minutes: startMinutes))),
        'startMinutes': startMinutes,
        'endMinutes': endMinutes,
        'locationName': location,
        if (locationId != null) 'locationId': locationId,
      },
    );
    return result['notified'] == true;
  }

  /// Takvimde sürükle-bırak ile randevu taşıma.
  Future<void> _moveReservation(
    Reservation reservation,
    String location,
    int startMinutes,
  ) async {
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    if (kurumkodu.isEmpty) return;
    final endMinutes =
        startMinutes + (reservation.endMinutes - reservation.startMinutes);
    var notify = true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Randevu taşınsın mı?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                reservation.customerName.isNotEmpty
                    ? reservation.customerName
                    : reservation.customerShortName,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(
                '${_formatMinutes(reservation.startMinutes)}-${_formatMinutes(reservation.endMinutes)}  ${reservation.location}',
                style: const TextStyle(decoration: TextDecoration.lineThrough),
              ),
              Text(
                '${_formatMinutes(startMinutes)}-${_formatMinutes(endMinutes)}  $location',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: notify,
                onChanged: (v) => setDialogState(() => notify = v ?? false),
                title: Text('${Terms.dative} WhatsApp ile bildir'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Vazgeç'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Taşı'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    var notifiedAutomatically = false;
    try {
      notifiedAutomatically = await _saveMove(
        kurumkodu,
        reservation,
        location,
        startMinutes,
        notify: notify,
      );
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            error is StateError ? error.message : friendlyError(error),
          ),
        ),
      );
      return;
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          notifiedAutomatically
              ? 'Randevu taşındı, ${Terms.dativeLower} WhatsApp ile bildirildi.'
              : 'Randevu taşındı.',
        ),
        action: SnackBarAction(
          label: 'Geri al',
          onPressed: () async {
            final moved = reservation.movedTo(
              location: location,
              startMinutes: startMinutes,
            );
            try {
              await _saveMove(
                kurumkodu,
                moved,
                reservation.location,
                reservation.startMinutes,
              );
            } catch (error) {
              messenger.showSnackBar(
                SnackBar(
                  content: Text(
                    error is StateError ? error.message : friendlyError(error),
                  ),
                ),
              );
            }
          },
        ),
      ),
    );
    if (notify && !notifiedAutomatically) {
      await _sendReservationViaWhatsApp(
        reservation.movedTo(location: location, startMinutes: startMinutes),
        isReminder: false,
        changed: true,
      );
    }
  }

  Future<void> _unblockReservation(Reservation reservation) async {
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    if (kurumkodu.isEmpty) return;
    await AdminReservationService().save(
      orgId: kurumkodu,
      customerId: '',
      reservationId: reservation.id,
      update: true,
      action: 'remove',
      payload: {},
    );
    setState(() => _blockedSelection = null);
  }

  ReservationPrefill? _buildReservationPrefillFromSelection() {
    final selectedLocation = _selectedLocationForCreate;
    if (selectedLocation == null || _selectedStartMinutesForCreate.isEmpty) {
      return null;
    }
    final sessionHours = _asMap(_asMap(kurum.data['settings'])['sessionHours']);
    final sessionConfig = _resolveSessionHours(sessionHours, _selectedDay);
    final interval = sessionConfig.intervalMinutes > 0
        ? sessionConfig.intervalMinutes
        : _slotDurationMinutes;
    final sortedSlots = _selectedStartMinutesForCreate.toList()..sort();
    final startMinutes = sortedSlots.first;
    final endMinutes = sortedSlots.last + interval;
    return ReservationPrefill(
      day: _selectedDay,
      locationName: selectedLocation,
      startMinutes: startMinutes,
      endMinutes: endMinutes,
    );
  }

  Future<void> _openReservationCreateDialog() async {
    final prefill = _buildReservationPrefillFromSelection();
    if (prefill == null || !mounted) {
      return;
    }
    final initialQuery = _aramaController.text.trim();
    final selectedStudentId = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        final searchController = TextEditingController(text: initialQuery);
        var query = initialQuery;
        final sortedStudents = danisanlar.toList()
          ..sort((a, b) {
            final nameA = (a['adi'] ?? '').toString();
            final nameB = (b['adi'] ?? '').toString();
            return nameA.compareTo(nameB);
          });

        List<Map<dynamic, dynamic>> filterStudents() {
          final normalizedQuery = normalizeTr(query.trim());
          if (normalizedQuery.isEmpty) {
            return sortedStudents;
          }
          return sortedStudents.where((item) {
            final name = normalizeTr((item['adi'] ?? '').toString());
            final surname = normalizeTr((item['soyadi'] ?? '').toString());
            final fullName = '$name $surname'.trim();
            return name.contains(normalizedQuery) ||
                surname.contains(normalizedQuery) ||
                fullName.contains(normalizedQuery);
          }).toList();
        }

        return StatefulBuilder(
          builder: (context, setDialogState) {
            final filtered = filterStudents();
            return AlertDialog(
              title: const Text('Randevu Giriş'),
              content: SizedBox(
                width: 520,
                height: 420,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${prefill.locationName} • ${DateFormat('dd.MM.yyyy').format(prefill.day)} • '
                      '${_formatMinutes(prefill.startMinutes)} - ${_formatMinutes(prefill.endMinutes)}',
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: searchController,
                      textCapitalization: TextCapitalization.words,
                      onChanged: (value) {
                        setDialogState(() {
                          query = value;
                        });
                      },
                      decoration: InputDecoration(
                        labelText: '${Terms.one} ara',
                        prefixIcon: Icon(Icons.search),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerRight,
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          final newId = await _openDanisanEklePage(
                            initialFullName: query.trim(),
                            openProfileAfterCreate: false,
                          );
                          if (!mounted || newId == null || newId.isEmpty) {
                            return;
                          }
                          if (!dialogContext.mounted) {
                            return;
                          }
                          Navigator.of(dialogContext).pop(newId);
                        },
                        icon: const Icon(Icons.person_add_alt_1),
                        label: const Text('Ekle'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: filtered.isEmpty
                          ? AppEmptyState(
                              icon: Icons.person_search_outlined,
                              title: '${Terms.one} bulunamadı',
                              message:
                                  'Aramanızı değiştirin veya yeni ${Terms.lower} ekleyin.',
                              compact: true,
                            )
                          : ListView.separated(
                              itemCount: filtered.length,
                              separatorBuilder: (_, __) =>
                                  const Divider(height: 1),
                              itemBuilder: (_, index) {
                                final item = filtered[index];
                                final id = resolveStudentId(item).toString();
                                final adi = (item['adi'] ?? '').toString();
                                final soyadi = (item['soyadi'] ?? '')
                                    .toString();
                                return ListTile(
                                  dense: true,
                                  title: Text('$adi $soyadi'.trim()),
                                  onTap: () =>
                                      Navigator.of(dialogContext).pop(id),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Vazgeç'),
                ),
              ],
            );
          },
        );
      },
    );

    if (!mounted ||
        selectedStudentId == null ||
        selectedStudentId.trim().isEmpty) {
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DanisanProfil(
          id: selectedStudentId.trim(),
          openReservationFormOnStart: true,
          initialReservationPrefill: prefill,
        ),
      ),
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _selectedLocationForCreate = null;
      _selectedStartMinutesForCreate.clear();
    });
  }

  int _parseSequenceNo(dynamic value) {
    if (value is int) {
      return value;
    }
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  int _compareMekanLocations(_MekanLocation first, _MekanLocation second) {
    final firstOrder = first.sequence > 0 ? first.sequence : 1 << 30;
    final secondOrder = second.sequence > 0 ? second.sequence : 1 << 30;
    if (firstOrder != secondOrder) {
      return firstOrder.compareTo(secondOrder);
    }
    return first.name.compareTo(second.name);
  }

  List<String> get _resolvedLocations =>
      _locations.isEmpty ? _fallbackLocations : _locations;

  void _handleReservationTap(Reservation reservation) {
    if (!mounted) {
      return;
    }
    if (reservation.customerId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${Terms.one} bilgisi bulunamadı.')),
      );
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => DanisanProfil(id: reservation.customerId),
      ),
    );
  }

  Widget _buildReservationSection() {
    final kurumkodu = (kurum.data["kurumkodu"] ?? '').toString();
    if (kurumkodu.isEmpty) {
      return const Center(child: Text('Randevu tablosu yüklenemedi.'));
    }
    final sessionHours = _asMap(_asMap(kurum.data['settings'])['sessionHours']);
    final sessionConfig = _resolveSessionHours(sessionHours, _selectedDay);
    final dayStart = DateUtils.dateOnly(_selectedDay);
    final dayEnd = dayStart.add(Duration(minutes: sessionConfig.endMinutes));
    Query<Map<String, dynamic>> reservationsQuery = FirebaseFirestore.instance
        .collection("kurumlar")
        .doc(kurumkodu)
        .collection('rezervasyonlar')
        .where('date', isGreaterThanOrEqualTo: Timestamp.fromDate(dayStart))
        .where('date', isLessThan: Timestamp.fromDate(dayEnd));
    if (!_canViewAllReservations) {
      final currentUserId = _currentUserId();
      reservationsQuery = reservationsQuery.where(
        'assignedUserId',
        isEqualTo: currentUserId.isNotEmpty ? currentUserId : '__none__',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: _pagePadding.copyWith(top: 8, bottom: 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Text(
                  'Randevular',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              IconButton(
                tooltip: 'Liste görünümü',
                icon: const Icon(Icons.view_list_outlined),
                isSelected: _reservationListMode,
                color: _reservationListMode
                    ? Theme.of(context).colorScheme.primary
                    : null,
                onPressed: () => setState(() => _preferredListMode = true),
              ),
              IconButton(
                tooltip: 'Tablo görünümü',
                icon: const Icon(Icons.grid_view_outlined),
                isSelected: !_reservationListMode,
                color: !_reservationListMode
                    ? Theme.of(context).colorScheme.primary
                    : null,
                onPressed: () => setState(() => _preferredListMode = false),
              ),
              if (!_reservationListMode) ...[
                if (_blockedSelection != null && _canCreateReservation)
                  IconButton(
                    tooltip: 'Kilidi Aç',
                    style: IconButton.styleFrom(
                      backgroundColor: Theme.of(
                        context,
                      ).colorScheme.errorContainer,
                      foregroundColor: Theme.of(
                        context,
                      ).colorScheme.onErrorContainer,
                    ),
                    onPressed: () => _unblockReservation(_blockedSelection!),
                    icon: const Icon(Icons.lock_open_rounded, size: 18),
                  ),
                if (_selectedStartMinutesForCreate.isNotEmpty &&
                    _canCreateReservation)
                  IconButton(
                    tooltip: 'Seçili Saatleri Kapat',
                    onPressed: _blockSelectedSlots,
                    icon: const Icon(Icons.lock_outline_rounded, size: 18),
                  ),
                if (_canCreateReservation &&
                    _selectedStartMinutesForCreate.isNotEmpty)
                  FilledButton.icon(
                    onPressed: _openReservationCreateDialog,
                    icon: const Icon(Icons.add),
                    label: const Text('Randevu oluştur'),
                  ),
              ],
            ],
          ),
        ),
        if (_reservationListMode)
          Padding(
            padding: _pagePadding.copyWith(bottom: 8),
            child: DayNavigation(
              day: _selectedDay,
              onChanged: _updateSelectedDay,
            ),
          ),
        if (_reservationListMode)
          Expanded(child: _buildReservationListView(kurumkodu))
        else
          Expanded(
            child: Padding(
              padding: _pagePadding.copyWith(bottom: 16),
              child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: reservationsQuery.snapshots(),
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return const Center(child: Text('Randevular yüklenemedi.'));
                  }
                  if (!snapshot.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final reservations = snapshot.data!.docs
                      .where((doc) => !isCancelledReservationStatus(doc.data()['status']))
                      .map((doc) => Reservation.fromSnapshot(doc))
                      .toList();
                  final reservationIds = reservations
                      .map((entry) => entry.id)
                      .toSet();
                  final completedStream = FirebaseFirestore.instance
                      .collectionGroup('islemler')
                      .where('kurumId', isEqualTo: kurumkodu)
                      .where(
                        'reservationDate',
                        isGreaterThanOrEqualTo: Timestamp.fromDate(
                          DateUtils.dateOnly(_selectedDay),
                        ),
                      )
                      .where(
                        'reservationDate',
                        isLessThan: Timestamp.fromDate(
                          DateUtils.dateOnly(
                            _selectedDay,
                          ).add(const Duration(days: 1)),
                        ),
                      )
                      .snapshots();
                  return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: completedStream,
                    builder: (context, completedSnapshot) {
                      final completedByReservation = completedSnapshot.hasData
                          ? _extractCompletedOperationKeys(
                              completedSnapshot.data!.docs,
                              reservationIds,
                            )
                          : <String, Set<String>>{};
                      return ReservationGrid(
                        selectedDay: _selectedDay,
                        locations: _resolvedLocations,
                        reservations: reservations,
                        completedByReservation: completedByReservation,
                        sessionHours: sessionHours,
                        selectedLocationForCreate: _selectedLocationForCreate,
                        selectedStartMinutesForCreate:
                            _selectedStartMinutesForCreate,
                        onDayChanged: _updateSelectedDay,
                        onEmptyCellTap: _toggleCreateSlot,
                        onReservationTap: _handleReservationTap,
                        canBlock: _canCreateReservation,
                        onReservationMove: _canUpdateReservation
                            ? _moveReservation
                            : null,
                        blockedSelectionId: _blockedSelection?.id,
                        onBlockedCellTap: (reservation) {
                          setState(() {
                            _selectedLocationForCreate = null;
                            _selectedStartMinutesForCreate.clear();
                            _blockedSelection =
                                _blockedSelection?.id == reservation.id
                                ? null
                                : reservation;
                          });
                        },
                      );
                    },
                  );
                },
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildReservationListView(String kurumkodu) {
    final today = DateUtils.dateOnly(DateTime.now());
    final from = DateUtils.dateOnly(_selectedDay);
    final to = from.add(const Duration(days: 1));

    Query<Map<String, dynamic>> query = FirebaseFirestore.instance
        .collection('kurumlar')
        .doc(kurumkodu)
        .collection('rezervasyonlar')
        .where('date', isGreaterThanOrEqualTo: Timestamp.fromDate(from))
        .where('date', isLessThan: Timestamp.fromDate(to))
        .orderBy('date');

    if (!_canViewAllReservations) {
      final currentUserId = _currentUserId();
      query = FirebaseFirestore.instance
          .collection('kurumlar')
          .doc(kurumkodu)
          .collection('rezervasyonlar')
          .where(
            'assignedUserId',
            isEqualTo: currentUserId.isNotEmpty ? currentUserId : '__none__',
          )
          .where('date', isGreaterThanOrEqualTo: Timestamp.fromDate(from))
          .where('date', isLessThan: Timestamp.fromDate(to))
          .orderBy('date');
    }

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: query.snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return AppErrorState(
            error: snapshot.error,
            title: 'Randevular yüklenemedi',
          );
        }
        if (!snapshot.hasData) {
          return const AppLoadingList(itemCount: 5);
        }

        final allItems = snapshot.data!.docs
            .map((doc) => Reservation.fromSnapshot(doc))
            .where(
              (r) =>
                  !r.isBlocked &&
                  r.customerId.isNotEmpty &&
                  !isCancelledReservationStatus(r.status),
            )
            .toList();

        // Gün gün gruplandır
        final Map<DateTime, List<Reservation>> byDay = {};
        for (final r in allItems) {
          final day = DateUtils.dateOnly(r.date ?? today);
          byDay.putIfAbsent(day, () => []).add(r);
        }

        // Geçmişten geleceğe artan sıralama
        final sortedDays = byDay.keys.toList()..sort();

        if (sortedDays.isEmpty) {
          return Center(
            child: Padding(
              padding: _pagePadding,
              child: const AppEmptyState(
                icon: Icons.event_available_outlined,
                title: 'Bu gün için randevu yok',
                message:
                    'Takvimde boş bir saate dokunarak randevu oluşturabilirsiniz.',
                compact: true,
              ),
            ),
          );
        }

        final theme = Theme.of(context);

        return ListView.builder(
          padding: _pagePadding.copyWith(top: 4, bottom: 24),
          itemCount: sortedDays.length,
          itemBuilder: (context, index) {
            final day = sortedDays[index];
            final items = byDay[day]!
              ..sort((a, b) => a.startMinutes.compareTo(b.startMinutes));
            final isToday = day == today;
            final isTomorrow = day == today.add(const Duration(days: 1));
            final dayLabel = isToday
                ? 'Bugün • ${_formatDayLabel(day)}'
                : isTomorrow
                ? 'Yarın • ${_formatDayLabel(day)}'
                : '${_trWeekday(day.weekday)}, ${_formatDayLabel(day)}';

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 16, bottom: 6),
                  child: Row(
                    children: [
                      Container(
                        width: 4,
                        height: 16,
                        decoration: BoxDecoration(
                          color: isToday
                              ? theme.colorScheme.primary
                              : theme.colorScheme.outlineVariant,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        dayLabel,
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: isToday
                              ? theme.colorScheme.primary
                              : theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${items.length}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                ...items.map((r) {
                  final opNames = r.operations
                      .map((op) => op.operationName)
                      .where((n) => n.isNotEmpty)
                      .join(', ');
                  final subtitle = [
                    if (r.location.isNotEmpty) r.location,
                    if (opNames.isNotEmpty) opNames,
                    if (r.assignedUserName?.isNotEmpty == true)
                      r.assignedUserName!,
                  ].join(' • ');

                  return Card(
                    margin: const EdgeInsets.only(bottom: 6),
                    child: ListTile(
                      leading: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _formatMinutes(r.startMinutes),
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: theme.colorScheme.primary,
                            ),
                          ),
                          Text(
                            _formatMinutes(r.endMinutes),
                            style: theme.textTheme.labelSmall,
                          ),
                        ],
                      ),
                      title: Text(
                        r.customerName.isNotEmpty ? r.customerName : '-',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: r.reminderSent
                                ? 'Hatırlatma gönderildi • ${_reminderSentLabel(r)}'
                                : 'WhatsApp ile Gönder',
                            onPressed: () => _showReservationWhatsAppActions(r),
                            icon: Badge(
                              isLabelVisible: r.reminderSent,
                              backgroundColor: Colors.green,
                              label: const Icon(
                                Icons.check,
                                size: 10,
                                color: Colors.white,
                              ),
                              child: Image.asset(
                                'assets/icons/whatsapp.png',
                                width: 20,
                                height: 20,
                              ),
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                        ],
                      ),
                      onTap: r.customerId.isNotEmpty
                          ? () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => DanisanProfil(id: r.customerId),
                              ),
                            )
                          : null,
                    ),
                  );
                }),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildSearchField() {
    if (!_canSearchStudents) {
      return const SizedBox.shrink();
    }
    final searchField = TextFormField(
      focusNode: _searchFocus,
      textCapitalization: TextCapitalization.words,
      controller: _aramaController,
      textInputAction: TextInputAction.search,
      onChanged: (value) {
        _searchQuery.value = value;
        if (value.trim().isNotEmpty) {
          filtre(value);
        } else {
          _aramaSonucu.clear();
        }
      },
      decoration: InputDecoration(
        prefixIcon: const Icon(Icons.search_rounded),
        suffixIcon: Obx(
          () => _searchQuery.value.isEmpty
              ? const SizedBox.shrink()
              : IconButton(
                  tooltip: 'Aramayı temizle',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () {
                    _aramaController.clear();
                    _searchQuery.value = '';
                    _aramaSonucu.clear();
                    FocusScope.of(context).unfocus();
                  },
                ),
        ),
        hintText: '${Terms.one} ara',
      ),
    );
    if (!_isManager) return searchField;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (MediaQuery.textScalerOf(context).scale(1) > 1.3) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              searchField,
              const SizedBox(height: 8),
              _buildAddButton(),
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: searchField),
            const SizedBox(width: 12),
            if (constraints.maxWidth < 480)
              IconButton.filled(
                tooltip: '${Terms.one} ekle',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () => _openDanisanEklePage(
                  initialFullName: _aramaController.text.trim(),
                ),
                icon: const Icon(Icons.person_add_alt_1_outlined),
              )
            else
              _buildAddButton(),
          ],
        );
      },
    );
  }

  Widget _buildAddButton() {
    return FilledButton.icon(
      onPressed: () =>
          _openDanisanEklePage(initialFullName: _aramaController.text.trim()),
      icon: const Icon(Icons.person_add_alt_1_outlined),
      label: Text('${Terms.one} ekle'),
    );
  }

  Widget _buildResultList() {
    return ListView.builder(
      padding: _pagePadding.copyWith(bottom: 24),
      itemCount: _aramaSonucu.length,
      itemBuilder: (context, index) {
        final danisan = _aramaSonucu[index];
        final adi = (danisan["adi"] ?? '').toString();
        final soyadi = (danisan["soyadi"] ?? '').toString();
        final phone = _canViewContactInfo ? _resolvePhone(danisan) : '';
        final initials = [adi, soyadi]
            .where((part) => part.isNotEmpty)
            .map((part) => part.characters.first.toUpperCase())
            .join()
            .padRight(2, '?')
            .substring(0, 2);

        return Card(
          margin: const EdgeInsets.symmetric(vertical: 6),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          child: ListTile(
            onTap: () {
              final id = resolveStudentId(danisan);
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => DanisanProfil(id: id.toString()),
                ),
              );
            },
            leading: CircleAvatar(
              backgroundColor: Theme.of(context).colorScheme.primaryContainer,
              child: Text(initials),
            ),
            title: Text(
              "$adi $soyadi".trim().isEmpty
                  ? 'İsimsiz ${Terms.one}'
                  : "$adi $soyadi",
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            subtitle: Text(phone.isEmpty ? '-' : phone),
            trailing: phone.isEmpty
                ? null
                : IconButton(
                    tooltip: '${Terms.accusative} ara',
                    icon: const Icon(Icons.call_outlined),
                    onPressed: () => _launchDialer(phone),
                  ),
          ),
        );
      },
    );
  }

  Future<void> _launchDialer(String phone) async {
    final uri = Uri.parse('tel:$phone');
    if (await launcher.canLaunchUrl(uri)) {
      await launcher.launchUrl(uri);
    }
  }

  Future<void> _showReservationWhatsAppActions(Reservation reservation) async {
    final selected = await showModalBottomSheet<bool>(
      context: context,
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.event_note_outlined),
                title: const Text('Randevu Kayıt Bildirimi'),
                onTap: () => Navigator.of(sheetContext).pop(false),
              ),
              ListTile(
                leading: Icon(
                  reservation.reminderSent
                      ? Icons.mark_chat_read_outlined
                      : Icons.notifications_active_outlined,
                  color: reservation.reminderSent ? Colors.green : null,
                ),
                title: Text(
                  reservation.reminderSent
                      ? 'Hatırlatmayı Tekrar Gönder'
                      : 'Randevu Hatırlatma',
                ),
                subtitle: reservation.reminderSent
                    ? Text(_reminderSentLabel(reservation))
                    : null,
                onTap: () => Navigator.of(sheetContext).pop(true),
              ),
            ],
          ),
        );
      },
    );
    if (selected == null) return;
    await _sendReservationViaWhatsApp(reservation, isReminder: selected);
  }

  String _reminderSentLabel(Reservation reservation) {
    final at = reservation.reminderSentAt;
    if (at == null) return '';
    final parts = [
      'Gönderildi: ${DateFormat('dd.MM HH:mm').format(at)}',
      if (reservation.reminderSentBy != null) reservation.reminderSentBy!,
      if (reservation.reminderCount > 1) '${reservation.reminderCount} kez',
    ];
    return parts.join(' • ');
  }

  /// WhatsApp açıldıktan sonra randevuya "hatırlatma gönderildi" işareti koyar.
  /// Mesajın gerçekten gönderildiğini bilemeyiz; WhatsApp'ın açılması esas alınır.
  Future<void> _markReminderSent(
    String kurumkodu,
    Reservation reservation,
  ) async {
    final byName = [
      (user.data['adi'] ?? user.data['ad'] ?? '').toString().trim(),
      (user.data['soyadi'] ?? user.data['soyad'] ?? '').toString().trim(),
    ].where((p) => p.isNotEmpty).join(' ');
    try {
      await FirebaseFirestore.instance
          .collection('kurumlar')
          .doc(kurumkodu)
          .collection('rezervasyonlar')
          .doc(reservation.id)
          .update({
            'whatsappHatirlatma': {
              'sentAt': FieldValue.serverTimestamp(),
              'byUserId': _currentUserId(),
              'byName': byName,
              'count': reservation.reminderCount + 1,
            },
          });
    } catch (error) {
      debugPrint('Hatırlatma işareti kaydedilemedi: $error');
    }
  }

  String _buildReservationDateLabel(Reservation reservation) {
    final date = reservation.date;
    return date != null
        ? DateFormat('dd.MM.yyyy').format(date)
        : 'Tarih belirtilmedi';
  }

  String _buildReservationStartTimeLabel(Reservation reservation) {
    return _formatMinutes(reservation.startMinutes);
  }

  String _buildReservationOperationsLabel(Reservation reservation) {
    final names = reservation.operations
        .map((operation) => operation.operationName.trim())
        .where((name) => name.isNotEmpty)
        .toList();
    if (names.isNotEmpty) return names.join(', ');
    return 'İşlem belirtilmedi';
  }

  String _resolveTemplateName({
    required String fullName,
    required String format,
  }) {
    if (format == 'full') {
      return fullName.trim().isNotEmpty ? fullName.trim() : Terms.one;
    }
    final parts = fullName
        .trim()
        .split(RegExp(r'\s+'))
        .where((e) => e.isNotEmpty)
        .toList();
    if (parts.isNotEmpty) return parts.first;
    return Terms.one;
  }

  Future<Map<String, dynamic>> _loadMessageTemplate({
    required bool isReminder,
  }) async {
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString().trim();
    if (kurumkodu.isEmpty) return const <String, dynamic>{};
    try {
      final doc = await FirebaseFirestore.instance
          .collection('kurumlar')
          .doc(kurumkodu)
          .get();
      final data = doc.data() ?? const <String, dynamic>{};
      final settings = _asStringMap(data['settings']);
      final messageSettings = _asStringMap(settings['messageSettings']);
      final key = isReminder ? 'reminder' : 'reservation';
      return _asStringMap(messageSettings[key]);
    } catch (_) {
      return const <String, dynamic>{};
    }
  }

  String _buildReservationMessageFromTemplate({
    required Reservation reservation,
    required String targetName,
    required bool isReminder,
    required Map<String, dynamic> template,
    bool changed = false,
  }) {
    final salutation = (template['salutation'] ?? 'Sevgili').toString().trim();
    final includeOperation = template['includeOperation'] != false;
    final defaultBody = isReminder
        ? 'randevunuzu hatırlatırız.'
        : 'randevunuz oluşturulmuştur. Sağlıklı günler dileriz.';
    final body = (template['body'] ?? defaultBody).toString().trim();
    final dateLabel = _buildReservationDateLabel(reservation);
    final timeLabel = _buildReservationStartTimeLabel(reservation);
    final operationLabel = _buildReservationOperationsLabel(reservation);
    final locationLabel = reservation.location.trim();

    final lines = <String>[];
    final greeting = [
      if (salutation.isNotEmpty) salutation,
      targetName,
    ].join(' ').trim();
    if (greeting.isNotEmpty) {
      lines.add('$greeting,');
      lines.add('');
    }
    final opPrefix = includeOperation && operationLabel.isNotEmpty
        ? '$operationLabel '
        : '';
    if (changed) {
      lines.add(
        '${opPrefix}randevunuz $dateLabel tarihinde saat $timeLabel olarak değiştirilmiştir.',
      );
    } else {
      lines.add('$dateLabel tarihinde saat $timeLabel için $opPrefix$body');
    }
    if (locationLabel.isNotEmpty) {
      lines.add('📍 $locationLabel');
    }
    return lines.join('\n').trim();
  }

  Future<void> _sendReservationViaWhatsApp(
    Reservation reservation, {
    required bool isReminder,
    bool changed = false,
  }) async {
    if (reservation.customerId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${Terms.one} bilgisi bulunamadı.')),
      );
      return;
    }

    try {
      final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString().trim();
      final studentDoc = await FirebaseFirestore.instance
          .collection('kurumlar')
          .doc(kurumkodu)
          .collection('danisanlar')
          .doc(reservation.customerId)
          .get();
      final studentData = studentDoc.data() ?? const <String, dynamic>{};
      final phone = _resolvePhone(studentData);
      if (phone.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${Terms.genitive} telefon numarası kayıtlı değil.'),
          ),
        );
        return;
      }

      final template = await _loadMessageTemplate(isReminder: isReminder);
      final nameFormat = (template['nameFormat'] ?? 'first').toString().trim();
      final targetName = _resolveTemplateName(
        fullName: reservation.customerName,
        format: nameFormat,
      );
      final message = _buildReservationMessageFromTemplate(
        reservation: reservation,
        targetName: targetName,
        isReminder: isReminder,
        template: template,
        changed: changed,
      );

      final cleanPhone = phone.replaceAll(RegExp(r'[^0-9]'), '');
      final uri = Uri.parse(
        'https://wa.me/$cleanPhone?text=${Uri.encodeComponent(message)}',
      );
      if (await launcher.canLaunchUrl(uri)) {
        final opened = await launcher.launchUrl(
          uri,
          mode: launcher.LaunchMode.externalApplication,
        );
        if (opened && isReminder) {
          await _markReminderSent(kurumkodu, reservation);
        }
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'WhatsApp mesajı hazırlanamadı: ${friendlyError(error)}',
          ),
        ),
      );
    }
  }

  Future<void> _showChangePasswordDialog() async {
    final authUser = FirebaseAuth.instance.currentUser;
    if (authUser == null || authUser.email == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Kullanıcı bilgisi bulunamadı.')),
        );
      }
      return;
    }

    final currentPasswordController = TextEditingController();
    final newPasswordController = TextEditingController();
    final confirmPasswordController = TextEditingController();

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        bool isSaving = false;
        bool obscureCurrent = true;
        bool obscureNew = true;
        bool obscureConfirm = true;

        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Şifre Değiştir'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: currentPasswordController,
                      obscureText: obscureCurrent,
                      decoration: InputDecoration(
                        labelText: 'Mevcut şifre',
                        suffixIcon: IconButton(
                          icon: Icon(
                            obscureCurrent
                                ? Icons.visibility
                                : Icons.visibility_off,
                          ),
                          onPressed: () {
                            setDialogState(() {
                              obscureCurrent = !obscureCurrent;
                            });
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: newPasswordController,
                      obscureText: obscureNew,
                      decoration: InputDecoration(
                        labelText: 'Yeni şifre',
                        suffixIcon: IconButton(
                          icon: Icon(
                            obscureNew
                                ? Icons.visibility
                                : Icons.visibility_off,
                          ),
                          onPressed: () {
                            setDialogState(() {
                              obscureNew = !obscureNew;
                            });
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: confirmPasswordController,
                      obscureText: obscureConfirm,
                      decoration: InputDecoration(
                        labelText: 'Yeni şifre (tekrar)',
                        suffixIcon: IconButton(
                          icon: Icon(
                            obscureConfirm
                                ? Icons.visibility
                                : Icons.visibility_off,
                          ),
                          onPressed: () {
                            setDialogState(() {
                              obscureConfirm = !obscureConfirm;
                            });
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSaving
                      ? null
                      : () => Navigator.of(dialogContext).pop(),
                  child: const Text('Vazgeç'),
                ),
                FilledButton(
                  onPressed: isSaving
                      ? null
                      : () async {
                          final currentPassword = currentPasswordController.text
                              .trim();
                          final newPassword = newPasswordController.text.trim();
                          final confirmPassword = confirmPasswordController.text
                              .trim();

                          if (currentPassword.isEmpty ||
                              newPassword.isEmpty ||
                              confirmPassword.isEmpty) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Lütfen tüm alanları doldurun.'),
                              ),
                            );
                            return;
                          }
                          if (newPassword.length < 6) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Şifre en az 6 karakter olmalıdır.',
                                ),
                              ),
                            );
                            return;
                          }
                          if (newPassword != confirmPassword) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Yeni şifreler eşleşmiyor.'),
                              ),
                            );
                            return;
                          }

                          setDialogState(() {
                            isSaving = true;
                          });

                          try {
                            final credential = EmailAuthProvider.credential(
                              email: authUser.email!,
                              password: currentPassword,
                            );
                            await authUser.reauthenticateWithCredential(
                              credential,
                            );
                            await authUser.updatePassword(newPassword);
                            if (!mounted || !dialogContext.mounted) {
                              return;
                            }
                            Navigator.of(dialogContext).pop();
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Şifre güncellendi.'),
                              ),
                            );
                          } on FirebaseAuthException catch (e) {
                            String message =
                                'Şifre güncellenemedi: ${e.message}';
                            if (e.code == 'wrong-password') {
                              message = 'Mevcut şifre yanlış.';
                            } else if (e.code == 'weak-password') {
                              message = 'Şifre en az 6 karakter olmalıdır.';
                            } else if (e.code == 'requires-recent-login') {
                              message = 'Lütfen yeniden giriş yapın.';
                            }
                            if (mounted) {
                              ScaffoldMessenger.of(
                                context,
                              ).showSnackBar(SnackBar(content: Text(message)));
                            }
                          } catch (e) {
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Şifre güncellenemedi: ${friendlyError(e)}',
                                  ),
                                ),
                              );
                            }
                          } finally {
                            if (dialogContext.mounted) {
                              setDialogState(() {
                                isSaving = false;
                              });
                            }
                          }
                        },
                  child: isSaving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Güncelle'),
                ),
              ],
            );
          },
        );
      },
    );

    currentPasswordController.dispose();
    newPasswordController.dispose();
    confirmPasswordController.dispose();
  }

  Widget _buildSearchEmptyState() {
    return ListView(
      padding: _pagePadding.copyWith(top: 24, bottom: 32),
      children: [
        Icon(
          Icons.search_off_rounded,
          size: 48,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        const SizedBox(height: 16),
        Text(
          'Arama sonucu bulunamadı.',
          style: Theme.of(
            context,
          ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

class Reservation {
  const Reservation({
    required this.id,
    required this.customerId,
    required this.customerName,
    required this.location,
    required this.startMinutes,
    required this.endMinutes,
    required this.customerShortName,
    required this.assignedUserId,
    required this.assignedUserColor,
    required this.operations,
    this.date,
    this.assignedUserName,
    this.isBlocked = false,
    this.status = '',
    this.reminderSentAt,
    this.reminderSentBy,
    this.reminderCount = 0,
  });

  final String id;
  final String customerId;
  final String customerName;
  final String location;
  final int startMinutes;
  final int endMinutes;
  final String customerShortName;
  final String? assignedUserId;
  final Color? assignedUserColor;
  final String? assignedUserName;
  final List<_ReservationOperation> operations;
  final bool isBlocked;
  final String status;
  final DateTime? date;

  /// Elle gönderilen son WhatsApp hatırlatması (takvim listesinden).
  final DateTime? reminderSentAt;
  final String? reminderSentBy;
  final int reminderCount;

  bool get reminderSent => reminderSentAt != null;

  /// Taşındıktan sonraki hali (WhatsApp bildirimi için).
  Reservation movedTo({required String location, required int startMinutes}) {
    return Reservation(
      id: id,
      customerId: customerId,
      customerName: customerName,
      location: location,
      startMinutes: startMinutes,
      endMinutes: startMinutes + (endMinutes - this.startMinutes),
      customerShortName: customerShortName,
      assignedUserId: assignedUserId,
      assignedUserColor: assignedUserColor,
      operations: operations,
      date: date,
      assignedUserName: assignedUserName,
      isBlocked: isBlocked,
      status: status,
    );
  }

  factory Reservation.fromSnapshot(
    QueryDocumentSnapshot<Map<String, dynamic>> snapshot,
  ) {
    final data = snapshot.data();
    final date = _readTimestamp(data['date']);
    final startMinutes =
        _readInt(data['startMinutes']) ??
        (date != null ? date.hour * 60 + date.minute : 0);
    final endMinutes =
        _readInt(data['endMinutes']) ?? startMinutes + _slotDurationMinutes;
    final customerName = (data['customerName'] ?? '').toString().trim();
    final rawShortName = (data['customerShortName'] ?? '').toString().trim();
    final derivedShortName = customerName.isNotEmpty
        ? _buildShortNameFromFullName(customerName)
        : '';
    final resolvedShortName =
        derivedShortName.isNotEmpty && derivedShortName != '-'
        ? derivedShortName
        : (rawShortName.isNotEmpty ? rawShortName : '-');
    var assignedUserId = (data['assignedUserId'] ?? '').toString().trim();
    if (assignedUserId.isEmpty) {
      final rawOperations = data['operations'];
      if (rawOperations is List) {
        for (final item in rawOperations) {
          if (item is Map) {
            final fallbackId = (item['assignedUserId'] ?? '').toString().trim();
            if (fallbackId.isNotEmpty) {
              assignedUserId = fallbackId;
              break;
            }
          }
        }
      }
    }
    final assignedUserName = (data['assignedUserName'] ?? '').toString().trim();
    final assignedUserColor =
        _readColor(data['assignedUserColor']) ??
        (assignedUserId.isNotEmpty
            ? _resolveUserColor(assignedUserId)
            : (assignedUserName.isNotEmpty
                  ? _resolveUserColor(assignedUserName)
                  : null));
    final operations = _extractReservationOperations(data);
    final rawCustomerId = (data['customerId'] ?? '').toString().trim();
    final status = (data['status'] ?? '').toString().trim();
    final isBlocked = status == 'blocked' || rawCustomerId == '__blocked__';
    final reminder = data['whatsappHatirlatma'] is Map
        ? Map<String, dynamic>.from(data['whatsappHatirlatma'] as Map)
        : const <String, dynamic>{};
    final reminderBy = (reminder['byName'] ?? '').toString().trim();
    return Reservation(
      id: snapshot.id,
      customerId: rawCustomerId,
      customerName: customerName,
      location: (data['locationName'] ?? '').toString().trim(),
      startMinutes: startMinutes,
      endMinutes: endMinutes,
      customerShortName: resolvedShortName,
      assignedUserId: assignedUserId.isNotEmpty ? assignedUserId : null,
      assignedUserColor: assignedUserColor,
      assignedUserName: assignedUserName.isNotEmpty ? assignedUserName : null,
      operations: operations,
      isBlocked: isBlocked,
      status: status,
      date: _readTimestamp(data['date']),
      reminderSentAt: _readTimestamp(reminder['sentAt']),
      reminderSentBy: reminderBy.isNotEmpty ? reminderBy : null,
      reminderCount: _readInt(reminder['count']) ?? 0,
    );
  }
}

class _ReservationOperation {
  const _ReservationOperation({
    required this.operationId,
    required this.operationName,
  });

  final String operationId;
  final String operationName;
}

List<_ReservationOperation> _extractReservationOperations(
  Map<String, dynamic> data,
) {
  final operations = <_ReservationOperation>[];
  final rawOperations = data['operations'];
  if (rawOperations is List) {
    for (final item in rawOperations) {
      if (item is Map) {
        final opId = (item['operationId'] ?? '').toString().trim();
        final opName = (item['operationName'] ?? '').toString().trim();
        if (opId.isNotEmpty || opName.isNotEmpty) {
          operations.add(
            _ReservationOperation(operationId: opId, operationName: opName),
          );
        }
      }
    }
  }
  if (operations.isEmpty) {
    final opId = (data['operationId'] ?? '').toString().trim();
    final opName = (data['operationName'] ?? '').toString().trim();
    if (opId.isNotEmpty || opName.isNotEmpty) {
      operations.add(
        _ReservationOperation(operationId: opId, operationName: opName),
      );
    }
  }
  return operations;
}

class _MekanLocation {
  const _MekanLocation({
    required this.id,
    required this.name,
    required this.sequence,
  });

  final String id;
  final String name;
  final int sequence;
}

class TimeSlot {
  const TimeSlot({required this.time, required this.startMinutes});

  final TimeOfDay time;
  final int startMinutes;
}

class _SessionHoursConfig {
  const _SessionHoursConfig({
    required this.startMinutes,
    required this.endMinutes,
    required this.intervalMinutes,
  });

  final int startMinutes;
  final int endMinutes;
  final int intervalMinutes;
}

const int _slotDurationMinutes = 30;

List<TimeSlot> buildTimeSlots({
  int startMinutes = 9 * 60,
  int endMinutes = 20 * 60,
  int intervalMinutes = _slotDurationMinutes,
}) {
  final slots = <TimeSlot>[];
  final safeInterval = intervalMinutes > 0
      ? intervalMinutes
      : _slotDurationMinutes;
  var minutes = startMinutes;
  final safeEnd = endMinutes > startMinutes
      ? endMinutes
      : startMinutes + safeInterval;
  while (minutes < safeEnd) {
    final normalizedMinutes = minutes % (24 * 60);
    slots.add(
      TimeSlot(
        time: TimeOfDay(
          hour: normalizedMinutes ~/ 60,
          minute: normalizedMinutes % 60,
        ),
        startMinutes: minutes,
      ),
    );
    minutes += safeInterval;
  }
  return slots;
}

String formatTimeLabel(TimeOfDay time) {
  final hour = time.hour.toString().padLeft(2, '0');
  final minute = time.minute.toString().padLeft(2, '0');
  return '$hour:$minute';
}

String _formatDayLabel(DateTime day) {
  const months = [
    '',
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
  return '${day.day} ${months[day.month]} ${day.year}';
}

String _trWeekday(int weekday) {
  const days = [
    '',
    'Pazartesi',
    'Salı',
    'Çarşamba',
    'Perşembe',
    'Cuma',
    'Cumartesi',
    'Pazar',
  ];
  return days[weekday];
}

String _formatMinutes(int totalMinutes) {
  final normalized = totalMinutes % (24 * 60);
  final hours = (normalized ~/ 60).toString().padLeft(2, '0');
  final minutes = (normalized % 60).toString().padLeft(2, '0');
  return '$hours:$minutes';
}

Map<String, Reservation> buildReservationLookup(
  List<Reservation> reservations, {
  required int intervalMinutes,
}) {
  final lookup = <String, Reservation>{};
  final step = intervalMinutes > 0 ? intervalMinutes : _slotDurationMinutes;
  for (final reservation in reservations) {
    final endMinutes = reservation.endMinutes > reservation.startMinutes
        ? reservation.endMinutes
        : reservation.startMinutes + step;
    for (var slot = reservation.startMinutes; slot < endMinutes; slot += step) {
      lookup[_reservationKey(reservation.location, slot)] = reservation;
    }
  }
  return lookup;
}

String _weekdayKey(DateTime day) {
  switch (day.weekday) {
    case DateTime.monday:
      return 'mon';
    case DateTime.tuesday:
      return 'tue';
    case DateTime.wednesday:
      return 'wed';
    case DateTime.thursday:
      return 'thu';
    case DateTime.friday:
      return 'fri';
    case DateTime.saturday:
      return 'sat';
    case DateTime.sunday:
      return 'sun';
  }
  return 'mon';
}

Map<String, dynamic> _asMap(dynamic value) {
  if (value is Map<String, dynamic>) {
    return value;
  }
  if (value is Map) {
    return Map<String, dynamic>.from(value);
  }
  return {};
}

_SessionHoursConfig _resolveSessionHours(
  Map<String, dynamic> sessionHours,
  DateTime day,
) {
  final dayConfig = _asMap(sessionHours[_weekdayKey(day)]);
  final startMinutes = _readInt(dayConfig['startMinutes']) ?? 9 * 60;
  final rawEndMinutes = _readInt(dayConfig['endMinutes']) ?? 20 * 60;
  final intervalMinutes =
      _readInt(dayConfig['intervalMinutes']) ?? _slotDurationMinutes;
  final endNextDay =
      dayConfig['endNextDay'] == true || rawEndMinutes >= 24 * 60;
  final endMinutes = endNextDay ? rawEndMinutes + 24 * 60 : rawEndMinutes;
  final safeInterval = intervalMinutes > 0
      ? intervalMinutes
      : _slotDurationMinutes;
  if (endMinutes <= startMinutes) {
    return _SessionHoursConfig(
      startMinutes: 9 * 60,
      endMinutes: 20 * 60,
      intervalMinutes: _slotDurationMinutes,
    );
  }
  return _SessionHoursConfig(
    startMinutes: startMinutes,
    endMinutes: endMinutes,
    intervalMinutes: safeInterval,
  );
}

String _reservationKey(String location, int slotStartMinutes) {
  return '$location-$slotStartMinutes';
}

bool _isSameReservationOwner(Reservation first, Reservation second) {
  final firstKey = first.customerId.isNotEmpty ? first.customerId : first.id;
  final secondKey = second.customerId.isNotEmpty
      ? second.customerId
      : second.id;
  return firstKey == secondKey;
}

const List<Color> _userColorPalette = [
  Color(0xFFB3E5FC),
  Color(0xFFC8E6C9),
  Color(0xFFFFF9C4),
  Color(0xFFFFCCBC),
  Color(0xFFD1C4E9),
  Color(0xFFFFE0B2),
  Color(0xFFB2DFDB),
  Color(0xFFFFDDE6),
];

Color _resolveUserColor(String userId) {
  if (userId.isEmpty) {
    return const Color(0xFFE0E0E0);
  }
  final index = userId.hashCode.abs() % _userColorPalette.length;
  return _userColorPalette[index];
}

DateTime? _readTimestamp(dynamic value) {
  if (value is Timestamp) {
    return value.toDate();
  }
  if (value is DateTime) {
    return value;
  }
  return null;
}

int? _readInt(dynamic value) {
  if (value is int) {
    return value;
  }
  return int.tryParse(value?.toString() ?? '');
}

Color? _readColor(dynamic value) {
  if (value == null) {
    return null;
  }
  if (value is int) {
    return Color(value);
  }
  if (value is String) {
    final raw = value.trim().replaceAll('#', '');
    if (raw.isEmpty) {
      return null;
    }
    final normalized = raw.length == 6 ? 'FF$raw' : raw;
    final parsed = int.tryParse(normalized, radix: 16);
    if (parsed == null) {
      return null;
    }
    return Color(parsed);
  }
  return null;
}

Color _resolveForegroundColor(Color background, Color fallback) {
  final brightness = ThemeData.estimateBrightnessForColor(background);
  return brightness == Brightness.dark ? Colors.white : fallback;
}

String _buildShortNameFromFullName(String fullName) {
  final parts = fullName
      .trim()
      .split(RegExp(r'\s+'))
      .where((part) => part.isNotEmpty)
      .toList();
  if (parts.isEmpty) {
    return '-';
  }
  final firstWord = parts.first;
  final lastInitial = parts.length > 1
      ? parts.last.substring(0, 1).toUpperCase()
      : '';
  if (lastInitial.isEmpty) {
    return firstWord;
  }
  return '$firstWord $lastInitial';
}

class ReservationGrid extends StatefulWidget {
  const ReservationGrid({
    super.key,
    required this.selectedDay,
    required this.locations,
    required this.reservations,
    required this.completedByReservation,
    required this.sessionHours,
    this.selectedLocationForCreate,
    required this.selectedStartMinutesForCreate,
    required this.onDayChanged,
    required this.onEmptyCellTap,
    required this.onReservationTap,
    this.canBlock = false,
    this.blockedSelectionId,
    this.onBlockedCellTap,
    this.onReservationMove,
  });

  final DateTime selectedDay;
  final List<String> locations;
  final List<Reservation> reservations;
  final Map<String, Set<String>> completedByReservation;
  final Map<String, dynamic> sessionHours;
  final String? selectedLocationForCreate;
  final Set<int> selectedStartMinutesForCreate;
  final ValueChanged<DateTime> onDayChanged;
  final void Function(String location, int startMinutes) onEmptyCellTap;
  final ValueChanged<Reservation> onReservationTap;
  final bool canBlock;
  final String? blockedSelectionId;
  final ValueChanged<Reservation>? onBlockedCellTap;

  /// Sürükle-bırak ile taşıma (randevu düzenleme yetkisi olanlara verilir).
  final Future<void> Function(
    Reservation reservation,
    String location,
    int startMinutes,
  )?
  onReservationMove;

  static const double _timeColumnWidth = 72;
  static const double _locationColumnWidth = 112;
  static const double _headerHeight = 44;
  static const double _baseRowHeight = 44;

  @override
  State<ReservationGrid> createState() => _ReservationGridState();
}

class _ReservationGridState extends State<ReservationGrid> {
  late final ScrollController _headerHorizontalController;
  late final ScrollController _bodyHorizontalController;
  final ScrollController _bodyVerticalController = ScrollController();
  final GlobalKey _viewportKey = GlobalKey();

  // ── Sürükle-bırak ──────────────────────────────────────────────────────────
  Reservation? _dragging;
  Offset? _dragPointer;
  Timer? _autoScrollTimer;
  int _sessionStartMinutes = 0;
  int _sessionEndMinutes = 24 * 60;

  bool get _canMove => widget.onReservationMove != null;

  void _onDragStarted(Reservation reservation) {
    setState(() => _dragging = reservation);
  }

  void _onDragUpdate(DragUpdateDetails details) {
    _dragPointer = details.globalPosition;
    _autoScrollTimer ??= Timer.periodic(
      const Duration(milliseconds: 16),
      (_) => _autoScrollTick(),
    );
  }

  void _endDrag() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
    _dragPointer = null;
    if (mounted && _dragging != null) setState(() => _dragging = null);
  }

  /// Sürüklerken kenara yaklaşınca takvimi kaydırır.
  void _autoScrollTick() {
    final pointer = _dragPointer;
    final box = _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (pointer == null || box == null || !box.attached) return;
    final local = box.globalToLocal(pointer);
    const edge = 56.0, maxStep = 14.0;
    double step(double position, double start, double end) {
      if (position < start + edge) {
        return -maxStep * ((start + edge - position) / edge).clamp(0.0, 1.0);
      }
      if (position > end - edge) {
        return maxStep * ((position - (end - edge)) / edge).clamp(0.0, 1.0);
      }
      return 0;
    }

    void scroll(ScrollController controller, double delta) {
      if (delta == 0 || !controller.hasClients) return;
      final position = controller.position;
      final target = (position.pixels + delta).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if (target != position.pixels) controller.jumpTo(target);
    }

    scroll(_bodyVerticalController, step(local.dy, 0, box.size.height));
    scroll(
      _bodyHorizontalController,
      step(local.dx, ReservationGrid._timeColumnWidth, box.size.width),
    );
  }

  /// Randevu bu hücreye bırakılabilir mi? (Süre korunur.)
  bool _canDrop(Reservation moving, String location, int startMinutes) {
    final duration = moving.endMinutes - moving.startMinutes;
    final endMinutes = startMinutes + duration;
    if (startMinutes < _sessionStartMinutes ||
        endMinutes > _sessionEndMinutes) {
      return false;
    }
    if (location == moving.location && startMinutes == moving.startMinutes) {
      return false;
    }
    for (final other in widget.reservations) {
      if (other.id == moving.id) continue;
      if (isCancelledReservationStatus(other.status)) continue;
      final overlaps =
          startMinutes < other.endMinutes && endMinutes > other.startMinutes;
      if (!overlaps) continue;
      if (other.location == location) return false;
      final staff = moving.assignedUserId;
      if (!other.isBlocked &&
          staff != null &&
          staff.isNotEmpty &&
          other.assignedUserId == staff) {
        return false;
      }
    }
    return true;
  }

  double _rowScale = 1.0;
  double _scaleAtGestureStart = 1.0;
  double get _rowHeight => ReservationGrid._baseRowHeight * _rowScale;

  void _onScaleStart(ScaleStartDetails d) {
    if (d.pointerCount >= 2) _scaleAtGestureStart = _rowScale;
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    if (d.pointerCount < 2) return;
    setState(() {
      _rowScale = (_scaleAtGestureStart * d.scale).clamp(0.25, 3.0);
    });
  }

  @override
  void initState() {
    super.initState();
    _headerHorizontalController = ScrollController();
    _bodyHorizontalController = ScrollController();
    _bodyHorizontalController.addListener(_syncHeaderScroll);
  }

  @override
  void dispose() {
    _autoScrollTimer?.cancel();
    _bodyVerticalController.dispose();
    _bodyHorizontalController.removeListener(_syncHeaderScroll);
    _bodyHorizontalController.dispose();
    _headerHorizontalController.dispose();
    super.dispose();
  }

  void _syncHeaderScroll() {
    if (!_headerHorizontalController.hasClients) {
      return;
    }
    _headerHorizontalController.jumpTo(_bodyHorizontalController.offset);
  }

  @override
  Widget build(BuildContext context) {
    final sessionConfig = _resolveSessionHours(
      widget.sessionHours,
      widget.selectedDay,
    );
    final slots = buildTimeSlots(
      startMinutes: sessionConfig.startMinutes,
      endMinutes: sessionConfig.endMinutes,
      intervalMinutes: sessionConfig.intervalMinutes,
    );
    _sessionStartMinutes = sessionConfig.startMinutes;
    _sessionEndMinutes = sessionConfig.endMinutes;
    final theme = Theme.of(context);
    final reservationLookup = buildReservationLookup(
      widget.reservations,
      intervalMinutes: sessionConfig.intervalMinutes,
    );
    final borderColor = theme.colorScheme.outlineVariant.withOpacity(0.6);

    return Column(
      children: [
        _buildDateBar(context),
        const SizedBox(height: 12),
        Expanded(
          child: LayoutBuilder(
            builder: (context, _) {
              return Container(
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: borderColor),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    _buildHeaderRow(context, borderColor),
                    Divider(height: 1, thickness: 0.6, color: borderColor),
                    Expanded(
                      key: _viewportKey,
                      child: GestureDetector(
                        onScaleStart: _onScaleStart,
                        onScaleUpdate: _onScaleUpdate,
                        child: SingleChildScrollView(
                          controller: _bodyVerticalController,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildTimeColumn(context, slots, borderColor),
                              Expanded(
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  controller: _bodyHorizontalController,
                                  child: SizedBox(
                                    width:
                                        widget.locations.length *
                                        ReservationGrid._locationColumnWidth,
                                    child: Column(
                                      children: slots
                                          .map(
                                            (slot) => _buildLocationRow(
                                              context,
                                              slot,
                                              reservationLookup,
                                              sessionConfig.intervalMinutes,
                                              borderColor,
                                            ),
                                          )
                                          .toList(),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildDateBar(BuildContext context) =>
      DayNavigation(day: widget.selectedDay, onChanged: widget.onDayChanged);

  Widget _buildHeaderRow(BuildContext context, Color borderColor) {
    final theme = Theme.of(context);
    return SizedBox(
      height: ReservationGrid._headerHeight,
      child: Row(
        children: [
          Container(
            width: ReservationGrid._timeColumnWidth,
            height: ReservationGrid._headerHeight,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceVariant,
              border: Border(right: BorderSide(color: borderColor, width: 0.6)),
            ),
            child: Text(
              'Saat',
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              controller: _headerHorizontalController,
              physics: const NeverScrollableScrollPhysics(),
              child: SizedBox(
                width:
                    widget.locations.length *
                    ReservationGrid._locationColumnWidth,
                child: Row(
                  children: widget.locations
                      .map(
                        (location) => Container(
                          width: ReservationGrid._locationColumnWidth,
                          height: ReservationGrid._headerHeight,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: theme.colorScheme.surfaceVariant,
                            border: Border(
                              right: BorderSide(color: borderColor, width: 0.6),
                            ),
                          ),
                          child: Text(
                            location,
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTimeColumn(
    BuildContext context,
    List<TimeSlot> slots,
    Color borderColor,
  ) {
    final theme = Theme.of(context);
    return Column(
      children: slots
          .map(
            (slot) => Container(
              width: ReservationGrid._timeColumnWidth,
              height: _rowHeight,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                border: Border(
                  right: BorderSide(color: borderColor, width: 0.6),
                  bottom: BorderSide(color: borderColor, width: 0.6),
                ),
              ),
              child: Text(
                formatTimeLabel(slot.time),
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          )
          .toList(),
    );
  }

  Widget _buildLocationRow(
    BuildContext context,
    TimeSlot slot,
    Map<String, Reservation> reservationLookup,
    int intervalMinutes,
    Color borderColor,
  ) {
    return SizedBox(
      height: _rowHeight,
      child: Row(
        children: widget.locations.map((location) {
          final reservation =
              reservationLookup[_reservationKey(location, slot.startMinutes)];
          final step = intervalMinutes > 0
              ? intervalMinutes
              : _slotDurationMinutes;
          final prevSlotStart = slot.startMinutes - step;
          final prevReservation =
              reservationLookup[_reservationKey(location, prevSlotStart)];
          final nextSlotStart = slot.startMinutes + step;
          final nextReservation =
              reservationLookup[_reservationKey(location, nextSlotStart)];
          final sameAsPrev =
              reservation != null &&
              prevReservation != null &&
              _isSameReservationOwner(prevReservation, reservation);
          final sameAsNext =
              reservation != null &&
              nextReservation != null &&
              _isSameReservationOwner(nextReservation, reservation);
          final isStart = reservation != null && !sameAsPrev;
          final isEnd = reservation != null && !sameAsNext;
          final isSelectedEmptyCell =
              reservation == null &&
              widget.selectedLocationForCreate == location &&
              widget.selectedStartMinutesForCreate.contains(slot.startMinutes);
          // For isStart reserved cells, count how many consecutive slots this
          // reservation spans so we can center the label over the full height.
          int spanCount = 1;
          if (isStart && !reservation.isBlocked) {
            var checkMinutes = nextSlotStart;
            while (true) {
              final nextRes =
                  reservationLookup[_reservationKey(location, checkMinutes)];
              if (nextRes == null ||
                  !_isSameReservationOwner(nextRes, reservation)) {
                break;
              }
              spanCount++;
              checkMinutes += step;
            }
          }
          return _buildReservationCell(
            context: context,
            location: location,
            slotStartMinutes: slot.startMinutes,
            reservation: reservation,
            isStart: isStart,
            isEnd: isEnd,
            isSelectedEmptyCell: isSelectedEmptyCell,
            spanCount: spanCount,
            borderColor: borderColor,
            completedByReservation: widget.completedByReservation,
          );
        }).toList(),
      ),
    );
  }

  Widget _buildReservationCell({
    required BuildContext context,
    required String location,
    required int slotStartMinutes,
    required Reservation? reservation,
    required bool isStart,
    required bool isEnd,
    required bool isSelectedEmptyCell,
    required int spanCount,
    required Color borderColor,
    required Map<String, Set<String>> completedByReservation,
  }) {
    final theme = Theme.of(context);
    final isBlocked = reservation?.isBlocked ?? false;
    final isReserved = reservation != null && !isBlocked;
    final isBlockedSelected =
        isBlocked && reservation?.id == widget.blockedSelectionId;
    final baseCellColor =
        Color.lerp(
          theme.colorScheme.surface,
          theme.colorScheme.surfaceVariant,
          0.12,
        ) ??
        theme.colorScheme.surface;
    final reservationColor =
        reservation?.assignedUserColor ?? theme.colorScheme.surfaceVariant;
    final isCompleted =
        isReserved &&
        _isReservationCompleted(reservation, completedByReservation);
    final selectedEmptyCellColor = Color.alphaBlend(
      theme.colorScheme.primary.withValues(alpha: 0.2),
      baseCellColor,
    );

    // Reserved middle/end rows are transparent so the isStart OverflowBox
    // card (which overflows downward) shows through them.
    final Color effectiveCellColor;
    if (isReserved && !isStart) {
      effectiveCellColor = Colors.transparent;
    } else if (reservation == null) {
      effectiveCellColor = isSelectedEmptyCell
          ? selectedEmptyCellColor
          : baseCellColor;
    } else if (isBlocked) {
      effectiveCellColor = isBlockedSelected
          ? theme.colorScheme.errorContainer.withValues(alpha: 0.35)
          : theme.colorScheme.surfaceContainerHighest;
    } else {
      effectiveCellColor = baseCellColor;
    }

    final labelColor = reservation?.assignedUserColor != null
        ? _resolveForegroundColor(reservationColor, theme.colorScheme.onSurface)
        : theme.colorScheme.onSurface;
    final displayName = !isReserved
        ? ''
        : (reservation.customerName.isNotEmpty
              ? reservation.customerName
              : reservation.customerShortName);

    final showShadow = isReserved && isStart;
    final bottomBorderColor = isReserved && !isEnd
        ? Colors.transparent
        : borderColor;

    // Empty/blocked cells keep their padding; reserved cells handle padding
    // internally inside the OverflowBox card.
    final EdgeInsets cellPadding = (isReserved)
        ? EdgeInsets.zero
        : const EdgeInsets.symmetric(horizontal: 3, vertical: 1);

    final cell = SizedBox(
      width: ReservationGrid._locationColumnWidth,
      height: _rowHeight,
      child: Material(
        color: effectiveCellColor,
        child: InkWell(
          onTap: reservation == null
              ? () => widget.onEmptyCellTap(location, slotStartMinutes)
              : isBlocked
              ? (widget.canBlock && widget.onBlockedCellTap != null
                    ? () => widget.onBlockedCellTap!(reservation)
                    : null)
              : () => widget.onReservationTap(reservation),
          child: Container(
            padding: cellPadding,
            decoration: BoxDecoration(
              border: Border(
                right: BorderSide(color: borderColor, width: 0.6),
                bottom: BorderSide(color: bottomBorderColor, width: 0.6),
              ),
            ),
            child: reservation == null
                ? (isSelectedEmptyCell
                      ? Center(
                          child: Icon(
                            Icons.check_circle,
                            size: 18,
                            color: theme.colorScheme.primary,
                          ),
                        )
                      : const SizedBox.shrink())
                : isBlocked
                ? (isStart
                      ? Center(
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.lock_outline_rounded,
                                size: 12,
                                color: isBlockedSelected
                                    ? theme.colorScheme.error
                                    : theme.colorScheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'Kapalı',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: isBlockedSelected
                                      ? theme.colorScheme.error
                                      : theme.colorScheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        )
                      : const SizedBox.shrink())
                // ── Reserved cell ────────────────────────────────────────
                // isStart: draw a card via OverflowBox that spans the full
                // merged height so content is vertically centered across
                // all merged rows.  Non-isStart rows are transparent and
                // show the overflow from the isStart card.
                : isStart
                ? OverflowBox(
                    maxHeight: spanCount * _rowHeight,
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      height: spanCount * _rowHeight,
                      child: Padding(
                        padding: const EdgeInsets.all(3),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: isCompleted
                                ? reservationColor.withValues(alpha: 0.4)
                                : reservationColor,
                            borderRadius: BorderRadius.circular(8),
                            boxShadow: showShadow
                                ? [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: 0.08,
                                      ),
                                      blurRadius: 6,
                                      offset: const Offset(0, 2),
                                    ),
                                  ]
                                : const [],
                          ),
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      fontWeight: isCompleted
                                          ? FontWeight.w500
                                          : FontWeight.w700,
                                      color: isCompleted
                                          ? labelColor.withValues(alpha: 0.6)
                                          : labelColor,
                                      decoration: isCompleted
                                          ? TextDecoration.lineThrough
                                          : TextDecoration.none,
                                    ),
                                  ),
                                  if (reservation.assignedUserName != null &&
                                      reservation.assignedUserName!.isNotEmpty)
                                    Text(
                                      reservation.assignedUserName!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            fontSize: 9,
                                            fontWeight: FontWeight.w400,
                                            color:
                                                (isCompleted
                                                        ? labelColor.withValues(
                                                            alpha: 0.6,
                                                          )
                                                        : labelColor)
                                                    .withValues(alpha: 0.75),
                                          ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ),
      ),
    );
    if (!_canMove) return cell;

    // Taşınan randevunun kartı soluk görünür.
    final dimmed = isReserved && isStart && _dragging?.id == reservation.id
        ? Opacity(opacity: 0.35, child: cell)
        : cell;
    final draggable = isReserved && !isCompleted
        ? LongPressDraggable<_GridDrag>(
            // Kartın tutulduğu satır: bırakınca kartın üst kenarı buna göre bulunur.
            data: _GridDrag(
              reservation,
              slotStartMinutes - reservation.startMinutes,
            ),
            delay: const Duration(milliseconds: 350),
            hapticFeedbackOnStart: true,
            onDragStarted: () => _onDragStarted(reservation),
            onDragUpdate: _onDragUpdate,
            onDragEnd: (_) => _endDrag(),
            onDraggableCanceled: (_, _) => _endDrag(),
            feedback: _DragFeedback(
              reservation: reservation,
              color: reservationColor,
              labelColor: labelColor,
              width: ReservationGrid._locationColumnWidth - 6,
              height:
                  (reservation.endMinutes - reservation.startMinutes) /
                  (_slotStepMinutes()) *
                  _rowHeight,
            ),
            child: dimmed,
          )
        : dimmed;

    return DragTarget<_GridDrag>(
      onWillAcceptWithDetails: (_) => true,
      onAcceptWithDetails: (details) {
        _endDrag();
        final drag = details.data;
        final start = slotStartMinutes - drag.grabOffsetMinutes;
        if (_canDrop(drag.reservation, location, start)) {
          widget.onReservationMove!(drag.reservation, location, start);
        }
      },
      builder: (context, candidates, _) {
        final drag = candidates.isEmpty ? null : candidates.first;
        if (drag == null) return draggable;
        final start = slotStartMinutes - drag.grabOffsetMinutes;
        final ok = _canDrop(drag.reservation, location, start);
        final color = ok ? Colors.green : theme.colorScheme.error;
        return Stack(
          children: [
            draggable,
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.22),
                    border: Border.all(color: color, width: 2),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    _formatMinutes(start),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: color,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  int _slotStepMinutes() {
    final interval = _resolveSessionHours(
      widget.sessionHours,
      widget.selectedDay,
    ).intervalMinutes;
    return interval > 0 ? interval : _slotDurationMinutes;
  }
}

/// Sürüklenen randevu ve kartın tutulduğu yerin başlangıca uzaklığı (dakika).
class _GridDrag {
  const _GridDrag(this.reservation, this.grabOffsetMinutes);

  final Reservation reservation;
  final int grabOffsetMinutes;
}

/// Sürüklenen randevunun parmağı takip eden kartı.
class _DragFeedback extends StatelessWidget {
  const _DragFeedback({
    required this.reservation,
    required this.color,
    required this.labelColor,
    required this.width,
    required this.height,
  });

  final Reservation reservation;
  final Color color;
  final Color labelColor;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final name = reservation.customerName.isNotEmpty
        ? reservation.customerName
        : reservation.customerShortName;
    return Material(
      elevation: 8,
      color: color,
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: width,
        height: height.clamp(28.0, 400.0),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: labelColor,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Map<String, Set<String>> _extractCompletedOperationKeys(
  List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
  Set<String> reservationIds,
) {
  final result = <String, Set<String>>{};
  for (final doc in docs) {
    final data = doc.data();
    final reservationId = (data['reservationId'] ?? '').toString().trim();
    if (reservationId.isEmpty || !reservationIds.contains(reservationId)) {
      continue;
    }
    final operationId = (data['operationId'] ?? '').toString().trim();
    final operationName = (data['operationName'] ?? '').toString().trim();
    final keys = result.putIfAbsent(reservationId, () => <String>{});
    if (operationId.isNotEmpty) {
      keys.add('id:$operationId');
    }
    if (operationName.isNotEmpty) {
      keys.add('name:$operationName');
    }
  }
  return result;
}

bool _isOperationCompleted(
  _ReservationOperation operation,
  Set<String> completedKeys,
) {
  if (operation.operationId.isNotEmpty &&
      completedKeys.contains('id:${operation.operationId}')) {
    return true;
  }
  if (operation.operationName.isNotEmpty &&
      completedKeys.contains('name:${operation.operationName}')) {
    return true;
  }
  return false;
}

bool _isReservationCompleted(
  Reservation reservation,
  Map<String, Set<String>> completedByReservation,
) {
  if (reservation.operations.isEmpty) {
    return false;
  }
  final completedKeys = completedByReservation[reservation.id];
  if (completedKeys == null || completedKeys.isEmpty) {
    return false;
  }
  for (final operation in reservation.operations) {
    if (!_isOperationCompleted(operation, completedKeys)) {
      return false;
    }
  }
  return true;
}

// ─── Notification Bell ────────────────────────────────────────────────────────

class _NotificationBell extends StatefulWidget {
  const _NotificationBell({required this.userId});

  final String userId;

  @override
  State<_NotificationBell> createState() => _NotificationBellState();
}

class _NotificationBellState extends State<_NotificationBell> {
  late final NotificationService _service;
  Stream<List<AppNotification>> _unreadStream = const Stream.empty();

  @override
  void initState() {
    super.initState();
    _service = NotificationService();
    _unreadStream = widget.userId.isNotEmpty
        ? _service.streamUnread(widget.userId)
        : const Stream.empty();
  }

  @override
  void didUpdateWidget(_NotificationBell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId) {
      setState(() {
        _unreadStream = widget.userId.isNotEmpty
            ? _service.streamUnread(widget.userId)
            : const Stream.empty();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.userId.isEmpty) {
      return const SizedBox.shrink();
    }
    return StreamBuilder<List<AppNotification>>(
      stream: _unreadStream,
      builder: (context, snapshot) {
        final unreadCount = snapshot.data?.length ?? 0;
        return IconButton(
          tooltip: 'Bildirimler',
          icon: Badge(
            isLabelVisible: unreadCount > 0,
            label: Text(
              unreadCount > 9 ? '9+' : '$unreadCount',
              style: const TextStyle(fontSize: 10),
            ),
            child: const Icon(Icons.notifications_outlined),
          ),
          onPressed: () => _showNotificationSheet(context),
        );
      },
    );
  }

  void _showNotificationSheet(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 40),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: _NotificationSheet(userId: widget.userId, service: _service),
      ),
    );
  }
}

class _NotificationSheet extends StatefulWidget {
  const _NotificationSheet({required this.userId, required this.service});

  final String userId;
  final NotificationService service;

  @override
  State<_NotificationSheet> createState() => _NotificationSheetState();
}

class _NotificationSheetState extends State<_NotificationSheet> {
  late final Stream<List<AppNotification>> _allStream;

  @override
  void initState() {
    super.initState();
    _allStream = widget.service.streamAll(widget.userId);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final maxHeight = MediaQuery.of(context).size.height * 0.75;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
            child: Row(
              children: [
                Text(
                  'Bildirimler',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () {
                    widget.service.markAllRead(widget.userId).ignore();
                  },
                  child: const Text('Tümünü okundu yap'),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: 'Kapat',
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Flexible(
            child: StreamBuilder<List<AppNotification>>(
              stream: _allStream,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.all(32),
                      child: CircularProgressIndicator(),
                    ),
                  );
                }
                final notifications = snapshot.data ?? [];
                if (notifications.isEmpty) {
                  return const AppEmptyState(
                    icon: Icons.notifications_none_outlined,
                    title: 'Henüz bildirim yok',
                    message:
                        'Yeni online randevular ve size atanan randevular burada görünür.',
                    compact: true,
                  );
                }
                return ListView.separated(
                  padding: const EdgeInsets.only(bottom: 16),
                  shrinkWrap: true,
                  itemCount: notifications.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final notif = notifications[index];
                    final danisanId =
                        (notif.veri?['danisanId'] as String? ?? '').trim();
                    final kurumkodu =
                        (notif.veri?['kurumkodu'] as String? ?? '').trim();
                    VoidCallback? onNav;
                    if (notif.tip == 'yeni_kurum' && kurumkodu.isNotEmpty) {
                      onNav = () {
                        Navigator.of(context).pop();
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) =>
                                KurumlarPage(initialKurumkodu: kurumkodu),
                          ),
                        );
                      };
                    } else if (notif.tip == 'whatsapp' &&
                        kurumkodu.isNotEmpty) {
                      onNav = () {
                        Navigator.of(context).pop();
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => WhatsAppMesajlariPage(
                              orgId: kurumkodu,
                              canToggleAi: isManagerUser(
                                Get.find<UserController>().data,
                              ),
                              aiAvailable: Membership.of(Get.find<InstitutionController>().data).aiActive,
                              openCustomer: (context, customerId) =>
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          DanisanProfil(id: customerId),
                                    ),
                                  ),
                            ),
                          ),
                        );
                      };
                    } else if (danisanId.isNotEmpty) {
                      onNav = () {
                        Navigator.of(context).pop();
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => DanisanProfil(id: danisanId),
                          ),
                        );
                      };
                    }
                    return _NotificationItem(
                      notification: notif,
                      onTap: () {
                        if (!notif.okundu) {
                          widget.service
                              .markRead(widget.userId, notif.id)
                              .ignore();
                        }
                      },
                      onNavigate: onNav,
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _NotificationItem extends StatelessWidget {
  const _NotificationItem({
    required this.notification,
    required this.onTap,
    required this.onNavigate,
  });

  final AppNotification notification;
  final VoidCallback onTap;

  /// Bildirime tıklanınca dialog kapatılıp ilgili sayfaya gidilir.
  final VoidCallback? onNavigate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final timeStr = _formatNotifTime(notification.tarih);
    return ListTile(
      onTap: () {
        onTap();
        onNavigate?.call();
      },
      tileColor: notification.okundu
          ? null
          : theme.colorScheme.primary.withValues(alpha: 0.06),
      leading: CircleAvatar(
        radius: 20,
        backgroundColor: theme.colorScheme.surfaceContainerHighest,
        child: Icon(
          _iconForTip(notification.tip),
          size: 18,
          color: theme.colorScheme.primary,
        ),
      ),
      title: Text(
        notification.baslik,
        style: theme.textTheme.bodyMedium?.copyWith(
          fontWeight: notification.okundu ? FontWeight.w400 : FontWeight.w700,
        ),
      ),
      subtitle: Text(
        notification.mesaj,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall,
      ),
      trailing: onNavigate != null
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  timeStr,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ],
            )
          : Text(
              timeStr,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
    );
  }

  IconData _iconForTip(String tip) {
    switch (tip) {
      case 'rezervasyon':
        return Icons.calendar_today_outlined;
      case 'atama':
        return Icons.assignment_ind_outlined;
      case 'yeni_kurum':
        return Icons.business_outlined;
      case 'whatsapp':
        return Icons.chat_outlined;
      default:
        return Icons.notifications_outlined;
    }
  }

  String _formatNotifTime(DateTime date) {
    final now = DateTime.now();
    final diff = now.difference(date);
    if (diff.inMinutes < 1) {
      return 'Şimdi';
    }
    if (diff.inHours < 1) {
      return '${diff.inMinutes}d önce';
    }
    if (diff.inDays < 1) {
      return '${diff.inHours}s önce';
    }
    if (diff.inDays < 7) {
      return '${diff.inDays}g önce';
    }
    return '${date.day}.${date.month.toString().padLeft(2, '0')}.${date.year}';
  }
}

