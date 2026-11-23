import 'package:flutter/foundation.dart';
import '../services/staff_session_service.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:kurum_takip/pages/ara.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../controllers/user_controller.dart';
import '../controllers/institution_controller.dart';
import '../utils/permission_utils.dart';
import '../utils/account_status_utils.dart';
import '../widgets/adaptive_navigation.dart';
import 'detayli_ara.dart';
import 'raporlar/raporlar_page.dart';
import 'package:kurum_takip/core/theme/app_tokens.dart';

class HomePage extends StatefulWidget {
  @override
  _HomePageState createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final dynamic _launchArgs = Get.arguments;
  final UserController userController = Get.find<UserController>();
  final InstitutionController institutionController =
      Get.find<InstitutionController>();

  int _selectedIndex = 0;
  late final List<Widget> _screens = [
    Ara(),
    const DetayliAra(),
    const RaporlarPage(),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _fetchData();
      }
    });
  }

  Future<void> _fetchData() async {
    final args = _resolveLaunchArguments();
    String? userDocId = args?['userDocId'] as String?;
    String? userKurum = args?['userKurum'] as String?;

    if (userDocId == null || userKurum == null) {
      final restored = await _recoverSessionFromAuth();
      if (!restored) {
        userController.isLoading(false);
        if (mounted) {
          Get.offAllNamed('/login');
        }
      }
      return;
    }

    await userController.getUserInfo(userDocId);
    await institutionController.getInstitutionInfo(
      userKurum,
      setAsOriginal: true,
    );
    await _maybeShowSetupDialog(userKurum);
    await _maybeShowExpiryWarning(userKurum);
    await _maybeOpenAccountFromLink();
  }

  static bool _accountLinkHandled = false;

  /// Web only: the payment callback and the mobile "continue on web" link land
  /// on `/?hesap=...`; open the account page once per page load.
  Future<void> _maybeOpenAccountFromLink() async {
    if (!kIsWeb || _accountLinkHandled || !mounted) return;
    final params = Uri.base.queryParameters;
    if (!params.containsKey('hesap')) return;
    _accountLinkHandled = true;
    if (userController.isImpersonating || !isManagerUser(userController.data)) {
      return;
    }
    await Navigator.of(
      context,
    ).pushNamed('/hesabim', arguments: {'odeme': params['durum']});
  }

  Future<void> _maybeShowSetupDialog(String kurumkodu) async {
    if (!mounted ||
        userController.isImpersonating ||
        !isManagerUser(userController.data))
      return;
    final prefs = await SharedPreferences.getInstance();
    final prefKey = 'setup_wizard_dismissed_v1_$kurumkodu';
    if (prefs.getBool(prefKey) == true) return;

    try {
      final doc = await FirebaseFirestore.instance
          .collection('kurumlar')
          .doc(kurumkodu)
          .get();
      if (doc.data()?['onboarding']?['completed'] == true) return;
    } catch (_) {
      return;
    }

    // First setup: open the wizard directly. After "Daha sonra devam et" it
    // stays in the menu instead of opening on every login.
    if (!mounted) return;
    await Navigator.of(context).pushNamed('/kurulum');
    await institutionController.getInstitutionInfo(
      kurumkodu,
      setAsOriginal: true,
    );
  }

  Map<String, dynamic>? _resolveLaunchArguments() {
    if (_launchArgs is Map<String, dynamic>) {
      return Map<String, dynamic>.from(_launchArgs as Map);
    }
    final modalArgs = ModalRoute.of(context)?.settings.arguments;
    if (modalArgs is Map<String, dynamic>) {
      return Map<String, dynamic>.from(modalArgs);
    }
    return null;
  }

  Future<bool> _recoverSessionFromAuth() async {
    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser == null) {
      return false;
    }
    try {
      await StaffSessionService.refresh();
      final query = await FirebaseFirestore.instance
          .collection('kullanicilar')
          .where('email', isEqualTo: currentUser.email)
          .limit(1)
          .get();
      if (query.docs.isEmpty) {
        return false;
      }
      final userDoc = query.docs.first;
      final userData = userDoc.data();
      if (!isActiveStaffAccount(userData)) {
        await FirebaseAuth.instance.signOut();
        return false;
      }
      final institutionId = (userData['kurumkodu'] ?? '').toString();
      if (institutionId.isEmpty) {
        return false;
      }
      await userController.getUserInfo(userDoc.id);
      await institutionController.getInstitutionInfo(
        institutionId,
        setAsOriginal: true,
      );
      await _maybeShowSetupDialog(institutionId);
      await _maybeShowExpiryWarning(institutionId);
      await _maybeOpenAccountFromLink();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _maybeShowExpiryWarning(String kurumkodu) async {
    if (!mounted) return;

    // Sadece yöneticilere göster
    if (!isManagerUser(userController.data)) return;

    // Kurumun güncel Firestore verisini oku (uyarı alanları için)
    late Map<String, dynamic> kurumData;
    try {
      final doc = await FirebaseFirestore.instance
          .collection('kurumlar')
          .doc(kurumkodu)
          .get();
      if (!doc.exists) return;
      kurumData = doc.data()!;
    } catch (_) {
      return;
    }

    // bitisTarihi'ni parse et (DD.MM.YYYY)
    final bitisTarihiStr = (kurumData['bitisTarihi'] ?? '').toString().trim();
    if (bitisTarihiStr.isEmpty) return;

    DateTime bitisTarihi;
    try {
      final parts = bitisTarihiStr.split('.');
      if (parts.length != 3) return;
      bitisTarihi = DateTime(
        int.parse(parts[2]),
        int.parse(parts[1]),
        int.parse(parts[0]),
      );
    } catch (_) {
      return;
    }

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final daysUntilExpiry = bitisTarihi.difference(today).inDays;

    // Sadece 7 gün veya daha az kaldıysa göster
    if (daysUntilExpiry > 7) return;

    // "Bir daha gösterme" tıklandı mı? (bitisTarihi değişmediyse geçerli)
    final uyariGizlendi = (kurumData['uyariGizlendi'] as bool?) ?? false;
    final uyariGizlendiTarih = (kurumData['uyariGizlendiTarih'] ?? '')
        .toString()
        .trim();
    if (uyariGizlendi && uyariGizlendiTarih == bitisTarihiStr) return;

    // Bugün zaten bir yöneticiye gösterildi mi?
    final todayStr =
        '${today.year.toString().padLeft(4, '0')}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
    final sonGosterimGunu = (kurumData['uyariSonGosterimGunu'] ?? '')
        .toString()
        .trim();
    if (sonGosterimGunu == todayStr) return;

    // Bugün gösterildi olarak işaretle (diğer yöneticileri engelle)
    try {
      await FirebaseFirestore.instance
          .collection('kurumlar')
          .doc(kurumkodu)
          .update({'uyariSonGosterimGunu': todayStr});
    } catch (_) {}

    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => _ExpiryWarningDialog(
        bitisTarihiStr: bitisTarihiStr,
        kurumkodu: kurumkodu,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (userController.isLoading.value) {
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      }
      final screens = _buildScreens();
      final safeIndex = _selectedIndex.clamp(0, screens.length - 1).toInt();
      return AdaptiveNavigation(
        selectedIndex: safeIndex,
        onSelected: (index) => setState(() => _selectedIndex = index),
        child: Column(
          children: [
            if (userController.isImpersonating)
              Material(
                color: Theme.of(context).colorScheme.secondaryContainer,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.manage_accounts_outlined, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            "Temsil modu • ${institutionController.data['kisaad'] ?? ''}",
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            Expanded(
              child: IndexedStack(index: safeIndex, children: screens),
            ),
          ],
        ),
      );
    });
  }

  List<Widget> _buildScreens() {
    final screens = _screens;

    _ensureSelectedIndexValid(screens.length);
    return screens;
  }

  void _ensureSelectedIndexValid(int length) {
    if (length <= 0) {
      return;
    }
    if (_selectedIndex >= length) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        setState(() {
          _selectedIndex = length - 1;
        });
      });
    }
  }
}

class _ExpiryWarningDialog extends StatelessWidget {
  const _ExpiryWarningDialog({
    required this.bitisTarihiStr,
    required this.kurumkodu,
  });

  final String bitisTarihiStr;
  final String kurumkodu;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      icon: Icon(
        Icons.warning_amber_rounded,
        color: context.status.warning,
        size: 36,
      ),
      title: const Text('Sözleşme Süresi Uyarısı', textAlign: TextAlign.center),
      content: Text(
        'Sözleşmeniz $bitisTarihiStr tarihinde dolmaktadır.\n\n'
        'Uzatmak için müşteri temsilcinizle iletişime geçiniz.',
        textAlign: TextAlign.center,
      ),
      actions: [
        TextButton(
          onPressed: () async {
            try {
              await FirebaseFirestore.instance
                  .collection('kurumlar')
                  .doc(kurumkodu)
                  .update({
                    'uyariGizlendi': true,
                    'uyariGizlendiTarih': bitisTarihiStr,
                  });
            } catch (_) {}
            if (context.mounted) Navigator.of(context).pop();
          },
          child: const Text('Bir daha gösterme'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Tamam'),
        ),
      ],
    );
  }
}
