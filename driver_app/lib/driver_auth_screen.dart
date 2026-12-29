import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app_theme.dart';
import 'auth_security.dart';
import 'driver_home_screen.dart';
import 'driver_onboarding_screen.dart';
import 'supabase_config.dart';

class DriverAuthScreen extends StatefulWidget {
  const DriverAuthScreen({super.key});

  @override
  State<DriverAuthScreen> createState() => _DriverAuthScreenState();
}

class _DriverAuthScreenState extends State<DriverAuthScreen> {
  bool _isLogin = true;
  bool _isLoading = false;
  bool _obscurePassword = true;
  bool _obscureConfirmPassword = true;
  int _failedLoginCount = 0;
  DateTime? _lockoutUntil;

  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  final _nameController = TextEditingController();
  final _phoneController = TextEditingController();

  final _supabase = Supabase.instance.client;
  StreamSubscription<AuthState>? _authSub;
  bool _navigated = false;
  bool _pendingRegistration = false;

  @override
  void initState() {
    super.initState();
    _authSub = _supabase.auth.onAuthStateChange.listen((data) {
      if (data.event == AuthChangeEvent.signedIn &&
          data.session != null &&
          mounted &&
          !_navigated) {
        final role =
            data.session?.user.userMetadata?['role']?.toString().toLowerCase();
        if (role == 'customer') return;
        _goToDriverDestination(fromRegistration: _pendingRegistration);
      }
    });
  }

