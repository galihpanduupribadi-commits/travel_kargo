import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app_theme.dart';
import 'format_utils.dart';

class DriverTopupScreen extends StatefulWidget {
  const DriverTopupScreen({super.key});

  @override
  State<DriverTopupScreen> createState() => _DriverTopupScreenState();
}

class _DriverTopupScreenState extends State<DriverTopupScreen> {
  final _supabase = Supabase.instance.client;
  final _amountCtrl = TextEditingController(text: '100000');
  final _noteCtrl = TextEditingController();
  bool _submitting = false;
  List<Map<String, dynamic>> _history = [];
  bool _loadingHistory = true;

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  Future<void> _loadHistory() async {
    final uid = _supabase.auth.currentUser?.id;
    if (uid == null) {
      if (mounted) setState(() => _loadingHistory = false);
      return;
    }
    try {
      final rows = await _supabase
          .from('topup_requests')
          .select()
          .eq('driver_id', uid)
          .order('created_at', ascending: false)
          .limit(10);
      if (!mounted) return;
      setState(() {
        _history = (rows as List<dynamic>)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _loadingHistory = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingHistory = false);
    }
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _submitTopup() async {
    final uid = _supabase.auth.currentUser?.id;
    final cleanDigits = _amountCtrl.text.replaceAll(RegExp(r'[^0-9]'), '');
    final amount = double.tryParse(cleanDigits) ?? 0;
    if (uid == null || amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Masukkan nominal top-up yang valid.')),
      );
      return;
    }

    setState(() => _submitting = true);
    try {
      await _supabase.from('topup_requests').insert({
        'driver_id': uid,
        'amount': amount,
        'payment_method': 'transfer_manual',
        'reference_note': _noteCtrl.text.trim(),
        'status': 'pending',
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Pengajuan top-up ${formatRupiah(amount)} terkirim. Menunggu verifikasi admin.',
          ),
          backgroundColor: AppColors.goGreenDark,
        ),
      );
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal mengajukan top-up: $e'),
          backgroundColor: AppColors.danger,
        ),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surfaceBg,
      appBar: AppBar(title: const Text('Top-Up Deposit Komisi')),
      body: AppViewport(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // GoPay-style Blue Gradient Banner
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [AppColors.goBlueDark, AppColors.goBlue],
                ),
                borderRadius: BorderRadius.circular(24),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.goBlue.withValues(alpha: 0.25),
                    blurRadius: 18,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(
                      Icons.account_balance_wallet_rounded,
                      color: Colors.white,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Instruksi Transfer Admin',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 15.5,
                            color: Colors.white,
                          ),
                        ),
                        SizedBox(height: 5),
                        Text(
                          'Transfer sesuai nominal lalu catat nama pengirim & jam transfer pada kolom referensi di bawah.',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 12.8,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),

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
                    'Pilih Nominal Cepat',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      '50000',
                      '100000',
                      '250000',
                      '500000',
                      '1000000',
                    ].map((nom) {
                      final clean =
                          _amountCtrl.text.replaceAll(RegExp(r'[^0-9]'), '');
                      return ChoiceChip(
                        label: Text(formatRupiah(nom)),
                        selected: clean == nom,
                        onSelected: (_) => setState(() => _amountCtrl.text = nom),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 18),
                  TextField(
                    controller: _amountCtrl,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Nominal Top-Up (Rp)',
                      prefixIcon: Icon(Icons.payments_outlined),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _noteCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Catatan / Referensi Transfer',
                      hintText: 'Contoh: Transfer BRI a.n. Budi jam 13.05',
                      prefixIcon: Icon(Icons.receipt_outlined),
                    ),
                  ),
                  const SizedBox(height: 22),
                  FilledButton(
                    onPressed: _submitting ? null : _submitTopup,
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                    child: Text(
                      _submitting ? 'Mengirim...' : 'Kirim Pengajuan Top-Up',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 18),
            const Text(
              'Riwayat Pengajuan Top-Up',
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 10),
            if (_loadingHistory)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: CircularProgressIndicator(),
                ),
              )
            else if (_history.isEmpty)
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: AppColors.cardBorder),
                ),
                child: const Text(
                  'Belum ada riwayat pengajuan top-up.',
                  style: TextStyle(color: AppColors.textSecondary),
                ),
              )
            else
              ..._history.map((item) {
                final st = (item['status'] ?? 'pending').toString().toLowerCase();
                final isApproved = st == 'approved' || st == 'completed';
                final isRejected = st == 'rejected' || st == 'cancelled';
                final badgeColor = isApproved
                    ? AppColors.goGreen
                    : (isRejected ? AppColors.danger : AppColors.goOrange);
                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: AppColors.cardBorder),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              formatRupiah(item['amount']),
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 15,
                              ),
                            ),
                            if ((item['reference_note'] ?? '')
                                .toString()
                                .trim()
                                .isNotEmpty)
                              Text(
                                item['reference_note'].toString(),
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            if (item['created_at'] != null)
                              Text(
                                formatDepartureTime(item['created_at']),
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: badgeColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          st.toUpperCase(),
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: badgeColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}
