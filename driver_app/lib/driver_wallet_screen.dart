import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app_theme.dart';
import 'driver_topup_screen.dart';
import 'format_utils.dart';

/// 6. Pendapatan & Dompet Mitra Lengkap:
/// - Dompet digital (Hasil Real-Time, Pending, Disetujui)
/// - Riwayat transaksi lengkap (nomor trip, komisi, tip, potongan, hasil bersih)
/// - Penarikan cepat (Bank / E-Wallet / Instan Real-Time) + Biaya penarikan transparan
/// - Pembagian komisi jelas (Travel 15% → Driver 85%, Tronton 10% → Driver 90%)
/// - Insentif & Bonus harian (5 trip → bonus Rp 50rb) + Skor Keuangan
/// - Laporan Bulanan (PDF cetak transparan)
/// - Info & pendaftaran BPJS Ketenagakerjaan / Asuransi Driver
class DriverWalletScreen extends StatefulWidget {
  const DriverWalletScreen({super.key});

  @override
  State<DriverWalletScreen> createState() => _DriverWalletScreenState();
}

class _DriverWalletScreenState extends State<DriverWalletScreen>
    with SingleTickerProviderStateMixin {
  final _supabase = Supabase.instance.client;
  late final TabController _tabController;

  bool _loading = true;
  double _availableBalance = 0; // Disetujui (bisa ditarik)
  double _heldBalance = 0; // Pending / tertahan
  double _ratingAvg = 5.0;

  // Withdraw state
  String _selectedChannel = 'BCA';
  String _payoutSpeed = 'bank_regular'; // bank_regular | ewallet | instant_rt
  final _accountNumberCtrl = TextEditingController();
  final _accountNameCtrl = TextEditingController();
  final _withdrawAmountCtrl = TextEditingController(text: '100000');
  bool _withdrawing = false;
  bool _exportingPdf = false;
  bool _bpjsActive = true;

  // History & Commission data
  List<Map<String, dynamic>> _transactions = [];
  List<Map<String, dynamic>> _commissionOrders = [];
  final List<Map<String, dynamic>> _localWithdrawals = [];

  static const List<Map<String, dynamic>> _payoutChannels = [
    {'id': 'BCA', 'label': 'Bank BCA', 'icon': Icons.account_balance_rounded},
    {'id': 'BRI', 'label': 'Bank BRI', 'icon': Icons.account_balance_rounded},
    {
      'id': 'Mandiri',
      'label': 'Bank Mandiri',
      'icon': Icons.account_balance_rounded,
    },
    {'id': 'BNI', 'label': 'Bank BNI', 'icon': Icons.account_balance_rounded},
    {
      'id': 'DANA',
      'label': 'DANA',
      'icon': Icons.account_balance_wallet_rounded,
    },
    {'id': 'OVO', 'label': 'OVO', 'icon': Icons.account_balance_wallet_rounded},
    {
      'id': 'ShopeePay',
      'label': 'ShopeePay',
      'icon': Icons.account_balance_wallet_rounded,
    },
    {
      'id': 'LinkAja',
      'label': 'LinkAja',
      'icon': Icons.account_balance_wallet_rounded,
    },
  ];

  int get _withdrawFee {
    switch (_payoutSpeed) {
      case 'instant_rt':
        return 2500;
      case 'ewallet':
        return 1000;
      case 'bank_regular':
      default:
        return 0;
    }
  }

  String get _payoutSpeedLabel {
    switch (_payoutSpeed) {
      case 'instant_rt':
        return 'Instan Real-Time (< 1 Menit)';
      case 'ewallet':
        return 'E-Wallet Cepat (1–5 Menit)';
      case 'bank_regular':
      default:
        return 'Transfer Bank Reguler (Gratis)';
    }
  }

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _loadWalletHub();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _accountNumberCtrl.dispose();
    _accountNameCtrl.dispose();
    _withdrawAmountCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadWalletHub() async {
    setState(() => _loading = true);
    final uid = _supabase.auth.currentUser?.id;
    if (uid == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }

    try {
      final walletRow = await _supabase
          .from('driver_wallets')
          .select()
          .eq('driver_id', uid)
          .maybeSingle();

      final avail =
          ((walletRow?['available_balance'] as num?) ?? 0).toDouble();
      final held = ((walletRow?['held_balance'] as num?) ?? 0).toDouble();
      final rating = ((walletRow?['rating_avg'] as num?) ?? 5.0).toDouble();

      final tripsRes = await _supabase
          .from('trips')
          .select('id, origin_city, dest_city, vehicles(vehicle_type)')
          .eq('driver_id', uid);
      final tripMap = <String, Map<String, dynamic>>{};
      for (final t in (tripsRes as List<dynamic>)) {
        final m = Map<String, dynamic>.from(t as Map);
        final tid = m['id']?.toString() ?? '';
        if (tid.isNotEmpty) tripMap[tid] = m;
      }

      List<Map<String, dynamic>> driverOrders = [];
      final driverOrderIds = <String>{};
      if (tripMap.isNotEmpty) {
        try {
          final ordersRes = await _supabase
              .from('orders')
              .select()
              .inFilter('trip_id', tripMap.keys.toList())
              .order('id', ascending: false)
              .limit(40);
          driverOrders = (ordersRes as List<dynamic>).map((e) {
            final m = Map<String, dynamic>.from(e as Map);
            final tid = m['trip_id']?.toString() ?? '';
            final trip = tripMap[tid];
            if (trip != null) {
              m['origin_city'] = trip['origin_city'];
              m['dest_city'] = trip['dest_city'];
              final veh =
                  trip['vehicles'] is Map ? trip['vehicles'] as Map : null;
              if (veh != null) m['vehicle_type'] = veh['vehicle_type'];
            }
            final oid = m['id']?.toString() ?? '';
            if (oid.isNotEmpty) driverOrderIds.add(oid);
            return m;
          }).toList();
        } catch (_) {}
      }

      final combinedTx = <Map<String, dynamic>>[];

      try {
        List<dynamic> wtRows;
        try {
          wtRows = await _supabase
              .from('wallet_transactions')
              .select()
              .eq('driver_id', uid)
              .order('created_at', ascending: false)
              .limit(30);
        } catch (_) {
          wtRows = await _supabase
              .from('wallet_transactions')
              .select()
              .order('created_at', ascending: false)
              .limit(30);
        }
        for (final row in wtRows) {
          final m = Map<String, dynamic>.from(row as Map);
          final oid = m['order_id']?.toString();
          final rowDriverId = m['driver_id']?.toString();
          if (rowDriverId != null && rowDriverId != uid) continue;
          if (rowDriverId == null &&
              oid != null &&
              oid.isNotEmpty &&
              driverOrderIds.isNotEmpty &&
              !driverOrderIds.contains(oid)) {
            continue;
          }
          combinedTx.add({
            'id': m['id']?.toString() ?? '',
            'order_id': oid,
            'type': (m['type'] ?? 'transaction').toString().toLowerCase(),
            'amount': (m['amount'] as num?)?.toDouble() ?? 0,
            'title': _txTitle(
              (m['type'] ?? '').toString(),
              m['description']?.toString(),
            ),
            'subtitle': (m['description'] ?? 'Mutasi dompet mitra').toString(),
            'status': 'disetujui',
            'created_at': m['created_at']?.toString() ?? '',
          });
        }
      } catch (_) {}

      try {
        final topups = await _supabase
            .from('topup_requests')
            .select()
            .eq('driver_id', uid)
            .order('created_at', ascending: false)
            .limit(15);
        for (final row in (topups as List<dynamic>)) {
          final m = Map<String, dynamic>.from(row as Map);
          final st = (m['status'] ?? 'pending').toString().toLowerCase();
          combinedTx.add({
            'id': 'topup-${m['id']}',
            'type': 'topup_request',
            'amount': (m['amount'] as num?)?.toDouble() ?? 0,
            'title': 'Pengajuan Top-Up',
            'subtitle':
                (m['reference_note'] ?? '').toString().trim().isNotEmpty
                    ? m['reference_note'].toString()
                    : 'Transfer manual ke admin',
            'status': st,
            'created_at': m['created_at']?.toString() ?? '',
          });
        }
      } catch (_) {}

      for (final local in _localWithdrawals) {
        if (!combinedTx.any((e) => e['id'] == local['id'])) {
          combinedTx.insert(0, local);
        }
      }

      combinedTx.sort((a, b) {
        final da = DateTime.tryParse(a['created_at']?.toString() ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0);
        final db = DateTime.tryParse(b['created_at']?.toString() ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0);
        return db.compareTo(da);
      });

      if (!mounted) return;
      setState(() {
        _availableBalance = avail;
        _heldBalance = held;
        _ratingAvg = rating;
        _transactions = combinedTx;
        _commissionOrders = driverOrders;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memuat dompet: $e')),
      );
    }
  }

  String _txTitle(String type, String? desc) {
    switch (type.toLowerCase()) {
      case 'topup':
        return 'Top-Up Saldo Masuk';
      case 'fee_hold':
        return 'Penguncian Komisi Pesanan';
      case 'withdraw':
        return 'Penarikan Saldo';
      case 'tip':
        return 'Tip Pelanggan (0% Komisi)';
      default:
        return (desc != null && desc.trim().isNotEmpty)
            ? desc.trim()
            : 'Transaksi Dompet';
    }
  }

  double _parseOrderTip(String desc) {
    final m = RegExp(
      r'Tip (?:Sopir|Driver):\s*Rp\s*([0-9.,]+)',
      caseSensitive: false,
    ).firstMatch(desc);
    if (m == null) return 0;
    final digits = (m.group(1) ?? '').replaceAll(RegExp(r'[^0-9]'), '');
    return double.tryParse(digits) ?? 0;
  }

  String _parsePaymentMethod(String desc) {
    final m = RegExp(r'Bayar:\s*([^|]+)').firstMatch(desc);
    return m?.group(1)?.trim() ?? 'Cash';
  }

  double _commissionRateForOrder(Map<String, dynamic> o) {
    final st = (o['service_type'] ?? '').toString().toLowerCase();
    final vt = (o['vehicle_type'] ?? '').toString().toLowerCase();
    if (vt == 'flatbed_truck' || st == 'full_cargo') return 0.10;
    return 0.15;
  }

  ({
    int tripCount,
    double totalGross,
    double totalCommission,
    double totalTips,
    double totalNet,
  }) _computeEarningsSummary() {
    double gross = 0, comm = 0, tips = 0, net = 0;
    final valid = _commissionOrders.where((o) {
      final st = (o['status'] ?? '').toString().toLowerCase();
      return st != 'cancelled' && st != 'canceled' && st != 'dibatalkan';
    }).toList();

    for (final o in valid) {
      final price = (o['total_price'] as num?)?.toDouble() ?? 0;
      final desc = (o['item_description'] ?? '').toString();
      final tip = _parseOrderTip(desc).clamp(0.0, price);
      final fare = (price - tip).clamp(0.0, double.infinity);
      final rate = _commissionRateForOrder(o);
      final c = (fare * rate).roundToDouble();
      gross += price;
      comm += c;
      tips += tip;
      net += (fare - c + tip);
    }

    return (
      tripCount: valid.length,
      totalGross: gross,
      totalCommission: comm,
      totalTips: tips,
      totalNet: net,
    );
  }

  Future<void> _exportMonthlyStatementPdf() async {
    setState(() => _exportingPdf = true);
    try {
      final sum = _computeEarningsSummary();
      final driverName =
          (_supabase.auth.currentUser?.userMetadata?['full_name'] ??
                  'Mitra Pengemudi')
              .toString();
      final now = DateTime.now();

      final pdf = pw.Document();
      pdf.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(28),
          build: (ctx) => [
            pw.Text(
              'LAPORAN PENDAPATAN BULANAN MITRA',
              style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 4),
            pw.Text('Mitra: $driverName • Periode: ${now.month}/${now.year}'),
            pw.Text(
              'Skema Transparan: Travel 85% Mitra / 15% Platform • Tronton 90% Mitra / 10% Platform • Tip 100% Mitra',
              style: const pw.TextStyle(fontSize: 9.5),
            ),
            pw.Divider(height: 20),
            pw.TableHelper.fromTextArray(
              headers: const ['Komponen', 'Nilai'],
              data: [
                ['Total Trip Selesai / Aktif', '${sum.tripCount} Trip'],
                ['Total Omzet Kotor', formatRupiah(sum.totalGross)],
                ['Potongan Komisi Platform', '-${formatRupiah(sum.totalCommission)}'],
                ['Tip Pelanggan (0% Komisi)', '+${formatRupiah(sum.totalTips)}'],
                ['Pendapatan Bersih Mitra', formatRupiah(sum.totalNet)],
                ['Saldo Disetujui (Dompet)', formatRupiah(_availableBalance)],
                ['Saldo Pending / Tertahan', formatRupiah(_heldBalance)],
                [
                  'Perlindungan BPJS Ketenagakerjaan',
                  _bpjsActive ? 'Aktif (JKK + JKM)' : 'Belum Aktif',
                ],
              ],
            ),
            pw.SizedBox(height: 16),
            pw.Text(
              'Rincian Trip & Komisi',
              style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 6),
            pw.TableHelper.fromTextArray(
              headers: const ['Order', 'Rute', 'Kotor', 'Komisi', 'Bersih'],
              data: _commissionOrders.take(20).map((o) {
                final oid = (o['id'] ?? '').toString();
                final sid = oid.length > 8 ? oid.substring(0, 8) : oid;
                final price = (o['total_price'] as num?)?.toDouble() ?? 0;
                final rate = _commissionRateForOrder(o);
                final c = (price * rate).roundToDouble();
                final route = o['origin_city'] != null
                    ? '${o['origin_city']} - ${o['dest_city']}'
                    : serviceTypeLabel(o['service_type']);
                return [
                  '#$sid',
                  route,
                  formatRupiah(price),
                  '-${formatRupiah(c)}',
                  formatRupiah(price - c),
                ];
              }).toList(),
            ),
          ],
        ),
      );

      final Uint8List bytes = await pdf.save();
      await Printing.layoutPdf(
        onLayout: (_) async => bytes,
        name: 'Laporan_Bulanan_Mitra_${now.year}_${now.month}.pdf',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal mencetak laporan PDF: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _exportingPdf = false);
    }
  }

  Future<void> _submitInstantWithdraw() async {
    final uid = _supabase.auth.currentUser?.id;
    if (uid == null) return;

    final cleanDigits =
        _withdrawAmountCtrl.text.replaceAll(RegExp(r'[^0-9]'), '');
    final amount = double.tryParse(cleanDigits) ?? 0;
    final accNum = _accountNumberCtrl.text.trim();
    final accName = _accountNameCtrl.text.trim();
    final fee = _withdrawFee;
    final netReceived = (amount - fee).clamp(0.0, double.infinity);

    if (amount < 10000) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Nominal penarikan minimal Rp 10.000.')),
      );
      return;
    }
    if (amount > _availableBalance) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Saldo disetujui (${formatRupiah(_availableBalance)}) tidak mencukupi.',
          ),
          backgroundColor: AppColors.danger,
        ),
      );
      return;
    }
    if (accNum.length < 6 || accName.length < 3) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Lengkapi nomor rekening/e-wallet dan nama penerima.'),
        ),
      );
      return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Konfirmasi Penarikan Saldo'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _kvRow('Nominal Tarik', formatRupiah(amount)),
            _kvRow('Kecepatan', _payoutSpeedLabel),
            _kvRow(
              'Biaya Penarikan (Transparan)',
              fee == 0 ? 'Rp 0 (Gratis)' : '-${formatRupiah(fee)}',
            ),
            const Divider(height: 14),
            _kvRow('Diterima Bersih', formatRupiah(netReceived)),
            _kvRow('Tujuan', '$_selectedChannel ($accNum)'),
            _kvRow('Atas Nama', accName),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Tarik Sekarang'),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;

    setState(() => _withdrawing = true);
    final newBalance = _availableBalance - amount;
    final refCode =
        'WD-${DateTime.now().millisecondsSinceEpoch.toString().substring(7)}';

    try {
      // Utamakan transaksi penarikan atomik di server (Edge Function -> RPC)
      bool processedOnServer = false;
      try {
        final fnRes = await _supabase.functions.invoke(
          'process-withdrawal',
          body: {
            'amount': amount,
            'channel': _selectedChannel,
            'account_number': accNum,
            'account_name': accName,
            'fee': fee,
            'ref_code': refCode,
          },
        );
        if (fnRes.status == 200) {
          processedOnServer = true;
        }
      } catch (_) {}

      if (!processedOnServer) {
        try {
          await _supabase.rpc(
            'server_request_withdrawal',
            params: {
              'p_amount': amount,
              'p_channel': _selectedChannel,
              'p_account_number': accNum,
              'p_account_name': accName,
              'p_fee': fee,
              'p_ref_code': refCode,
            },
          );
          processedOnServer = true;
        } catch (_) {}
      }

      if (!processedOnServer) {
        final updated = await _supabase
            .from('driver_wallets')
            .update({'available_balance': newBalance})
            .eq('driver_id', uid)
            .select('available_balance');

        if ((updated as List).isEmpty) {
          throw 'Saldo gagal diperbarui di database (periksa RLS driver_wallets).';
        }

        try {
          await _supabase.from('wallet_transactions').insert({
            'driver_id': uid,
            'amount': -amount,
            'type': 'withdraw',
            'description':
                'Penarikan $_selectedChannel ($accNum a.n. $accName) • Biaya ${formatRupiah(fee)} [$refCode]',
          });
        } catch (_) {}
      }

      _localWithdrawals.insert(0, {
        'id': 'local-$refCode',
        'type': 'withdraw',
        'amount': -amount,
        'title': 'Penarikan $_selectedChannel ($_payoutSpeedLabel)',
        'subtitle':
            '$accNum a.n. $accName • Diterima ${formatRupiah(netReceived)} • Ref $refCode',
        'status': 'disetujui',
        'created_at': DateTime.now().toIso8601String(),
      });

      if (!mounted) return;
      await _loadWalletHub();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Penarikan ${formatRupiah(netReceived)} ke $_selectedChannel berhasil! (Ref $refCode)',
          ),
          backgroundColor: AppColors.goGreenDark,
        ),
      );
      _tabController.animateTo(1);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Penarikan gagal: $e'),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _withdrawing = false);
    }
  }

  Widget _kvRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 12.2,
              color: AppColors.textSecondary,
            ),
          ),
          Text(
            value,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sum = _computeEarningsSummary();

    return Scaffold(
      backgroundColor: AppColors.surfaceBg,
      appBar: AppBar(
        title: const Text('Pendapatan & Dompet Mitra'),
        actions: [
          IconButton(
            tooltip: 'Cetak Laporan Bulanan (PDF)',
            icon: const Icon(Icons.picture_as_pdf_rounded),
            onPressed: _exportingPdf ? null : _exportMonthlyStatementPdf,
          ),
          TextButton.icon(
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const DriverTopupScreen()),
              );
              _loadWalletHub();
            },
            icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
            label: const Text('Top-Up'),
          ),
        ],
      ),
      body: AppViewport(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                    child: _buildBalanceHeader(sum.totalNet),
                  ),
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: 16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AppColors.cardBorder),
                    ),
                    child: TabBar(
                      controller: _tabController,
                      isScrollable: true,
                      dividerColor: Colors.transparent,
                      tabs: const [
                        Tab(text: 'Tarik Cepat'),
                        Tab(text: 'Riwayat'),
                        Tab(text: 'Komisi 85%'),
                        Tab(text: 'Bonus & BPJS'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: TabBarView(
                      controller: _tabController,
                      children: [
                        _buildWithdrawTab(),
                        _buildHistoryTab(),
                        _buildCommissionTab(sum),
                        _buildBonusScoreBpjsTab(sum),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildBalanceHeader(double realtimeNet) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.goGreenDeep, AppColors.goBlueDark],
        ),
        borderRadius: BorderRadius.circular(24),
        boxShadow: softCardShadow(AppColors.goBlueDark),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Saldo Disetujui (Bisa Ditarik)',
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.goGreenGlow.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Text(
                  'Travel 85% • Tronton 90%',
                  style: TextStyle(
                    color: AppColors.goGreenGlow,
                    fontSize: 10.2,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            formatRupiah(_availableBalance),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 26,
              fontWeight: FontWeight.w900,
              letterSpacing: -0.5,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Hasil Real-Time',
                        style: TextStyle(color: Colors.white70, fontSize: 10.5),
                      ),
                      Text(
                        formatRupiah(realtimeNet),
                        style: const TextStyle(
                          color: AppColors.goGreenGlow,
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Pending / Tertahan',
                        style: TextStyle(color: Colors.white70, fontSize: 10.5),
                      ),
                      Text(
                        formatRupiah(_heldBalance),
                        style: const TextStyle(
                          color: Color(0xFFFBBF24),
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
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
    );
  }

  Widget _buildWithdrawTab() {
    final cleanDigits =
        _withdrawAmountCtrl.text.replaceAll(RegExp(r'[^0-9]'), '');
    final parsedAmt = double.tryParse(cleanDigits) ?? 0;
    final netEst = (parsedAmt - _withdrawFee).clamp(0.0, double.infinity);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: AppColors.cardBorder),
            boxShadow: softCardShadow(),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '1. Kecepatan & Biaya Penarikan (Transparan)',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.8),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: const [
                  ('bank_regular', 'Bank Reguler (Rp 0)'),
                  ('ewallet', 'E-Wallet (Rp 1.000)'),
                  ('instant_rt', 'Instan Realtime (Rp 2.500)'),
                ].map((opt) {
                  return ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(opt.$2, style: const TextStyle(fontSize: 11.5)),
                    selected: _payoutSpeed == opt.$1,
                    onSelected: (_) => setState(() => _payoutSpeed = opt.$1),
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),
              const Text(
                '2. Tujuan Rekening / E-Wallet',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.8),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _payoutChannels.map((ch) {
                  final id = ch['id'] as String;
                  final selected = _selectedChannel == id;
                  return ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    avatar: Icon(
                      ch['icon'] as IconData,
                      size: 14,
                      color: selected ? Colors.white : AppColors.goBlueDark,
                    ),
                    label: Text(ch['label'] as String,
                        style: const TextStyle(fontSize: 11.5)),
                    selected: selected,
                    onSelected: (_) => setState(() => _selectedChannel = id),
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _accountNumberCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Nomor Rekening / HP ($_selectedChannel)',
                  isDense: true,
                  prefixIcon: const Icon(Icons.credit_card_rounded),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _accountNameCtrl,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Nama Pemilik Rekening',
                  isDense: true,
                  prefixIcon: Icon(Icons.person_outline_rounded),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ...['50000', '100000', '250000', '500000'].map((nom) {
                    return ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(formatRupiah(nom)),
                      selected: cleanDigits == nom,
                      onSelected: (_) =>
                          setState(() => _withdrawAmountCtrl.text = nom),
                    );
                  }),
                  if (_availableBalance >= 10000)
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                      label: const Text('Tarik Semua'),
                      onPressed: () => setState(
                        () => _withdrawAmountCtrl.text =
                            _availableBalance.floor().toString(),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _withdrawAmountCtrl,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: 'Nominal Penarikan (Rp)',
                  helperText:
                      'Biaya: ${formatRupiah(_withdrawFee)} • Diterima Bersih: ${formatRupiah(netEst)}',
                  isDense: true,
                  prefixIcon: const Icon(Icons.payments_outlined),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _withdrawing ? null : _submitInstantWithdraw,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                icon: const Icon(Icons.flash_on_rounded),
                label: Text(
                  _withdrawing
                      ? 'Memproses Penarikan...'
                      : 'Tarik Dana (${formatRupiah(netEst)} Bersih)',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildHistoryTab() {
    if (_transactions.isEmpty) {
      return const Center(
        child: Text(
          'Belum ada riwayat mutasi dompet.',
          style: TextStyle(color: AppColors.textSecondary),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadWalletHub,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
        itemCount: _transactions.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (context, i) {
          final tx = _transactions[i];
          final amount = (tx['amount'] as num?)?.toDouble() ?? 0;
          final type = (tx['type'] ?? '').toString();
          final status = (tx['status'] ?? 'disetujui').toString();
          final isCredit = amount > 0 && type != 'withdraw';
          final color = type == 'withdraw'
              ? AppColors.goPurple
              : (isCredit ? AppColors.goGreen : AppColors.goOrange);

          return Container(
            padding: const EdgeInsets.all(13),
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
                        tx['title']?.toString() ?? 'Transaksi',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.2,
                        ),
                      ),
                      Text(
                        tx['subtitle']?.toString() ?? '-',
                        style: const TextStyle(
                          fontSize: 11.6,
                          color: AppColors.textSecondary,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if ((tx['created_at'] ?? '').toString().isNotEmpty)
                        Text(
                          formatDepartureTime(tx['created_at']),
                          style: const TextStyle(
                            fontSize: 10.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '${amount > 0 ? '+' : ''}${formatRupiah(amount)}',
                      style: TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 13.5,
                        color: color,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        status.toUpperCase(),
                        style: TextStyle(
                          fontSize: 9.2,
                          fontWeight: FontWeight.w800,
                          color: color,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildCommissionTab(
    ({
      int tripCount,
      double totalGross,
      double totalCommission,
      double totalTips,
      double totalNet,
    }) sum,
  ) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
      children: [
        // Pembagian Komisi Jelas (Travel 15% -> Driver 85%)
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: AppColors.goGreenSoft,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: AppColors.goGreen.withValues(alpha: 0.4),
            ),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Pembagian Komisi Transparan',
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  fontSize: 14,
                  color: AppColors.goGreenDark,
                ),
              ),
              SizedBox(height: 6),
              Text(
                '• Travel & Paket: Platform 15% → Mitra Driver 85%\n'
                '• Tronton / Kargo Penuh B2B: Platform 10% → Mitra Driver 90%\n'
                '• Tip Pelanggan: 100% milik Mitra Driver (0% potongan)',
                style: TextStyle(fontSize: 12, height: 1.45),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.cardBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _kvRow('Total Order (${sum.tripCount} Trip)',
                  formatRupiah(sum.totalGross)),
              _kvRow('Total Potongan Komisi',
                  '-${formatRupiah(sum.totalCommission)}'),
              _kvRow('Total Tip Pelanggan (0% Komisi)',
                  '+${formatRupiah(sum.totalTips)}'),
              const Divider(height: 16),
              _kvRow('Total Hasil Bersih Mitra', formatRupiah(sum.totalNet)),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: _exportingPdf ? null : _exportMonthlyStatementPdf,
                icon: const Icon(Icons.picture_as_pdf_rounded, size: 18),
                label: Text(
                  _exportingPdf
                      ? 'Menyusun PDF...'
                      : 'Cetak Laporan Bulanan (PDF A4)',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        ..._commissionOrders.map((o) {
          final oid = (o['id'] ?? '').toString();
          final shortId = oid.length > 8 ? oid.substring(0, 8) : oid;
          final price = (o['total_price'] as num?)?.toDouble() ?? 0;
          final desc = (o['item_description'] ?? '').toString();
          final tip = _parseOrderTip(desc).clamp(0.0, price);
          final fare = (price - tip).clamp(0.0, double.infinity);
          final rate = _commissionRateForOrder(o);
          final commPct = (rate * 100).round();
          final driverPct = 100 - commPct;
          final comm = (fare * rate).roundToDouble();
          final net = fare - comm + tip;

          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppColors.cardBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Trip #$shortId • ${_parsePaymentMethod(desc)}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                    Text(
                      'Driver $driverPct%',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: AppColors.goGreenDark,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                _kvRow('Tarif Kotor', formatRupiah(fare)),
                _kvRow('Komisi ($commPct%)', '-${formatRupiah(comm)}'),
                if (tip > 0) _kvRow('Tip (100% Driver)', '+${formatRupiah(tip)}'),
                _kvRow('Hasil Bersih', formatRupiah(net)),
              ],
            ),
          );
        }),
      ],
    );
  }

  Widget _buildBonusScoreBpjsTab(
    ({
      int tripCount,
      double totalGross,
      double totalCommission,
      double totalTips,
      double totalNet,
    }) sum,
  ) {
    final trips = sum.tripCount;
    final bonus5Progress = (trips / 5).clamp(0.0, 1.0);
    final bonus8Progress = (trips / 8).clamp(0.0, 1.0);
    final financialScore =
        ((_ratingAvg * 14) + (trips.clamp(0, 10) * 3)).round().clamp(55, 99);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
      children: [
        // Skor Keuangan Mitra
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [AppColors.darkInk, Color(0xFF1E293B)],
            ),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Row(
            children: [
              Container(
                width: 66,
                height: 66,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.goGreenGlow, width: 4),
                ),
                child: Center(
                  child: Text(
                    '$financialScore',
                    style: const TextStyle(
                      color: AppColors.goGreenGlow,
                      fontWeight: FontWeight.w900,
                      fontSize: 22,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Skor Keuangan & Performa Mitra',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      financialScore >= 85
                          ? 'Sangat Baik! Potensi bonus mingguan Rp 350.000 & prioritas order B2B.'
                          : 'Terus tingkatkan trip selesai & rating untuk membuka bonus mingguan.',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11.6,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Insentif & Bonus Harian
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.cardBorder),
            boxShadow: softCardShadow(),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.emoji_events_rounded,
                      color: AppColors.goOrange, size: 21),
                  SizedBox(width: 8),
                  Text(
                    'Insentif & Bonus Harian Mitra',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _bonusProgressTile(
                title: 'Target 5 Trip → Bonus Rp 50.000',
                subtitle: 'Progres saat ini: $trips / 5 Trip',
                progress: bonus5Progress,
              ),
              const SizedBox(height: 10),
              _bonusProgressTile(
                title: 'Target 8 Trip → Bonus Rp 100.000',
                subtitle: 'Progres saat ini: $trips / 8 Trip',
                progress: bonus8Progress,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // BPJS Ketenagakerjaan & Asuransi Driver
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: _bpjsActive ? AppColors.goGreen : AppColors.cardBorder,
            ),
            boxShadow: softCardShadow(),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: AppColors.goGreenSoft,
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: const Icon(
                      Icons.health_and_safety_rounded,
                      color: AppColors.goGreenDark,
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'BPJS Ketenagakerjaan & Asuransi Driver',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13.6,
                          ),
                        ),
                        Text(
                          'Perlindungan JKK (Kecelakaan Kerja) + JKM • Mulai Rp 16.800/bln',
                          style: TextStyle(
                            fontSize: 11.4,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: _bpjsActive,
                    activeTrackColor: AppColors.goGreen,
                    onChanged: (v) => setState(() => _bpjsActive = v),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: _bpjsActive
                      ? AppColors.goGreenSoft
                      : AppColors.surfaceBg,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _bpjsActive
                      ? 'Status: TERLINDUNGI ✓ — Biaya perawatan kecelakaan di jalan tanpa batas plafon sesuai standar BPJS Ketenagakerjaan (BPU).'
                      : 'Aktifkan autodebet iuran BPJS Ketenagakerjaan dari dompet mitra agar setiap perjalanan Anda terlindungi.',
                  style: TextStyle(
                    fontSize: 11.6,
                    fontWeight: FontWeight.w600,
                    color: _bpjsActive
                        ? AppColors.goGreenDark
                        : AppColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _bonusProgressTile({
    required String title,
    required String subtitle,
    required double progress,
  }) {
    final achieved = progress >= 1.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
            ),
            Text(
              achieved ? 'TERCAPAI ✓' : '${(progress * 100).round()}%',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 11.5,
                color: achieved ? AppColors.goGreenDark : AppColors.goOrange,
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          subtitle,
          style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
        ),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 7,
            backgroundColor: AppColors.surfaceBg,
            color: achieved ? AppColors.goGreen : AppColors.goOrange,
          ),
        ),
      ],
    );
  }
}
