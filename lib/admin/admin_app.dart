import '../pages/support/support_page.dart';
import '../pages/onboarding/org_setup_wizard.dart';
import '../pages/account/hesabim_page.dart';
import '../pages/settings/mesajlar_page.dart';
import '../pages/settings/kanallar_page.dart';
import '../utils/permission_utils.dart';
import '../services/staff_session_service.dart';
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:get/get.dart';
import 'package:kurum_takip/core/app_bootstrap.dart';

import '../controllers/institution_controller.dart';
import '../controllers/user_controller.dart';
import '../controllers/theme_controller.dart';
import '../pages/Login_Screen/Login_Screen.dart';
import '../pages/ara.dart';
import '../pages/detayli_ara.dart';
import '../pages/home_page.dart';
import '../pages/kullanici_ekle.dart';
import '../pages/kullanici_profil.dart';
import '../pages/kullanicilar.dart';
import '../pages/kurumlar.dart';
import '../utils/account_status_utils.dart';

void runAdminApp() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AdminApp());
}

void _registerGlobalControllers() {
  if (!Get.isRegistered<UserController>()) {
    Get.put(UserController(), permanent: true);
  }
  if (!Get.isRegistered<InstitutionController>()) {
    Get.put(InstitutionController(), permanent: true);
  }
}

Future<void> _initializeAppServices() async {
  await AppBootstrap.initialize();
  _registerGlobalControllers();
}

class AdminApp extends StatelessWidget {
  const AdminApp({super.key});

  static final Future<void> _bootstrapFuture = _initializeAppServices();

  @override
  Widget build(BuildContext context) {
    final themeController = Get.isRegistered<ThemeController>()
        ? Get.find<ThemeController>()
        : Get.put(ThemeController(), permanent: true);
    return Obx(
      () => GetMaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'Mebs Kurum Takip',
        theme: themeController.lightTheme,
        darkTheme: themeController.darkTheme,
        themeMode: themeController.mode.value,
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('tr', 'TR'), Locale('en', 'US')],
        initialRoute: '/',
        routes: {
          '/destek': (_) => const SupportPage(),
          '/hesabim': (context) {
            final user = Get.find<UserController>();
            final org = Get.find<InstitutionController>().currentInstitutionId;
            if (org == null ||
                user.isImpersonating ||
                !isManagerUser(user.data)) {
              return const SupportPage();
            }
            final args = ModalRoute.of(context)?.settings.arguments;
            return HesabimPage(
              orgId: org,
              paymentResult: args is Map ? args['odeme']?.toString() : null,
            );
          },
          '/whatsapp-sablonlari': (_) => const MesajlarPage(),
          '/kanallar': (_) {
            final user = Get.find<UserController>();
            final org = Get.find<InstitutionController>().currentInstitutionId;
            if (org == null ||
                user.isImpersonating ||
                !isManagerUser(user.data)) {
              return const SupportPage();
            }
            return KanallarPage(orgId: org);
          },
          '/kurulum': (_) {
            final user = Get.find<UserController>();
            final org = Get.find<InstitutionController>().currentInstitutionId;
            if (org == null ||
                user.isImpersonating ||
                !isManagerUser(user.data))
              return const SupportPage();
            return OrgSetupWizard(orgId: org);
          },
          '/': (context) => AppBootstrapPage(bootstrapFuture: _bootstrapFuture),
          '/login': (context) => LoginScreen(),
          '/homepage': (context) => HomePage(),
          '/ara': (context) => Ara(),
          '/detayliara': (context) => DetayliAra(),
          '/kullaniciekle': (context) => KullaniciEkle(),
          '/kullanicilar': (context) => const Kullanicilar(),
          '/kullaniciprofil': (context) => _buildUserProfileRoute(context),
          '/UserProfilePage': (context) => _buildUserProfileRoute(context),
          '/kurumlar': (context) => const KurumlarPage(),
        },
      ),
    );
  }

  Widget _buildUserProfileRoute(BuildContext context) {
    final args = ModalRoute.of(context)?.settings.arguments;
    String userDocId = '';
    if (args is String) {
      userDocId = args.trim();
    } else if (args is Map) {
      final raw = args['userDocId'];
      if (raw != null) {
        userDocId = raw.toString().trim();
      }
    }
    userDocId = userDocId.isNotEmpty
        ? userDocId
        : (Uri.base.queryParameters['userDocId'] ?? '').trim();

    if (userDocId.isEmpty) {
      return const Kullanicilar();
    }
    return UserProfilePage(userDocId: userDocId);
  }
}

