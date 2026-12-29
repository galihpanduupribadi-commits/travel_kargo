import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app_theme.dart';
import 'format_utils.dart';

/// Halaman Tagihan & Invoice Komisi Mitra (Non-Escrow / Kepatuhan PBI 20/6/2018):
/// - Pembayaran layanan dilakukan langsung dari pelanggan ke mitra
///   (Tunai / QRIS Mitra / Rekening atas nama Mitra).
/// - Aplikasi hanya mencatat status pembayaran ("dibayar") & TIDAK memegang dana/saldo.
/// - Komisi jasa aplikasi platform 15% ditagihkan melalui Invoice Komisi per periode
///   ke rekening resmi PT Laju Teknologi Transportasi.
/// - Mendukung ekspor & cetak PDF Invoice Komisi.
class DriverCommissionInvoiceScreen extends StatefulWidget {
  const DriverCommissionInvoiceScreen({super.key});

  @override
  State<DriverCommissionInvoiceScreen> createState() =>
      _DriverCommissionInvoiceScreenState();
}

class _DriverCommissionInvoiceScreenState
    extends State<DriverCommissionInvoiceScreen>
    with SingleTickerProviderStateMixin {
  final _supabase = Supabase.instance.client;
  late final TabController _tabController;

  bool _loading = true;
  bool _exportingPdf = false;
  List<Map<String, dynamic>> _invoices = [];
  List<Map<String, dynamic>> _orders = [];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _loadData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() => _loading = true);
    final uid = _supabase.auth.currentUser?.id;
    if (uid == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }

    try {
      List<Map<String, dynamic>> invoices = [];
      try {
        final invRows = await _supabase
            .from('commission_invoices')
            .select()
            .eq('mitra_id', uid)
            .order('created_at', ascending: false)
            .limit(40);
        invoices = (invRows as List<dynamic>)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      } catch (_) {}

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

      List<Map<String, dynamic>> orders = [];
      if (tripMap.isNotEmpty) {
        try {
          final orderRows = await _supabase
              .from('orders')
              .select()
              .inFilter('trip_id', tripMap.keys.toList())
              .order('id', ascending: false)
              .limit(50);
          orders = (orderRows as List<dynamic>).map((e) {
            final m = Map<String, dynamic>.from(e as Map);
            final trip = tripMap[m['trip_id']?.toString() ?? ''];
            if (trip != null) {
              m['origin_city'] = trip['origin_city'];
              m['dest_city'] = trip['dest_city'];
            }
            return m;
          }).toList();
        } catch (_) {}
      }

      if (!mounted) return;
      setState(() {
        _invoices = invoices;
        _orders = orders;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memuat tagihan komisi: $e')),
      );
    }
  }

  ({
    int completedCount,
    double totalDirectRevenue,
    double unpaidInvoiceTotal,
    double estimatedUnbilledCommission,
  }) _summary() {
    final completed = _orders.where((o) {
      final st = (o['status'] ?? '').toString().toLowerCase();
      return st == 'completed' || st == 'finished' || st == 'done' || st == 'selesai';
    }).toList();

    final directRev = completed.fold<double>(
      0,
      (sum, o) => sum + ((o['total_price'] as num?)?.toDouble() ?? 0),
    );
    final unpaidTotal = _invoices
        .where((i) {
          final st = (i['status'] ?? 'unpaid').toString().toLowerCase();
          return st == 'unpaid' || st == 'overdue';
        })
        .fold<double>(
          0,
          (sum, i) => sum + ((i['commission_amount'] as num?)?.toDouble() ?? 0),
        );
    final estComm = (directRev * 0.15).ceilToDouble();

    return (
      completedCount: completed.length,
      totalDirectRevenue: directRev,
      unpaidInvoiceTotal: unpaidTotal,
      estimatedUnbilledCommission: estComm,
    );
  }

  Future<void> _exportInvoicePdf({Map<String, dynamic>? singleInvoice}) async {
    setState(() => _exportingPdf = true);
    try {
      final sum = _summary();
      final mitraName =
          (_supabase.auth.currentUser?.userMetadata?['full_name'] ??
                  'Mitra Operator / Pengemudi')
              .toString();
      final now = DateTime.now();

      final pdf = pw.Document();
      pdf.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(28),
          build: (_) {
            if (singleInvoice != null) {
              final invNo = (singleInvoice['invoice_number'] ?? '-').toString();
              final ratePct =
                  (((singleInvoice['commission_rate'] as num?) ?? 0.15) * 100)
                      .round();
              return [
                pw.Text(
                  'INVOICE JASA APLIKASI PLATFORM (KOMISI $ratePct%)',
                  style: pw.TextStyle(
                    fontSize: 16,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.SizedBox(height: 4),
                pw.Text(
                  'PT Laju Teknologi Transportasi — Penyelenggara Sistem Elektronik (Fasilitator)',
                  style: const pw.TextStyle(fontSize: 10),
                ),
                pw.Divider(height: 20),
                pw.TableHelper.fromTextArray(
                  headers: const ['Keterangan', 'Detail'],
                  data: [
                    ['Nomor Invoice', invNo],
                    ['Tagihan Kepada (Mitra)', mitraName],
                    [
                      'Periode Layanan',
                      '${singleInvoice['period_start'] ?? '-'} s/d ${singleInvoice['period_end'] ?? '-'}',
                    ],
                    [
                      'Jumlah Pesanan Selesai',
                      '${singleInvoice['order_count'] ?? 0} pesanan',
                    ],
                    [
                      'Omzet Bruto (Diterima Langsung Mitra)',
                      formatRupiah(singleInvoice['gross_order_total']),
                    ],
                    [
                      'Tagihan Komisi Platform ($ratePct%)',
                      formatRupiah(singleInvoice['commission_amount']),
                    ],
                    [
                      'Jatuh Tempo',
                      (singleInvoice['due_date'] ?? '-').toString(),
                    ],
                    [
                      'Status Pembayaran Invoice',
                      (singleInvoice['status'] ?? 'unpaid')
                          .toString()
                          .toUpperCase(),
                    ],
                  ],
                ),
                pw.SizedBox(height: 16),
                pw.Text(
                  'Catatan Kepatuhan: Pembayaran jasa angkutan dilakukan langsung oleh pelanggan kepada Mitra (Tunai / QRIS Mitra / Rekening Mitra). Invoice ini merupakan tagihan jasa penggunaan platform teknologi PT Laju Teknologi Transportasi, bukan dana titipan atau uang elektronik.',
                  style: const pw.TextStyle(fontSize: 9.5),
                ),
              ];
            }

            return [
              pw.Text(
                'REKAP TAGIHAN KOMISI MITRA (15%)',
                style: pw.TextStyle(
                  fontSize: 17,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.SizedBox(height: 4),
              pw.Text(
                'PT Laju Teknologi Transportasi • Mitra: $mitraName • Dicetak: ${now.day}/${now.month}/${now.year}',
                style: const pw.TextStyle(fontSize: 10),
              ),
              pw.Divider(height: 18),
              pw.TableHelper.fromTextArray(
                headers: const ['Ringkasan', 'Nilai'],
                data: [
                  ['Pesanan Selesai (Bayar Langsung ke Mitra)', '${sum.completedCount} order'],
                  ['Total Omzet Diterima Langsung Mitra', formatRupiah(sum.totalDirectRevenue)],
                  ['Total Invoice Komisi Belum Dibayar', formatRupiah(sum.unpaidInvoiceTotal)],
                  ['Estimasi Komisi Periode Berjalan (15%)', formatRupiah(sum.estimatedUnbilledCommission)],
                ],
              ),
              pw.SizedBox(height: 14),
              pw.Text(
                'Daftar Invoice Komisi',
                style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
              ),
              pw.SizedBox(height: 6),
              pw.TableHelper.fromTextArray(
                headers: const ['No. Invoice', 'Periode', 'Order', 'Komisi 15%', 'Status'],
                data: _invoices.isEmpty
                    ? const [['Belum ada invoice diterbitkan', '-', '0', 'Rp 0', '-']]
                    : _invoices.map((inv) {
                        return [
                          (inv['invoice_number'] ?? '-').toString(),
                          '${inv['period_start'] ?? '-'} - ${inv['period_end'] ?? '-'}',
                          '${inv['order_count'] ?? 0}',
                          formatRupiah(inv['commission_amount']),
                          (inv['status'] ?? 'unpaid').toString().toUpperCase(),
                        ];
                      }).toList(),
              ),
            ];
          },
        ),
      );

      final Uint8List bytes = await pdf.save();
      final name = singleInvoice != null
          ? 'Invoice_${singleInvoice['invoice_number'] ?? 'Komisi'}.pdf'
          : 'Rekap_Invoice_Komisi_${now.year}_${now.month}.pdf';
      await Printing.layoutPdf(onLayout: (_) async => bytes, name: name);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal mengekspor invoice PDF: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _exportingPdf = false);
    }
  }

  Future<void> _markDirectPaid(Map<String, dynamic> order) async {
    final orderId = (order['id'] ?? '').toString();
    if (orderId.isEmpty) return;

    String selectedMethod = (order['payment_method'] ?? 'Tunai').toString();
    const methods = ['Tunai', 'QRIS Mitra', 'Transfer Rekening Mitra', 'COD'];
    if (!methods.contains(selectedMethod)) selectedMethod = 'Tunai';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Catat Pembayaran Diterima Mitra'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Pembayaran diterima langsung oleh Anda (bukan melalui rekening platform). Pilih metode yang dibayarkan pelanggan:',
                style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: methods.map((m) {
                  return ChoiceChip(
                    label: Text(m, style: const TextStyle(fontSize: 12)),
                    selected: selectedMethod == m,
                    onSelected: (_) => setD(() => selectedMethod = m),
                  );
                }).toList(),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Tandai Dibayar'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;

    try {
      await _supabase.rpc(
        'mark_order_direct_paid',
        params: {'p_order_id': orderId, 'p_payment_method': selectedMethod},
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Status pembayaran dicatat DIBAYAR ($selectedMethod).'),
          backgroundColor: AppColors.goGreenDark,
        ),
      );
      await _loadData();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal mencatat status bayar: $e'),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final sum = _summary();

    return Scaffold(
      backgroundColor: AppColors.surfaceBg,
      appBar: AppBar(
        title: const Text('Tagihan & Invoice Komisi'),
        actions: [
          IconButton(
            tooltip: 'Ekspor Rekap Invoice (PDF)',
            icon: const Icon(Icons.picture_as_pdf_rounded),
            onPressed: _exportingPdf ? null : () => _exportInvoicePdf(),
          ),
          IconButton(
            tooltip: 'Muat Ulang',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loadData,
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
                    child: _buildHeaderCard(sum),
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
                      dividerColor: Colors.transparent,
                      tabs: const [
                        Tab(text: 'Invoice 15%'),
                        Tab(text: 'Order & Bayar'),
                        Tab(text: 'Ketentuan'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: TabBarView(
                      controller: _tabController,
                      children: [
                        _buildInvoicesTab(),
                        _buildOrdersPaymentTab(),
                        _buildComplianceInfoTab(),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildHeaderCard(
    ({
      int completedCount,
      double totalDirectRevenue,
      double unpaidInvoiceTotal,
      double estimatedUnbilledCommission,
    }) sum,
  ) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.darkInk, AppColors.goBlueDark],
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
                'Tagihan Komisi Belum Dibayar',
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.goGreenGlow.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Text(
                  'Komisi 15% • Non-Escrow',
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
            formatRupiah(sum.unpaidInvoiceTotal),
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
                        'Omzet Langsung Mitra',
                        style: TextStyle(color: Colors.white70, fontSize: 10.5),
                      ),
                      Text(
                        formatRupiah(sum.totalDirectRevenue),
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
                        'Estimasi Komisi 15%',
                        style: TextStyle(color: Colors.white70, fontSize: 10.5),
                      ),
                      Text(
                        formatRupiah(sum.estimatedUnbilledCommission),
                        style: const TextStyle(
                          color: Colors.white,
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

  Widget _buildInvoicesTab() {
    if (_invoices.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.cardBorder),
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Belum Ada Invoice Komisi Diterbitkan',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                ),
                SizedBox(height: 6),
                Text(
                  'Invoice jasa aplikasi platform (komisi 15%) diterbitkan berkala oleh PT Laju Teknologi Transportasi berdasarkan pesanan selesai yang telah dibayarkan langsung oleh pelanggan kepada Anda.',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textSecondary,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: _invoices.length,
      itemBuilder: (context, idx) {
        final inv = _invoices[idx];
        final st = (inv['status'] ?? 'unpaid').toString().toLowerCase();
        final isPaid = st == 'paid';
        final badgeColor = isPaid
            ? AppColors.goGreenDark
            : (st == 'overdue' ? AppColors.danger : AppColors.goOrange);

        return Container(
          margin: const EdgeInsets.only(bottom: 12),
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
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      (inv['invoice_number'] ?? '-').toString(),
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: badgeColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      isPaid ? 'LUNAS' : (st == 'overdue' ? 'JATUH TEMPO' : 'BELUM DIBAYAR'),
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: badgeColor,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Periode: ${inv['period_start'] ?? '-'} s/d ${inv['period_end'] ?? '-'} • ${inv['order_count'] ?? 0} order',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Omzet: ${formatRupiah(inv['gross_order_total'])}',
                    style: const TextStyle(fontSize: 12.2),
                  ),
                  Text(
                    'Komisi 15%: ${formatRupiah(inv['commission_amount'])}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 13.5,
                      color: AppColors.goBlueDark,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Jatuh tempo: ${inv['due_date'] ?? '-'}',
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _exportingPdf
                          ? null
                          : () => _exportInvoicePdf(singleInvoice: inv),
                      icon: const Icon(Icons.picture_as_pdf_rounded, size: 17),
                      label: const Text('Ekspor PDF'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        final text =
                            'Invoice ${inv['invoice_number']} | Periode ${inv['period_start']} - ${inv['period_end']} | Komisi 15%: ${formatRupiah(inv['commission_amount'])} | Jatuh Tempo: ${inv['due_date']}';
                        Clipboard.setData(ClipboardData(text: text));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Detail invoice disalin ke clipboard.'),
                          ),
                        );
                      },
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: const Text('Salin Detail'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildOrdersPaymentTab() {
    if (_orders.isEmpty) {
      return const Center(
        child: Text(
          'Belum ada riwayat order.',
          style: TextStyle(color: AppColors.textSecondary),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: _orders.length,
      itemBuilder: (context, idx) {
        final o = _orders[idx];
        final oid = (o['id'] ?? '').toString();
        final shortId = oid.length > 8 ? oid.substring(0, 8) : oid;
        final isPaid =
            (o['payment_status'] ?? 'unpaid').toString().toLowerCase() == 'paid';
        final payMethod = (o['payment_method'] ?? 'Tunai').toString();
        final price = (o['total_price'] as num?)?.toDouble() ?? 0;
        final comm = (price * 0.15).ceilToDouble();

        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(14),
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
                    'Order #$shortId • ${o['origin_city'] ?? '-'} → ${o['dest_city'] ?? '-'}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13.2,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: (isPaid ? AppColors.goGreenDark : AppColors.goOrange)
                          .withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      isPaid ? 'DIBAYAR ($payMethod)' : 'BELUM DIBAYAR',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: isPaid ? AppColors.goGreenDark : AppColors.goOrange,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Tarif Mitra: ${formatRupiah(price)}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
                    ),
                  ),
                  Text(
                    'Komisi 15%: ${formatRupiah(comm)}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
              if (!isPaid) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.tonalIcon(
                    onPressed: () => _markDirectPaid(o),
                    icon: const Icon(Icons.check_circle_outline_rounded, size: 16),
                    label: const Text('Catat Sudah Dibayar ke Mitra'),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildComplianceInfoTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.cardBorder),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Skema Pembayaran Langsung & Invoice Komisi 15%',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
              ),
              SizedBox(height: 8),
              Text(
                '1. Pelanggan membayar tarif layanan 100% langsung kepada Mitra (Tunai, QRIS atas nama Mitra, atau transfer ke rekening Mitra).\n\n'
                '2. PT Laju Teknologi Transportasi TIDAK menerima, menahan, atau menyalurkan dana pembayaran pelanggan (bukan penyelenggara uang elektronik / escrow sesuai PBI 20/6/2018).\n\n'
                '3. Aplikasi hanya mencatat status pembayaran ("dibayar") dan menerbitkan Invoice Komisi 15% per periode sebagai penghasilan jasa penyediaan aplikasi platform.\n\n'
                '4. Mitra melunasi Invoice Komisi langsung ke rekening resmi PT Laju Teknologi Transportasi sebelum tanggal jatuh tempo.',
                style: TextStyle(
                  fontSize: 12.8,
                  color: AppColors.textSecondary,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