  void _goToDriverDestination({required bool fromRegistration}) {
    if (_navigated || !mounted) return;
    _navigated = true;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (_) => fromRegistration
            ? const DriverOnboardingScreen(
                initialTab: 0,
                fromRegistration: true,
              )
            : const DriverHomeScreen(),
      ),
      (_) => false,
    );
  }

  Future<void> _submit() async {
    if (_isLogin &&
        _lockoutUntil != null &&
        DateTime.now().isBefore(_lockoutUntil!)) {
      final remaining = _lockoutUntil!.difference(DateTime.now()).inSeconds + 1;
      _showMessage(
        'Terlalu banyak percobaan gagal. Coba lagi dalam $remaining detik.',
        isError: true,
      );
      return;
    }

    final email = _emailController.text.trim().toLowerCase();
    final password = _passwordController.text;

    final emailErr = AuthSecurity.validateEmail(
      email,
      checkDisposable: !_isLogin,
    );
    if (emailErr != null) {
      _showMessage(emailErr, isError: true);
      return;
    }

    if (password.isEmpty) {
      _showMessage('Kata sandi wajib diisi.', isError: true);
      return;
    }

    if (!_isLogin) {
      final nameErr = AuthSecurity.validateName(_nameController.text);
      if (nameErr != null) {
        _showMessage(nameErr, isError: true);
        return;
      }
      final phoneErr =
          AuthSecurity.validateIndonesianPhone(_phoneController.text);
      if (phoneErr != null) {
        _showMessage(phoneErr, isError: true);
        return;
      }
      final passErr = AuthSecurity.validateStrongPassword(password);
      if (passErr != null) {
        _showMessage(passErr, isError: true);
        return;
      }
      if (password != _confirmPasswordController.text) {
        _showMessage('Konfirmasi kata sandi tidak cocok.', isError: true);
        return;
      }
    }

    setState(() => _isLoading = true);

    try {
      if (_isLogin) {
        final res = await _supabase.auth.signInWithPassword(
          email: email,
          password: password,
        );
        final role = res.user?.userMetadata?['role']?.toString().toLowerCase();
        if (role == 'customer') {
          await _supabase.auth.signOut();
          throw 'Akun ini terdaftar sebagai Pelanggan. Silakan masuk melalui aplikasi Pelanggan.';
        }
        _failedLoginCount = 0;
        _lockoutUntil = null;
      } else {
        final name = _nameController.text.trim();
        final phone = _phoneController.text.trim();

        final res = await _supabase.auth.signUp(
          email: email,
          password: password,
          emailRedirectTo: SupabaseConfig.redirectUrl,
          data: {
            'role': 'driver',
            'full_name': name,
            'phone': phone,
            'verification_status': 'pending',
          },
        );

        if (res.session == null) {
          _pendingRegistration = true;
          if (!mounted) return;
          setState(() => _isLoading = false);
          await _showEmailVerificationDialog(
            email,
            password,
            fromRegistration: true,
          );
          return;
        }
      }

      if (!mounted) return;
      _goToDriverDestination(fromRegistration: !_isLogin);
    } catch (e) {
      if (_isLogin && AuthSecurity.isEmailNotConfirmedError(e)) {
        if (mounted) {
          setState(() => _isLoading = false);
          await _showEmailVerificationDialog(
            email,
            password,
            fromRegistration: false,
          );
        }
        return;
      }
      if (_isLogin) {
        _failedLoginCount++;
        if (_failedLoginCount >= 5) {
          _lockoutUntil = DateTime.now().add(const Duration(seconds: 30));
          _failedLoginCount = 0;
        }
      }
      _showMessage(AuthSecurity.friendlyAuthError(e), isError: true);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _showEmailVerificationDialog(
    String email,
    String password, {
    required bool fromRegistration,
  }) async {
    bool checking = false;
    bool resending = false;

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.mark_email_unread_rounded, color: AppColors.goGreen),
              SizedBox(width: 8),
              Expanded(child: Text('Konfirmasi Email Mitra')),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Tautan verifikasi telah dikirim ke:\n$email',
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                '1. Buka aplikasi email (Gmail) di HP Anda (cek juga folder Spam).\n'
                '2. Klik tombol "Confirm email address".\n'
                '3. Aplikasi Mitra akan terbuka otomatis, atau kembali ke sini lalu tekan tombol di bawah.',
                style: TextStyle(fontSize: 12.8, height: 1.4),
              ),
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: resending || checking
                    ? null
                    : () async {
                        setDialogState(() => resending = true);
                        try {
                          await _supabase.auth.resend(
                            type: OtpType.signup,
                            email: email,
                            emailRedirectTo: SupabaseConfig.redirectUrl,
                          );
                          if (!mounted) return;
                          _showMessage(
                            'Email verifikasi berhasil dikirim ulang ke $email.',
                          );
                        } catch (e) {
                          if (!mounted) return;
                          _showMessage(
                            AuthSecurity.friendlyAuthError(e),
                            isError: true,
                          );
                        } finally {
                          if (ctx.mounted) {
                            setDialogState(() => resending = false);
                          }
                        }
                      },
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text(
                  resending
                      ? 'Mengirim ulang...'
                      : 'Kirim Ulang Email Verifikasi',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: checking
                  ? null
                  : () {
                      Navigator.pop(ctx);
                      _switchAuthMode(true);
                    },
              child: const Text('Tutup'),
            ),
            FilledButton.icon(
              onPressed: checking
                  ? null
                  : () async {
                      setDialogState(() => checking = true);
                      try {
                        await _supabase.auth.signInWithPassword(
                          email: email,
                          password: password,
                        );
                        if (!ctx.mounted) return;
                        Navigator.pop(ctx);
                        if (!mounted) return;
                        _goToDriverDestination(
                          fromRegistration: fromRegistration,
                        );
                      } catch (e) {
                        if (ctx.mounted) setDialogState(() => checking = false);
                        if (!mounted) return;
                        _showMessage(
                          AuthSecurity.isEmailNotConfirmedError(e)
                              ? 'Email belum dikonfirmasi. Klik "Confirm email address" di inbox Gmail Anda dulu ya.'
                              : AuthSecurity.friendlyAuthError(e),
                          isError: true,
                        );
                      }
                    },
              icon: const Icon(Icons.check_circle_outline_rounded, size: 18),
              label: Text(checking ? 'Memeriksa...' : 'Sudah Konfirmasi'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showForgotPasswordDialog() async {
    final resetCtrl = TextEditingController(text: _emailController.text.trim());
    bool sending = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Reset Kata Sandi Mitra'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Masukkan email akun mitra Anda. Kami akan mengirimkan tautan untuk mengatur ulang kata sandi.',
                style: TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: resetCtrl,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: 'Email Mitra Terdaftar',
                  prefixIcon: Icon(Icons.email_outlined),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: sending ? null : () => Navigator.pop(ctx),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: sending
                  ? null
                  : () async {
                      final email = resetCtrl.text.trim().toLowerCase();
                      final err = AuthSecurity.validateEmail(email);
                      if (err != null) {
                        _showMessage(err, isError: true);
                        return;
                      }
                      setDialogState(() => sending = true);
                      try {
                        await _supabase.auth.resetPasswordForEmail(
                          email,
                          redirectTo: SupabaseConfig.redirectUrl,
                        );
                        if (!ctx.mounted) return;
                        Navigator.pop(ctx);
                        if (!mounted) return;
                        _showMessage(
                          'Tautan reset kata sandi telah dikirim ke $email (cek inbox/spam).',
                        );
                      } catch (e) {
                        setDialogState(() => sending = false);
                        if (!mounted) return;
                        _showMessage(
                          AuthSecurity.friendlyAuthError(e),
                          isError: true,
                        );
                      }
                    },
              child: Text(sending ? 'Mengirim...' : 'Kirim Tautan'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _signInWithSocial(OAuthProvider provider, String label) async {
    if (_isLoading) return;
    setState(() => _isLoading = true);
    try {
      await _supabase.auth.signInWithOAuth(
        provider,
        redirectTo: SupabaseConfig.redirectUrl,
        authScreenLaunchMode: kIsWeb
            ? LaunchMode.platformDefault
            : LaunchMode.externalApplication,
      );
    } catch (e) {
      if (!mounted) return;
      final lower = e.toString().toLowerCase();
      final msg = lower.contains('provider is not enabled') ||
              lower.contains('unsupported provider')
          ? 'Login $label belum diaktifkan di Supabase Dashboard (Authentication → Providers → $label).'
          : 'Gagal masuk dengan $label: ${AuthSecurity.friendlyAuthError(e)}';
      _showMessage(msg, isError: true);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _showMessage(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? AppColors.danger : AppColors.goGreenDark,
      ),
    );
  }

  void _switchAuthMode(bool toLogin) {
    if (_isLogin == toLogin) return;
    _emailController.clear();
    _passwordController.clear();
    _confirmPasswordController.clear();
    _nameController.clear();
    _phoneController.clear();
    setState(() {
      _isLogin = toLogin;
      _obscurePassword = true;
      _obscureConfirmPassword = true;
    });
  }

  @override
  void dispose() {
    _authSub?.cancel();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    _nameController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surfaceBg,
      body: SingleChildScrollView(
        child: Column(
          children: [
            // Futuristic GoPartner Dark-Emerald Hero
            Container(
              width: double.infinity,
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    AppColors.darkInk,
                    AppColors.goGreenDeep,
                    AppColors.goGreenDark,
                  ],
                ),
                borderRadius: BorderRadius.vertical(
                  bottom: Radius.circular(36),
                ),
              ),
              child: Stack(
                children: [
                  Positioned(
                    top: -35,
                    right: -25,
                    child: Container(
                      width: 170,
                      height: 170,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: AppColors.goGreenGlow.withValues(alpha: 0.14),
                      ),
                    ),
                  ),
                  Positioned(
                    bottom: -30,
                    left: -20,
                    child: Container(
                      width: 130,
                      height: 130,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: AppColors.goBlue.withValues(alpha: 0.16),
                      ),
                    ),
                  ),
                  AppViewport(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 58, 24, 48),
                      child: Column(
                        children: [
                          Container(
                            width: 78,
                            height: 78,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(22),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.25),
                                  blurRadius: 20,
                                  offset: const Offset(0, 8),
                                ),
                              ],
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(22),
                              child: Image.asset(
                                'assets/images/logo_laju_mitra.png',
                                fit: BoxFit.cover,
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.goGreenGlow.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: AppColors.goGreenGlow.withValues(alpha: 0.45),
                              ),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.verified_rounded,
                                  size: 13,
                                  color: AppColors.goGreenGlow,
                                ),
                                SizedBox(width: 5),
                                Text(
                                  'PORTAL MITRA PENGEMUDI',
                                  style: TextStyle(
                                    color: AppColors.goGreenGlow,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.8,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'Laju Mitra',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 26,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.5,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Kelola armada, jadwal rute, pesanan pelanggan, dan dompet komisi secara real-time.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.84),
                              fontSize: 13,
                              height: 1.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),

            AppViewport(
              child: Transform.translate(
                offset: const Offset(0, -24),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Container(
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(28),
                      border: Border.all(color: AppColors.cardBorder),
                      boxShadow: softCardShadow(),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: AppColors.inputFill,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: GestureDetector(
                                  onTap: () => _switchAuthMode(true),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 220),
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 11,
                                    ),
                                    decoration: BoxDecoration(
                                      color: _isLogin
                                          ? AppColors.goGreen
                                          : Colors.transparent,
                                      borderRadius: BorderRadius.circular(999),
                                      boxShadow: _isLogin
                                          ? [
                                              BoxShadow(
                                                color: AppColors.goGreen
                                                    .withValues(alpha: 0.25),
                                                blurRadius: 10,
                                                offset: const Offset(0, 4),
                                              ),
                                            ]
                                          : null,
                                    ),
                                    child: Text(
                                      'Masuk Mitra',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 13.5,
                                        color: _isLogin
                                            ? Colors.white
                                            : AppColors.textSecondary,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: GestureDetector(
                                  onTap: () => _switchAuthMode(false),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 220),
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 11,
                                    ),
                                    decoration: BoxDecoration(
                                      color: !_isLogin
                                          ? AppColors.goGreen
                                          : Colors.transparent,
                                      borderRadius: BorderRadius.circular(999),
                                      boxShadow: !_isLogin
                                          ? [
                                              BoxShadow(
                                                color: AppColors.goGreen
                                                    .withValues(alpha: 0.25),
                                                blurRadius: 10,
                                                offset: const Offset(0, 4),
                                              ),
                                            ]
                                          : null,
                                    ),
                                    child: Text(
                                      'Daftar Mitra',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 13.5,
                                        color: !_isLogin
                                            ? Colors.white
                                            : AppColors.textSecondary,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 22),
                        if (!_isLogin) ...[
                          TextField(
                            controller: _nameController,
                            decoration: const InputDecoration(
                              labelText: 'Nama Lengkap Sesuai KTP/SIM',
                              prefixIcon: Icon(Icons.badge_outlined),
                            ),
                          ),
                          const SizedBox(height: 14),
                          TextField(
                            controller: _phoneController,
                            keyboardType: TextInputType.phone,
                            decoration: const InputDecoration(
                              labelText: 'Nomor WhatsApp Aktif',
                              prefixIcon: Icon(Icons.phone_android_rounded),
                            ),
                          ),
                          const SizedBox(height: 14),
                        ],
                        TextField(
                          controller: _emailController,
                          keyboardType: TextInputType.emailAddress,
                          decoration: const InputDecoration(
                            labelText: 'Email Mitra',
                            prefixIcon: Icon(Icons.email_outlined),
                          ),
                        ),
                        const SizedBox(height: 14),
                        TextField(
                          controller: _passwordController,
                          obscureText: _obscurePassword,
                          onChanged: (_) {
                            if (!_isLogin) setState(() {});
                          },
                          onSubmitted: (_) => _isLogin ? _submit() : null,
                          decoration: InputDecoration(
                            labelText: _isLogin
                                ? 'Kata Sandi'
                                : 'Kata Sandi (Min. 8 karakter, A-Z, a-z, 0-9)',
                            prefixIcon: const Icon(Icons.lock_outline_rounded),
                            suffixIcon: IconButton(
                              icon: Icon(
                                _obscurePassword
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined,
                              ),
                              onPressed: () => setState(
                                () => _obscurePassword = !_obscurePassword,
                              ),
                            ),
                          ),
                        ),
                        if (_isLogin) ...[
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              onPressed:
                                  _isLoading ? null : _showForgotPasswordDialog,
                              child: const Text('Lupa kata sandi?'),
                            ),
                          ),
                        ] else ...[
                          const SizedBox(height: 8),
                          Builder(
                            builder: (_) {
                              final score = AuthSecurity.passwordStrengthScore(
                                _passwordController.text,
                              );
                              final label = score <= 2
                                  ? 'Lemah (butuh huruf besar, kecil & angka)'
                                  : (score == 3
                                      ? 'Sedang'
                                      : 'Kuat');
                              final color = score <= 2
                                  ? AppColors.danger
                                  : (score == 3
                                      ? Colors.orange.shade700
                                      : AppColors.goGreen);
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(999),
                                    child: LinearProgressIndicator(
                                      value: (score / 5).clamp(0.0, 1.0),
                                      minHeight: 5,
                                      backgroundColor: AppColors.inputFill,
                                      valueColor: AlwaysStoppedAnimation(color),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Kekuatan sandi: $label',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: color,
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _confirmPasswordController,
                            obscureText: _obscureConfirmPassword,
                            onSubmitted: (_) => _submit(),
                            decoration: InputDecoration(
                              labelText: 'Konfirmasi Kata Sandi',
                              prefixIcon: const Icon(Icons.lock_reset_rounded),
                              suffixIcon: IconButton(
                                icon: Icon(
                                  _obscureConfirmPassword
                                      ? Icons.visibility_off_outlined
                                      : Icons.visibility_outlined,
                                ),
                                onPressed: () => setState(
                                  () => _obscureConfirmPassword =
                                      !_obscureConfirmPassword,
                                ),
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 20),
                        FilledButton(
                          onPressed: _isLoading ? null : _submit,
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                          ),
                          child: _isLoading
                              ? const SizedBox(
                                  height: 20,
                                  width: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.2,
                                    color: Colors.white,
                                  ),
                                )
                              : Text(
                                  _isLogin
                                      ? 'Masuk ke Dasbor Mitra'
                                      : 'Lanjut Onboarding 2 Tahap →',
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            const Expanded(
                              child: Divider(color: AppColors.cardBorder),
                            ),
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 12),
                              child: Text(
                                'atau lanjutkan dengan',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textSecondary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const Expanded(
                              child: Divider(color: AppColors.cardBorder),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: AppColors.textPrimary,
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 12),
                                ),
                                onPressed: _isLoading
                                    ? null
                                    : () => _signInWithSocial(
                                          OAuthProvider.google,
                                          'Google',
                                        ),
                                child: const Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      'G',
                                      style: TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w900,
                                        color: Color(0xFFDB4437),
                                      ),
                                    ),
                                    SizedBox(width: 8),
                                    Text(
                                      'Google',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: AppColors.textPrimary,
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 12),
                                ),
                                onPressed: _isLoading
                                    ? null
                                    : () => _signInWithSocial(
                                          OAuthProvider.facebook,
                                          'Facebook',
                                        ),
                                child: const Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.facebook_rounded,
                                      size: 20,
                                      color: Color(0xFF1877F2),
                                    ),
                                    SizedBox(width: 6),
                                    Text(
                                      'Facebook',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