class AppBootstrapPage extends StatelessWidget {
  const AppBootstrapPage({super.key, required this.bootstrapFuture});

  final Future<void> bootstrapFuture;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<void>(
      future: bootstrapFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.done) {
          if (snapshot.hasError) {
            return Scaffold(
              body: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'Uygulama baslatilamadi. Lutfen sayfayi yenileyin.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        '${snapshot.error}',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
            );
          }
          return const CheckLoginPage();
        }

        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      },
    );
  }
}

class CheckLoginPage extends StatefulWidget {
  const CheckLoginPage({super.key});

  @override
  State<CheckLoginPage> createState() => _CheckLoginPageState();
}

class _CheckLoginPageState extends State<CheckLoginPage> {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  late final StreamSubscription<User?> _authSubscription;
  bool _isNavigating = false;
  String? _processedUserId;

  @override
  void initState() {
    super.initState();
    _authSubscription = FirebaseAuth.instance.authStateChanges().listen(
      _handleAuthState,
    );
  }

  @override
  void dispose() {
    _authSubscription.cancel();
    super.dispose();
  }

  Future<void> _handleAuthState(User? user) async {
    if (!mounted || _isNavigating) {
      return;
    }

    if (user == null) {
      _processedUserId = null;
      _navigateToLogin();
      return;
    }

    if (_processedUserId == user.uid) {
      return;
    }
    _processedUserId = user.uid;
    final email = user.email?.trim();
    if (email == null || email.isEmpty) {
      await FirebaseAuth.instance.signOut();
      _processedUserId = null;
      _navigateToLogin();
      return;
    }

    try {
      await StaffSessionService.refresh();
      final query = await _findUserByEmail(email);

      if (query.docs.isEmpty) {
        await FirebaseAuth.instance.signOut();
        _processedUserId = null;
        _navigateToLogin();
        return;
      }

      final userDoc = query.docs.first;
      final userData = userDoc.data();
      if (!isActiveStaffAccount(userData)) {
        await FirebaseAuth.instance.signOut();
        _processedUserId = null;
        _navigateToLogin();
        return;
      }
      final userKurum = (userData['kurumkodu'] as String?) ?? '';

      _navigateToHome(userDoc.id, userKurum);
    } catch (_) {
      _processedUserId = null;
      _navigateToLogin();
    }
  }

  Future<QuerySnapshot<Map<String, dynamic>>> _findUserByEmail(
    String? email,
  ) async {
    final usersQuery = _firestore
        .collection('kullanicilar')
        .where('email', isEqualTo: email)
        .limit(1);

    try {
      final cached = await usersQuery.get(
        const GetOptions(source: Source.cache),
      );
      if (cached.docs.isNotEmpty) {
        return cached;
      }
    } catch (_) {
      // Cache hatasında network sorgusuna devam edilir.
    }

    return usersQuery.get();
  }

  void _navigateToLogin() {
    _isNavigating = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      Navigator.pushReplacementNamed(context, '/login');
    });
  }

  void _navigateToHome(String userDocId, String userKurum) {
    _isNavigating = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      Navigator.pushReplacementNamed(
        context,
        '/homepage',
        arguments: {'userDocId': userDocId, 'userKurum': userKurum},
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: CircularProgressIndicator()));
  }
}
