import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app_theme.dart';
import 'corporate_b2b_screen.dart';
import 'supabase_config.dart';

class SettingsScreen extends StatefulWidget {
  final Widget loginScreen;
  final bool embedded;

  const SettingsScreen({
    super.key,
    required this.loginScreen,
    this.embedded = false,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _supabase = Supabase.instance.client;
  late final TextEditingController _nameCtrl;
  late final TextEditingController _phoneCtrl;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final meta = _supabase.auth.currentUser?.userMetadata ?? {};
    _nameCtrl = TextEditingController(text: (meta['full_name'] ?? '').toString());
    _phoneCtrl = TextEditingController(text: (meta['phone'] ?? '').toString());
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveProfile() async {
    setState(() => _saving = true);
    try {
      final fullName = _nameCtrl.text.trim();
      final phone = _phoneCtrl.text.trim();
      await _supabase.auth.updateUser(
        UserAttributes(
          data: {
            'full_name': fullName,
            'phone': phone,
          },
        ),
      );
      final uid = _supabase.auth.currentUser?.id;
      if (uid != null) {
        try {
          await _supabase.from('users').update({
            'full_name': fullName,
            'phone': phone,
          }).eq('id', uid);
        } catch (_) {}
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Profil & nomor HP berhasil disimpan.'),
          backgroundColor: AppColors.goGreenDark,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal memperbarui profil: $e'),
          backgroundColor: AppColors.danger,
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _verifyPhoneOtp() async {
    final e164 = SupabaseConfig.toE164Indonesia(_phoneCtrl.text);
    if (e164 == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Format nomor HP tidak valid. Gunakan format Indonesia (contoh: 0812xxxxxxxx).',
          ),
          backgroundColor: AppColors.danger,
        ),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      await _supabase.auth.updateUser(UserAttributes(phone: e164));
      if (!mounted) return;
      setState(() => _saving = false);

      final otpCtrl = TextEditingController();
      bool verifying = false;
      await showDialog(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: const Text('Verifikasi Nomor HP (OTP)'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Kode OTP 6 digit telah dikirim via SMS/WhatsApp ke $e164.',
                  style: const TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: otpCtrl,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  decoration: const InputDecoration(
                    labelText: 'Kode OTP (6 digit)',
                    prefixIcon: Icon(Icons.sms_outlined),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: verifying ? null : () => Navigator.pop(ctx),
                child: const Text('Batal'),
              ),
              FilledButton(
                onPressed: verifying
                    ? null
                    : () async {
                        final code = otpCtrl.text.trim();
                        if (code.length < 6) return;
                        setDialogState(() => verifying = true);
                        try {
                          await _supabase.auth.verifyOTP(
                            type: OtpType.phoneChange,
                            phone: e164,
                            token: code,
                          );
                          if (!ctx.mounted) return;
                          Navigator.pop(ctx);
                          if (!mounted) return;
                          setState(() {});
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Nomor HP $e164 berhasil diverifikasi!'),
                              backgroundColor: AppColors.goGreenDark,
                            ),
                          );
                        } catch (e) {
                          setDialogState(() => verifying = false);
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('OTP tidak valid: $e'),
                              backgroundColor: AppColors.danger,
                            ),
                          );
                        }
                      },
                child: Text(verifying ? 'Memverifikasi...' : 'Verifikasi'),
              ),
            ],
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final lower = e.toString().toLowerCase();
      final msg = lower.contains('provider') || lower.contains('sms')
          ? 'Layanan Phone/SMS OTP belum diaktifkan di Supabase Dashboard (Authentication → Providers → Phone).'
          : 'Gagal mengirim OTP HP: $e';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: AppColors.danger,
          duration: const Duration(seconds: 6),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _logout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Keluar dari Akun?'),
        content: const Text(
          'Apakah Anda yakin ingin keluar dari akun ini? Anda perlu masuk kembali untuk mengakses pesanan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Ya, Keluar'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _supabase.auth.signOut();
    CorporateB2BState.instance.resetOnLogout();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => widget.loginScreen),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final email = _supabase.auth.currentUser?.email ?? '-';
    final displayName = _nameCtrl.text.trim().isEmpty
        ? 'Pengguna'
        : _nameCtrl.text.trim();
    final initial = displayName[0].toUpperCase();

    return Scaffold(
      backgroundColor: AppColors.surfaceBg,
      appBar: AppBar(
        automaticallyImplyLeading: !widget.embedded,
        title: const Text('Profil & Akun'),
      ),
      body: AppViewport(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Profile Hero Card
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [AppColors.goGreenDeep, AppColors.goGreenDark],
                ),
                borderRadius: BorderRadius.circular(24),
              ),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 28,
                    backgroundColor: Colors.white,
                    child: Text(
                      initial,
                      style: const TextStyle(
                        color: AppColors.goGreenDark,
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          displayName,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          email,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.8),
                            fontSize: 12.5,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.goGreenGlow.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: const Text(
                            'Akun Terverifikasi',
                            style: TextStyle(
                              color: AppColors.goGreenGlow,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),

            // Edit Profile Card
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: AppColors.cardBorder),
                boxShadow: softCardShadow(),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Informasi Pribadi',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _nameCtrl,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Nama Lengkap',
                      prefixIcon: Icon(Icons.person_outline_rounded),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _phoneCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'Nomor HP / WhatsApp',
                      hintText: '08xxxxxxxxxx',
                      prefixIcon: Icon(Icons.phone_android_rounded),
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _saving ? null : _saveProfile,
                    child: Text(_saving ? 'Menyimpan...' : 'Simpan Perubahan'),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: _saving ? null : _verifyPhoneOtp,
                    icon: Icon(
                      _supabase.auth.currentUser?.phoneConfirmedAt != null
                          ? Icons.verified_rounded
                          : Icons.sms_outlined,
                      size: 18,
                    ),
                    label: Text(
                      _supabase.auth.currentUser?.phoneConfirmedAt != null
                          ? 'Nomor HP Terverifikasi (${_supabase.auth.currentUser?.phone ?? ''})'
                          : 'Verifikasi Nomor HP via OTP',
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: AppColors.cardBorder),
                boxShadow: softCardShadow(),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.gavel_rounded,
                        color: AppColors.goBlueDark,
                        size: 19,
                      ),
                      SizedBox(width: 8),
                      Text(
                        'Legalitas & Peran Platform',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: 8),
                  Text(
                    'PT Laju Teknologi Transportasi adalah penyelenggara aplikasi teknologi (fasilitator) yang memverifikasi kelengkapan dokumen izin mitra (KIR, Izin Trayek, STNK, SIM, Asuransi). Pembayaran dilakukan langsung ke Mitra, dan tanggung jawab operasional/keselamatan/barang berada pada Mitra penyedia jasa. Pengelolaan data tunduk pada UU PDP No. 27 Tahun 2022.',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 18),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.danger,
                side: BorderSide(
                  color: AppColors.danger.withValues(alpha: 0.35),
                ),
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              onPressed: _logout,
              icon: const Icon(Icons.logout_rounded),
              label: const Text('Keluar dari Akun'),
            ),
          ],
        ),
      ),
    );
  }
}
