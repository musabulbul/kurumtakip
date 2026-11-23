import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/auth_service.dart';
import '../org_registration/org_registration_page.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailKey = GlobalKey<FormFieldState<String>>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _passwordFocus = FocusNode();
  bool _hidePassword = true;
  bool _rememberEmail = false;
  bool _busy = false;
  bool _emailEdited = false;

  @override
  void initState() {
    super.initState();
    _loadSavedEmail();
  }

  Future<void> _loadSavedEmail() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // Password autofill belongs to the device/browser password manager.
      await prefs.remove('saved_password');
      if (!mounted || _emailEdited) return;
      setState(() {
        _rememberEmail = prefs.getBool('remember_me') ?? false;
        if (_rememberEmail) {
          _emailController.text = prefs.getString('saved_email') ?? '';
        }
      });
    } catch (_) {
      // Local preferences must not prevent signing in.
    }
  }

  Future<void> _saveEmail() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('remember_me', _rememberEmail);
      if (_rememberEmail) {
        await prefs.setString('saved_email', _emailController.text.trim());
      } else {
        await prefs.remove('saved_email');
      }
    } catch (_) {
      // Sign-in remains available when local storage is unavailable.
    }
  }

  String? _validateEmail(String? value) {
    final email = (value ?? '').trim();
    if (email.isEmpty) return 'E-posta adresinizi girin.';
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
      return 'Geçerli bir e-posta adresi girin.';
    }
    return null;
  }

  Future<void> _signIn() async {
    if (_busy || !_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    try {
      await _saveEmail();
      if (!mounted) return;
      await AuthService().loginWithEmail(
        _emailController.text.trim(),
        _passwordController.text,
        context,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resetPassword() async {
    if (_busy || !(_emailKey.currentState?.validate() ?? false)) return;
    setState(() => _busy = true);
    var message = 'Şifre sıfırlama bağlantısı gönderildi.';
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(
        email: _emailController.text.trim(),
      );
    } on FirebaseAuthException catch (error) {
      message = switch (error.code) {
        'network-request-failed' => 'Bağlantınızı kontrol edip tekrar deneyin.',
        'too-many-requests' => 'Bir süre sonra tekrar deneyin.',
        'invalid-email' => 'Geçerli bir e-posta adresi girin.',
        _ => 'Şifre sıfırlama isteği gönderilemedi. Tekrar deneyin.',
      };
    } catch (_) {
      message = 'Şifre sıfırlama isteği gönderilemedi. Tekrar deneyin.';
    }
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFF4E7ED), Color(0xFFF8FAFC), Color(0xFFE4EDF1)],
          ),
        ),
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 600;
              final padding = compact ? 20.0 : 40.0;
              return SingleChildScrollView(
                padding: EdgeInsets.all(compact ? 16 : 32),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: (constraints.maxHeight - (compact ? 32 : 64))
                        .clamp(0, double.infinity),
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 460),
                      child: Card(
                        margin: EdgeInsets.zero,
                        elevation: 12,
                        shadowColor: colors.shadow.withValues(alpha: 0.12),
                        surfaceTintColor: Colors.transparent,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(28),
                          side: BorderSide(
                            color: colors.outlineVariant.withValues(alpha: 0.5),
                          ),
                        ),
                        child: Padding(
                          padding: EdgeInsets.all(padding),
                          child: AutofillGroup(
                            child: Form(
                              key: _formKey,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Center(
                                    child: Container(
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(28),
                                        boxShadow: const [
                                          BoxShadow(
                                            color: Color(0x309B174A),
                                            blurRadius: 28,
                                            offset: Offset(0, 12),
                                          ),
                                        ],
                                      ),
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(28),
                                        child: Image.asset(
                                          'assets/icons/icon.png',
                                          width: compact ? 112 : 132,
                                          height: compact ? 112 : 132,
                                          semanticLabel: 'MEBS logosu',
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 24),
                                  Text(
                                    'Kurum Takip',
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.titleLarge?.copyWith(
                                      letterSpacing: 0.5,
                                      color: colors.onSurface,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    'Giriş yap',
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.bodyLarge?.copyWith(
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                  const SizedBox(height: 24),
                                  TextFormField(
                                    key: _emailKey,
                                    controller: _emailController,
                                    enabled: !_busy,
                                    onChanged: (_) => _emailEdited = true,
                                    keyboardType: TextInputType.emailAddress,
                                    textInputAction: TextInputAction.next,
                                    autofillHints: const [
                                      AutofillHints.username,
                                      AutofillHints.email,
                                    ],
                                    autocorrect: false,
                                    onFieldSubmitted: (_) =>
                                        _passwordFocus.requestFocus(),
                                    validator: _validateEmail,
                                    decoration: const InputDecoration(
                                      labelText: 'E-posta',
                                      prefixIcon: Icon(
                                        Icons.mail_outline_rounded,
                                      ),
                                      errorMaxLines: 3,
                                    ),
                                  ),
                                  const SizedBox(height: 20),
                                  TextFormField(
                                    controller: _passwordController,
                                    focusNode: _passwordFocus,
                                    enabled: !_busy,
                                    obscureText: _hidePassword,
                                    autocorrect: false,
                                    enableSuggestions: false,
                                    autofillHints: const [
                                      AutofillHints.password,
                                    ],
                                    textInputAction: TextInputAction.done,
                                    onFieldSubmitted: (_) => _signIn(),
                                    validator: (value) =>
                                        value == null || value.isEmpty
                                        ? 'Şifrenizi girin.'
                                        : null,
                                    decoration: InputDecoration(
                                      labelText: 'Şifre',
                                      errorMaxLines: 3,
                                      prefixIcon: const Icon(
                                        Icons.lock_outline_rounded,
                                      ),
                                      suffixIcon: IconButton(
                                        tooltip: _hidePassword
                                            ? 'Şifreyi göster'
                                            : 'Şifreyi gizle',
                                        onPressed: _busy
                                            ? null
                                            : () => setState(
                                                () => _hidePassword =
                                                    !_hidePassword,
                                              ),
                                        icon: Icon(
                                          _hidePassword
                                              ? Icons.visibility_outlined
                                              : Icons.visibility_off_outlined,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  CheckboxListTile(
                                    contentPadding: EdgeInsets.zero,
                                    controlAffinity:
                                        ListTileControlAffinity.leading,
                                    value: _rememberEmail,
                                    title: const Text('E-postamı hatırla'),
                                    onChanged: _busy
                                        ? null
                                        : (value) => setState(() {
                                            _emailEdited = true;
                                            _rememberEmail = value ?? false;
                                          }),
                                  ),
                                  const SizedBox(height: 16),
                                  FilledButton(
                                    onPressed: _busy ? null : _signIn,
                                    child: _busy
                                        ? const SizedBox(
                                            width: 22,
                                            height: 22,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              semanticsLabel: 'İşlem sürüyor',
                                            ),
                                          )
                                        : const Text('Giriş yap'),
                                  ),
                                  const SizedBox(height: 8),
                                  TextButton(
                                    onPressed: _busy ? null : _resetPassword,
                                    child: const Text('Şifremi unuttum'),
                                  ),
                                  const Padding(
                                    padding: EdgeInsets.symmetric(vertical: 16),
                                    child: Divider(height: 1),
                                  ),
                                  OutlinedButton.icon(
                                    onPressed: _busy
                                        ? null
                                        : () => Navigator.of(context).push(
                                            MaterialPageRoute(
                                              builder: (_) =>
                                                  const OrgRegistrationPage(),
                                            ),
                                          ),
                                    icon: const Icon(
                                      Icons.add_business_outlined,
                                    ),
                                    label: const Text('Kurum oluştur'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
