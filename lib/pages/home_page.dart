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
import '../utils/membership.dart';
import '../widgets/adaptive_navigation.dart';
import '../widgets/setup_progress_banner.dart';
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

  /// Organization whose unfinished setup is shown as a reminder banner.
  String? _setupBannerOrg;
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
    // stays in the menu and a progress banner reminds instead.
    if (prefs.getBool(prefKey) != true) {
      if (!mounted) return;
      await _openSetup(kurumkodu);
    }
    final hiddenUntil = prefs.getInt(_bannerHiddenKey(kurumkodu)) ?? 0;
    if (mounted && DateTime.now().millisecondsSinceEpoch >= hiddenUntil) {
      setState(() => _setupBannerOrg = kurumkodu);
    }
  }

  static String _bannerHiddenKey(String org) =>
      'setup_banner_hidden_until_v1_$org';

  Future<void> _openSetup(String kurumkodu) async {
    await Navigator.of(context).pushNamed('/kurulum');
    await institutionController.getInstitutionInfo(
      kurumkodu,
      setAsOriginal: true,
    );
  }

  /// Hidden for three days, then the reminder comes back.
  Future<void> _hideSetupBanner(String kurumkodu) async {
    setState(() => _setupBannerOrg = null);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(
        _bannerHiddenKey(kurumkodu),
        DateTime.now().add(const Duration(days: 3)).millisecondsSinceEpoch,
      );
    } catch (_) {}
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
      final userDocId = await StaffSessionService.refresh();
      final userDoc = await FirebaseFirestore.instance
          .collection('kullanicilar')
          .doc(userDocId)
          .get();
      final userData = userDoc.data();
      if (userData == null) {
        return false;
      }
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

  /// In the last week before the plan ends, each manager sees a reminder
  /// once a day.
  Future<void> _maybeShowExpiryWarning(String kurumkodu) async {
    if (!mounted ||
        userController.isImpersonating ||
        !isManagerUser(userController.data)) {
      return;
    }
    final membership = Membership.of(institutionController.data);
    final daysLeft = membership.daysLeft(DateTime.now());
    if (daysLeft == null || daysLeft > 7) return;

    final userId = (userController.data['uid'] ?? '').toString();
    if (userId.isEmpty) return;
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final today = '${now.year}-${two(now.month)}-${two(now.day)}';
    final shown = institutionController.data['uyariSonGosterim'];
    if (shown is Map && shown[userId] == today) return;
    try {
      await FirebaseFirestore.instance
          .collection('kurumlar')
          .doc(kurumkodu)
          .update({'uyariSonGosterim.$userId': today});
    } catch (_) {}

    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => _ExpiryReminderDialog(
        endText: membership.endText,
        daysLeft: daysLeft,
      ),
    );
  }

  bool get _isPlatformAdmin =>
      userController.data['ustyonetici']?.toString().toLowerCase() == 'admin';

  void _showExpiredDialog(Membership membership) {
    showDialog<void>(
      context: context,
      builder: (ctx) => _ExpiredDialog(
        graceEndText: membership.graceEndText,
        canRenew: _canRenew,
      ),
    );
  }

  bool get _canRenew =>
      !userController.isImpersonating && isManagerUser(userController.data);

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (userController.isLoading.value) {
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      }
      final membership = Membership.of(institutionController.data);
      if (membership.locked && !_isPlatformAdmin) {
        return _MembershipLockedPage(
          endText: membership.endText,
          canRenew: _canRenew,
        );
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
            if (membership.expired)
              _ExpiredBanner(onTap: () => _showExpiredDialog(membership)),
            if (_setupBannerOrg != null &&
                !userController.isImpersonating &&
                institutionController.currentInstitutionId == _setupBannerOrg &&
                institutionController.data['onboarding']?['completed'] != true)
              SetupProgressBanner(
                onboarding: institutionController.data['onboarding'],
                onContinue: () => _openSetup(_setupBannerOrg!),
                onHide: () => _hideSetupBanner(_setupBannerOrg!),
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

class _ExpiryReminderDialog extends StatelessWidget {
  const _ExpiryReminderDialog({required this.endText, required this.daysLeft});

  final String endText;
  final int daysLeft;

  @override
  Widget build(BuildContext context) {
    final when = daysLeft <= 0 ? 'bugün' : '$daysLeft gün sonra ($endText)';
    return AlertDialog(
      icon: Icon(
        Icons.warning_amber_rounded,
        color: context.status.warning,
        size: 36,
      ),
      title: const Text('Üyelik süresi doluyor', textAlign: TextAlign.center),
      content: Text(
        'Üyeliğiniz $when sona erecek.\n\n'
        'Süre dolduğunda online randevu, destek ve AI özellikleri kapanır. '
        'Kesintisiz kullanım için üyeliğinizi yenileyin.',
        textAlign: TextAlign.center,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Daha sonra'),
        ),
        FilledButton(
          onPressed: () {
            Navigator.of(context)
              ..pop()
              ..pushNamed('/hesabim');
          },
          child: const Text('Üyeliği yenile'),
        ),
      ],
    );
  }
}

/// Red strip shown at the top while the plan is expired (grace period).
class _ExpiredBanner extends StatelessWidget {
  const _ExpiredBanner({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.error,
      child: InkWell(
        onTap: onTap,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Icon(Icons.error_rounded, color: colors.onError, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Üyelik süreniz doldu. Ayrıntılar için dokunun.',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.onError,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Icon(Icons.chevron_right, color: colors.onError),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ExpiredDialog extends StatelessWidget {
  const _ExpiredDialog({required this.graceEndText, required this.canRenew});

  final String graceEndText;
  final bool canRenew;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      icon: Icon(
        Icons.error_rounded,
        color: Theme.of(context).colorScheme.error,
        size: 40,
      ),
      title: const Text('Üyelik süreniz dolmuştur', textAlign: TextAlign.center),
      content: Text(
        'Üyelik süreniz dolmuştur. Üyeliğinizi yenileyiniz veya bilgilerinizi '
        'yedekleyiniz. Uygulama $graceEndText tarihinde kullanım dışı kalacaktır.',
        textAlign: TextAlign.center,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Kapat'),
        ),
        if (canRenew)
          FilledButton(
            onPressed: () {
              Navigator.of(context)
                ..pop()
                ..pushNamed('/hesabim');
            },
            child: const Text('Üyeliği yenile'),
          ),
      ],
    );
  }
}

/// Shown instead of the app once the grace period is over.
class _MembershipLockedPage extends StatelessWidget {
  const _MembershipLockedPage({required this.endText, required this.canRenew});

  final String endText;
  final bool canRenew;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.lock_outline, size: 56, color: colors.error),
                  const SizedBox(height: 16),
                  Text(
                    'Uygulama kullanım dışı',
                    style: Theme.of(context).textTheme.headlineSmall,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Üyeliğiniz $endText tarihinde sona erdi ve ek kullanım süresi '
                    'doldu. Uygulamayı yeniden kullanmak için üyeliğinizi yenileyin.'
                    '${canRenew ? '' : ' Lütfen kurum yöneticinizle iletişime geçin.'}',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  if (canRenew)
                    FilledButton.icon(
                      onPressed: () =>
                          Navigator.of(context).pushNamed('/hesabim'),
                      icon: const Icon(Icons.workspace_premium_outlined),
                      label: const Text('Üyeliği yenile'),
                    ),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: () async {
                      await FirebaseAuth.instance.signOut();
                      Get.offAllNamed('/login');
                    },
                    icon: const Icon(Icons.logout),
                    label: const Text('Çıkış yap'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
