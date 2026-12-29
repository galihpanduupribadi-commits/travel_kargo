import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app_theme.dart';
import 'auth_screen.dart';
import 'business_rental_broadcast_screen.dart';
import 'cargo_tender_screen.dart';
import 'format_utils.dart';
import 'my_bookings_screen.dart';
import 'service_return_screen.dart';
import 'service_trips_screen.dart';
import 'tronton_bid_mode_screen.dart';

/// Shared state ringan agar pengaturan Akun Korporat, PO Number, & Subsidi Ongkir
/// langsung terhubung ke layar checkout [BookingSheet].
class CorporateB2BState {
  CorporateB2BState._();
  static final CorporateB2BState instance = CorporateB2BState._();

  bool isCorporateAccount = false;
  String companyName = 'PT Borneo Logistik Nusantara';
  String npwp = '01.234.567.8-901.000';
  double creditLimit = 50000000;
  double creditUsed = 14750000;
  String billingCycle = 'Bulanan (NET-30)';
  int poSequence = 14;

  /// Role aktif simulasi multi-user: 'admin' | 'staff' | 'finance'
  String activeRole = 'admin';

  /// Subsidi Ongkir Pelanggan Setia (persentase 0.05 / 0.10 / 0.15)
  bool loyaltySubsidyEnabled = true;
  double loyaltySubsidyRate = 0.10; // 10%
  int loyaltySubsidyCap = 250000; // maks Rp 250rb per order
  String loyaltyTier = 'Gold Korporat';

  void syncFromUser(User? user) {
    final meta = user?.userMetadata ?? const <String, dynamic>{};
    final acctType = (meta['account_type'] ?? 'individual').toString().toLowerCase();
    isCorporateAccount = acctType == 'corporate';
    final comp = (meta['company_name'] ?? '').toString().trim();
    if (comp.isNotEmpty) companyName = comp;
    final userNpwp = (meta['npwp'] ?? '').toString().trim();
    if (userNpwp.isNotEmpty) npwp = userNpwp;
    loyaltyTier = isCorporateAccount ? 'Gold Korporat' : 'Pelanggan Setia';
  }

  void resetOnLogout() {
    isCorporateAccount = false;
  }

  double get remainingCredit =>
      (creditLimit - creditUsed).clamp(0.0, double.infinity);

  String nextPoNumber() {
    final now = DateTime.now();
    final ym = '${now.year}${now.month.toString().padLeft(2, '0')}';
    return 'PO/B2B/$ym/${poSequence.toString().padLeft(3, '0')}';
  }

  void recordCorporateSpend(num amount) {
    creditUsed += amount.toDouble();
    poSequence++;
  }
}

/// Portal Bisnis (B2B) Lengkap:
/// 1. Multi-user & role (Admin + Staff Pemesan + Finance)
/// 2. Akun korporat (Billing bulanan, limit kredit, PO number)
/// 3. Repeat order / template order & Jadwal pemesanan rutin (weekly logistics)
/// 4. Laporan & dashboard (jumlah trip, biaya, per kendaraan, per pengemudi + PDF)
/// 5. API / integrasi marketplace & sistem gudang (WMS)
/// 6. Subsidi ongkir untuk pelanggan setia
class CorporateB2BScreen extends StatefulWidget {
  final int initialTab;
  final bool isStandalonePortal;

  const CorporateB2BScreen({
    super.key,
    this.initialTab = 0,
    this.isStandalonePortal = false,
  });

  @override
  State<CorporateB2BScreen> createState() => _CorporateB2BScreenState();
}

class _CorporateB2BScreenState extends State<CorporateB2BScreen>
    with SingleTickerProviderStateMixin {
  final _supabase = Supabase.instance.client;
  final _corp = CorporateB2BState.instance;
  late final TabController _tabController;

  // Multi-user team
  final List<Map<String, dynamic>> _teamMembers = [
    {
      'name': 'Budi Santoso',
      'email': 'budi.admin@borneologistik.co.id',
      'role': 'admin',
      'role_label': 'Admin Korporat',
      'limit': 'Unlimited',
    },
    {
      'name': 'Rina Oktaviani',
      'email': 'rina.ops@borneologistik.co.id',
      'role': 'staff',
      'role_label': 'Staff Pemesan',
      'limit': 'Maks Rp 5.000.000/order',
    },
    {
      'name': 'Darmawan Putra',
      'email': 'finance@borneologistik.co.id',
      'role': 'finance',
      'role_label': 'Finance / Approver',
      'limit': 'Approval PO & Invoice',
    },
  ];

  // Repeat order / template order
  final List<Map<String, dynamic>> _templates = [
    {
      'id': 'TPL-01',
      'name': 'Distribusi Stok Gudang → Cabang Banjarmasin',
      'origin': 'Gudang Pusat Palangka Raya',
      'dest': 'Cabang Banjarmasin (3 Titik Drop)',
      'mode': 'truk',
      'vehicle_label': 'Truk Sedang (5 Ton)',
      'load': '3,8 Ton • 11 m³ • Palet Sembako',
      'price': 1650000,
      'schedule': 'Setiap Senin & Kamis • 07:00',
    },
    {
      'id': 'TPL-02',
      'name': 'Suplai Material Proyek Tronton Sampit',
      'origin': 'Depo Baja Km 12 Palangka Raya',
      'dest': 'Site Proyek Industri Sampit',
      'mode': 'tronton',
      'vehicle_label': 'Tronton (25 Ton)',
      'load': '21 Ton • 36 m³ • Besi & Semen',
      'price': 6400000,
      'schedule': 'Setiap Rabu • 06:00',
    },
    {
      'id': 'TPL-03',
      'name': 'Antar-Jemput Tim Lapangan (HiAce)',
      'origin': 'Kantor Pusat Jl. Tjilik Riwut',
      'dest': 'Bandara / Site Pulang Pisau (PP)',
      'mode': 'penumpang',
      'vehicle_label': 'HiAce Commuter (10 Kursi)',
      'load': '8 Penumpang • 6 Koper Alat Survey',
      'price': 1350000,
      'schedule': 'Setiap Jumat • 08:00',
    },
  ];

  // Weekly recurring logistics
  final List<Map<String, dynamic>> _weeklySchedules = [
    {
      'id': 'WK-01',
      'title': 'Pengiriman Restock Restoran & Gudang',
      'days': ['Sen', 'Rab', 'Jum'],
      'time': '06:30',
      'vehicle': 'Pick Up (1,5 Ton)',
      'route': 'Gudang Kahayan → 4 Outlet Kota',
      'active': true,
    },
    {
      'id': 'WK-02',
      'title': 'Angkutan Material Rutin Proyek',
      'days': ['Sel', 'Kam', 'Sab'],
      'time': '07:00',
      'vehicle': 'Dump Truck (12 Ton)',
      'route': 'Quarry Tangkiling → Proyek Km 10',
      'active': true,
    },
  ];

  // Reports loaded from Supabase orders
  bool _loadingReport = true;
  List<Map<String, dynamic>> _reportOrders = [];
  bool _exportingPdf = false;

  // API & WMS integration state
  String _apiKey = 'tk_live_98a4f21c8e70b3d4c19a7e5520f9b4e1';
  final _webhookCtrl = TextEditingController(
    text: 'https://wms.borneologistik.co.id/api/webhooks/travel-kargo',
  );
  final Map<String, bool> _connectors = {
    'Tokopedia / Shopee Seller Fulfillment': true,
    'Odoo / SAP ERP Auto-PO Sync': true,
    'Accurate / Jurnal e-Faktur Sync': false,
    'Custom Warehouse (WMS REST Webhook)': true,
  };
  String? _lastWebhookTestResult;

  // Loyalty subsidy tiers
  final List<Map<String, dynamic>> _subsidyTiers = [
    {
      'tier': 'Silver',
      'min_trips': 5,
      'rate': 0.05,
      'cap': 100000,
      'desc': 'Subsidi ongkir 5% (maks Rp 100rb/order) • Pelanggan aktif',
    },
    {
      'tier': 'Gold Korporat',
      'min_trips': 15,
      'rate': 0.10,
      'cap': 250000,
      'desc': 'Subsidi ongkir 10% (maks Rp 250rb/order) + prioritas armada',
    },
    {
      'tier': 'Platinum B2B',
      'min_trips': 40,
      'rate': 0.15,
      'cap': 500000,
      'desc': 'Subsidi ongkir 15% (maks Rp 500rb/order) + gratis multi-stop',
    },
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 6,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 5),
    );
    _loadReportData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _webhookCtrl.dispose();
    super.dispose();
  }

  bool get _isAdmin => _corp.activeRole == 'admin';

  Future<void> _loadReportData() async {
    setState(() => _loadingReport = true);
    final uid = _supabase.auth.currentUser?.id;
    if (uid == null) {
      if (mounted) setState(() => _loadingReport = false);
      return;
    }

    try {
      final rows = await _supabase
          .from('orders')
          .select()
          .eq('customer_id', uid)
          .order('id', ascending: false)
          .limit(60);

      final orders = (rows as List<dynamic>)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();

      final tripIds = orders
          .map((o) => o['trip_id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();

      if (tripIds.isNotEmpty) {
        try {
          final trips = await _supabase
              .from('trips')
              .select(
                'id, driver_id, origin_city, dest_city, vehicles(vehicle_type, vehicle_name)',
              )
              .inFilter('id', tripIds);

          final tripMap = <String, Map<String, dynamic>>{};
          final driverIds = <String>{};
          for (final t in (trips as List<dynamic>)) {
            final tm = Map<String, dynamic>.from(t as Map);
            final tid = tm['id']?.toString() ?? '';
            if (tid.isNotEmpty) tripMap[tid] = tm;
            final did = tm['driver_id']?.toString() ?? '';
            if (did.isNotEmpty) driverIds.add(did);
          }

          final driverMap = <String, String>{};
          if (driverIds.isNotEmpty) {
            try {
              final users = await _supabase
                  .from('users')
                  .select('id, full_name')
                  .inFilter('id', driverIds.toList());
              for (final u in (users as List<dynamic>)) {
                final um = Map<String, dynamic>.from(u as Map);
                driverMap[um['id'].toString()] =
                    (um['full_name'] ?? 'Mitra Pengemudi').toString();
              }
            } catch (_) {}
          }

          for (final o in orders) {
            final t = tripMap[o['trip_id']?.toString() ?? ''];
            if (t != null) {
              final veh = t['vehicles'] is Map ? t['vehicles'] as Map : null;
              o['vehicle_type'] = veh?['vehicle_type'] ?? 'mpv';
              o['vehicle_name'] = veh?['vehicle_name'] ?? 'Armada';
              o['driver_name'] =
                  driverMap[t['driver_id']?.toString() ?? ''] ?? 'Mitra Sopir';
            }
          }
        } catch (_) {}
      }

      if (!mounted) return;
      setState(() {
        _reportOrders = orders;
        _loadingReport = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingReport = false);
    }
  }

  Future<void> _triggerRepeatOrder(Map<String, dynamic> tpl) async {
    final poNum = _corp.nextPoNumber();
    final price = (tpl['price'] as num? ?? 0).toDouble();
    final subsidy = _corp.loyaltySubsidyEnabled
        ? math.min(
            (price * _corp.loyaltySubsidyRate).round(),
            _corp.loyaltySubsidyCap,
          )
        : 0;
    final netPrice = (price - subsidy).clamp(0, double.infinity).round();

    final jobId =
        'B2B-${DateTime.now().millisecondsSinceEpoch.toString().substring(8)}';
    final payload = {
      'id': jobId,
      'mode': tpl['mode'] ?? 'truk',
      'title': '[Repeat B2B • $poNum] ${tpl['name']}',
      'origin': tpl['origin'],
      'dest': tpl['dest'],
      'distance_km': 4.8,
      'load_spec': '${tpl['load']} • ${tpl['vehicle_label']}',
      'price': netPrice,
      'payment': 'Billing Bulanan ($poNum)',
      'status': 'open',
      'customer': _corp.companyName,
      'created_label': 'Repeat Order',
    };

    try {
      final ch = _supabase.channel('logistics-job-pool');
      final ready = Completer<void>();
      ch.subscribe((status, [_]) {
        if (status == RealtimeSubscribeStatus.subscribed && !ready.isCompleted) {
          ready.complete();
        }
      });
      await ready.future.timeout(const Duration(seconds: 2), onTimeout: () {});
      await ch.sendBroadcastMessage(event: 'new_job', payload: payload);
      await _supabase.removeChannel(ch);
    } catch (_) {}

    setState(() {
      _corp.recordCorporateSpend(netPrice);
    });

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Repeat Order $poNum dikirim ke Job Pool (${formatRupiah(netPrice)}${subsidy > 0 ? ', hemat subsidi ${formatRupiah(subsidy)}' : ''})!',
        ),
        backgroundColor: AppColors.goGreenDark,
      ),
    );
  }

  Future<void> _showAddMemberDialog() async {
    if (!_isAdmin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Hanya Admin Korporat yang dapat menambah anggota tim.'),
        ),
      );
      return;
    }
    final nameCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    String role = 'staff';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Tambah Anggota Tim B2B'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'Nama Lengkap'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: emailCtrl,
                decoration: const InputDecoration(labelText: 'Email Perusahaan'),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: role,
                decoration: const InputDecoration(labelText: 'Peran (Role)'),
                items: const [
                  DropdownMenuItem(value: 'staff', child: Text('Staff Pemesan')),
                  DropdownMenuItem(
                    value: 'finance',
                    child: Text('Finance / Approver'),
                  ),
                  DropdownMenuItem(value: 'admin', child: Text('Admin Korporat')),
                ],
                onChanged: (v) {
                  if (v != null) setD(() => role = v);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () {
                if (nameCtrl.text.trim().isEmpty) return;
                Navigator.pop(ctx, true);
              },
              child: const Text('Simpan'),
            ),
          ],
        ),
      ),
    );

    if (ok == true && mounted) {
      setState(() {
        _teamMembers.add({
          'name': nameCtrl.text.trim(),
          'email': emailCtrl.text.trim().isEmpty
              ? '${nameCtrl.text.trim().toLowerCase().replaceAll(' ', '.')}@corp.co.id'
              : emailCtrl.text.trim(),
          'role': role,
          'role_label': role == 'admin'
              ? 'Admin Korporat'
              : (role == 'finance' ? 'Finance / Approver' : 'Staff Pemesan'),
          'limit': role == 'admin'
              ? 'Unlimited'
              : (role == 'finance'
                  ? 'Approval PO & Invoice'
                  : 'Maks Rp 5.000.000/order'),
        });
      });
    }
    nameCtrl.dispose();
    emailCtrl.dispose();
  }

  Future<void> _showEditCorporateDialog() async {
    final compCtrl = TextEditingController(text: _corp.companyName);
    final npwpCtrl = TextEditingController(text: _corp.npwp);
    final limitCtrl = TextEditingController(
      text: _corp.creditLimit.round().toString(),
    );
    String cycle = _corp.billingCycle;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Pengaturan Akun Korporat'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: compCtrl,
                  decoration: const InputDecoration(labelText: 'Nama Perusahaan'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: npwpCtrl,
                  decoration: const InputDecoration(labelText: 'NPWP Perusahaan'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: limitCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Limit Kredit Bulanan (Rp)',
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: cycle,
                  decoration: const InputDecoration(labelText: 'Siklus Billing'),
                  items: const [
                    DropdownMenuItem(
                      value: 'Bulanan (NET-30)',
                      child: Text('Bulanan (NET-30)'),
                    ),
                    DropdownMenuItem(
                      value: '2 Mingguan (NET-14)',
                      child: Text('2 Mingguan (NET-14)'),
                    ),
                    DropdownMenuItem(
                      value: 'Korporat VIP (NET-45)',
                      child: Text('Korporat VIP (NET-45)'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) setD(() => cycle = v);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Simpan'),
            ),
          ],
        ),
      ),
    );

    if (ok == true && mounted) {
      setState(() {
        if (compCtrl.text.trim().isNotEmpty) {
          _corp.companyName = compCtrl.text.trim();
        }
        if (npwpCtrl.text.trim().isNotEmpty) _corp.npwp = npwpCtrl.text.trim();
        final parsed = double.tryParse(
          limitCtrl.text.replaceAll(RegExp(r'[^0-9]'), ''),
        );
        if (parsed != null && parsed >= 1000000) _corp.creditLimit = parsed;
        _corp.billingCycle = cycle;
      });
    }
    compCtrl.dispose();
    npwpCtrl.dispose();
    limitCtrl.dispose();
  }

  Future<void> _showAddWeeklyScheduleDialog() async {
    final titleCtrl = TextEditingController();
    final routeCtrl = TextEditingController();
    final timeCtrl = TextEditingController(text: '07:00');
    String veh = 'Truk Sedang (5 Ton)';
    final selectedDays = <String>{'Sen', 'Kam'};

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Tambah Jadwal Rutin Mingguan'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nama Jadwal Rutin',
                    hintText: 'Contoh: Kirim Stok Mingguan Gudang B',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: routeCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Rute (Asal → Tujuan)',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: timeCtrl,
                  decoration: const InputDecoration(labelText: 'Jam Muat'),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: veh,
                  decoration: const InputDecoration(labelText: 'Jenis Armada'),
                  items: const [
                    DropdownMenuItem(
                      value: 'Pick Up (1,5 Ton)',
                      child: Text('Pick Up (1,5 Ton)'),
                    ),
                    DropdownMenuItem(
                      value: 'Truk Sedang (5 Ton)',
                      child: Text('Truk Sedang (5 Ton)'),
                    ),
                    DropdownMenuItem(
                      value: 'Dump Truck (12 Ton)',
                      child: Text('Dump Truck (12 Ton)'),
                    ),
                    DropdownMenuItem(
                      value: 'Tronton (25 Ton)',
                      child: Text('Tronton (25 Ton)'),
                    ),
                    DropdownMenuItem(
                      value: 'HiAce Commuter',
                      child: Text('HiAce Commuter'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) setD(() => veh = v);
                  },
                ),
                const SizedBox(height: 12),
                const Text(
                  'Pilih Hari Pengulangan:',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: const ['Sen', 'Sel', 'Rab', 'Kam', 'Jum', 'Sab', 'Min']
                      .map((d) {
                    return FilterChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(d),
                      selected: selectedDays.contains(d),
                      onSelected: (sel) => setD(() {
                        if (sel) {
                          selectedDays.add(d);
                        } else if (selectedDays.length > 1) {
                          selectedDays.remove(d);
                        }
                      }),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () {
                if (titleCtrl.text.trim().isEmpty) return;
                Navigator.pop(ctx, true);
              },
              child: const Text('Simpan Jadwal'),
            ),
          ],
        ),
      ),
    );

    if (ok == true && mounted) {
      setState(() {
        _weeklySchedules.insert(0, {
          'id': 'WK-${_weeklySchedules.length + 1}',
          'title': titleCtrl.text.trim(),
          'days': selectedDays.toList(),
          'time': timeCtrl.text.trim(),
          'vehicle': veh,
          'route': routeCtrl.text.trim().isEmpty
              ? 'Gudang Pusat → Cabang'
              : routeCtrl.text.trim(),
          'active': true,
        });
      });
    }
    titleCtrl.dispose();
    routeCtrl.dispose();
    timeCtrl.dispose();
  }

  Future<void> _exportCorporateReportPdf(
    int totalTrips,
    double totalCost,
    Map<String, _AggMetric> byVehicle,
    Map<String, _AggMetric> byDriver,
  ) async {
    setState(() => _exportingPdf = true);
    try {
      final pdf = pw.Document();
      pdf.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(28),
          build: (ctx) => [
            pw.Text(
              'LAPORAN LOGISTIK KORPORAT (B2B)',
              style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 4),
            pw.Text('${_corp.companyName} • NPWP: ${_corp.npwp}'),
            pw.Text(
              'Billing: ${_corp.billingCycle} • Limit Kredit: ${formatRupiah(_corp.creditLimit)}',
              style: const pw.TextStyle(fontSize: 10),
            ),
            pw.Divider(height: 20),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text('Total Trip: $totalTrips'),
                pw.Text('Total Biaya: ${formatRupiah(totalCost)}'),
                pw.Text(
                  'Rata-rata/Trip: ${formatRupiah(totalTrips > 0 ? totalCost / totalTrips : 0)}',
                ),
              ],
            ),
            pw.SizedBox(height: 16),
            pw.Text(
              'Rincian per Jenis Kendaraan',
              style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 6),
            pw.TableHelper.fromTextArray(
              headers: const ['Kendaraan', 'Jumlah Trip', 'Total Biaya'],
              data: byVehicle.entries
                  .map((e) => [
                        e.key,
                        '${e.value.trips} Trip',
                        formatRupiah(e.value.cost),
                      ])
                  .toList(),
            ),
            pw.SizedBox(height: 16),
            pw.Text(
              'Rincian per Pengemudi',
              style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 6),
            pw.TableHelper.fromTextArray(
              headers: const ['Pengemudi', 'Jumlah Trip', 'Total Biaya'],
              data: byDriver.entries
                  .map((e) => [
                        e.key,
                        '${e.value.trips} Trip',
                        formatRupiah(e.value.cost),
                      ])
                  .toList(),
            ),
          ],
        ),
      );
      final Uint8List bytes = await pdf.save();
      await Printing.layoutPdf(
        onLayout: (_) async => bytes,
        name: 'Laporan_B2B_${_corp.companyName.replaceAll(' ', '_')}.pdf',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal ekspor PDF: $e')),
      );
    } finally {
      if (mounted) setState(() => _exportingPdf = false);
    }
  }

  Future<void> _logoutCorporate() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Keluar dari Portal Korporat?'),
        content: const Text(
          'Apakah Anda yakin ingin keluar dari akun Korporat (B2B) ini?',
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
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const AuthScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surfaceBg,
      appBar: AppBar(
        automaticallyImplyLeading: !widget.isStandalonePortal,
        backgroundColor: AppColors.darkInk,
        foregroundColor: Colors.white,
        surfaceTintColor: AppColors.darkInk,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Portal Korporat (B2B)',
              style: TextStyle(
                color: Colors.white,
                fontSize: 16.5,
                fontWeight: FontWeight.w800,
              ),
            ),
            Text(
              _corp.companyName,
              style: const TextStyle(
                color: AppColors.goGreenGlow,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Pesan Armada (Billing PO)',
            icon: const Icon(Icons.local_shipping_rounded),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const ServiceTripsScreen(
                    serviceType: 'full_cargo',
                    serviceTitle: 'Armada Logistik Korporat',
                  ),
                ),
              );
            },
          ),
          IconButton(
            tooltip: 'Kontrak Carteran & Job Pool',
            icon: const Icon(Icons.handshake_rounded),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const BusinessRentalBroadcastScreen(
                    initialTab: 1,
                  ),
                ),
              );
            },
          ),
          IconButton(
            tooltip: 'Bid Mode Tronton (Tawar Harga)',
            icon: const Icon(Icons.price_change_rounded),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const CustomerTrontonBidScreen(),
                ),
              );
            },
          ),
          IconButton(
            tooltip: 'Job Tender B2B',
            icon: const Icon(Icons.gavel_rounded),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const CargoTenderScreen(),
                ),
              );
            },
          ),
          IconButton(
            tooltip: 'Pesanan & Invoice e-Faktur',
            icon: const Icon(Icons.receipt_long_rounded),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const MyBookingsScreen()),
              );
            },
          ),
          IconButton(
            tooltip: 'Alamat Gudang, Refund & CS',
            icon: const Icon(Icons.support_agent_rounded),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ServiceReturnScreen()),
              );
            },
          ),
          if (widget.isStandalonePortal)
            IconButton(
              tooltip: 'Keluar Akun Korporat',
              icon: const Icon(Icons.logout_rounded),
              onPressed: _logoutCorporate,
            ),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          labelColor: AppColors.goGreenGlow,
          unselectedLabelColor: Colors.white70,
          indicatorColor: AppColors.goGreenGlow,
          tabs: const [
            Tab(text: 'Akun & Tim'),
            Tab(text: 'Repeat & Rutin'),
            Tab(text: 'Laporan'),
            Tab(text: 'Distributor'),
            Tab(text: 'API & WMS'),
            Tab(text: 'Subsidi Ongkir'),
          ],
        ),
      ),
      body: AppViewport(
        child: TabBarView(
          controller: _tabController,
          children: [
            _buildCorporateAndTeamTab(),
            _buildRepeatAndWeeklyTab(),
            _buildReportsTab(),
            _buildDistributorDashboardTab(),
            _buildApiWmsTab(),
            _buildLoyaltySubsidyTab(),
          ],
        ),
      ),
    );
  }

  // ==================== TAB 1: AKUN KORPORAT & MULTI-USER ROLE ====================
  Widget _buildCorporateAndTeamTab() {
    final usedRatio =
        (_corp.creditUsed / (_corp.creditLimit <= 0 ? 1 : _corp.creditLimit))
            .clamp(0.0, 1.0);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
      children: [
        // Akun Korporat: Billing Bulanan, Limit Kredit, PO Number
        Container(
          padding: const EdgeInsets.all(18),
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
                children: [
                  const Icon(Icons.apartment_rounded,
                      color: AppColors.goGreenGlow, size: 22),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _corp.companyName,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 15.5,
                      ),
                    ),
                  ),
                  if (_isAdmin)
                    IconButton(
                      icon: const Icon(Icons.edit_rounded,
                          color: Colors.white70, size: 19),
                      tooltip: 'Edit Akun Korporat',
                      onPressed: _showEditCorporateDialog,
                    ),
                ],
              ),
              Text(
                'NPWP: ${_corp.npwp} • Billing ${_corp.billingCycle}',
                style: const TextStyle(color: Colors.white70, fontSize: 11.8),
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Sisa Limit Kredit Bulanan',
                    style: TextStyle(color: Colors.white70, fontSize: 11.8),
                  ),
                  Text(
                    'PO Berikutnya: ${_corp.nextPoNumber()}',
                    style: const TextStyle(
                      color: AppColors.goGreenGlow,
                      fontSize: 11.2,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                formatRupiah(_corp.remainingCredit),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 25,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: usedRatio,
                  minHeight: 8,
                  backgroundColor: Colors.white24,
                  color: usedRatio > 0.85
                      ? Colors.orangeAccent
                      : AppColors.goGreenGlow,
                ),
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Terpakai: ${formatRupiah(_corp.creditUsed)}',
                    style: const TextStyle(color: Colors.white70, fontSize: 11),
                  ),
                  Text(
                    'Total Limit: ${formatRupiah(_corp.creditLimit)}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Role Switcher (Multi-user Simulation)
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.cardBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Sesi Peran Aktif (Multi-User Access)',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.8),
              ),
              const SizedBox(height: 4),
              Text(
                _isAdmin
                    ? 'Admin Korporat: Akses penuh kelola tim, limit kredit, API/WMS, dan approval.'
                    : (_corp.activeRole == 'finance'
                        ? 'Finance Approver: Verifikasi PO Number, tagihan bulanan, dan e-Faktur.'
                        : 'Staff Pemesan: Buat booking & repeat order hingga batas Rp 5jt/order.'),
                style: const TextStyle(
                  fontSize: 11.8,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 10),
              SegmentedButton<String>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 'admin', label: Text('Admin')),
                  ButtonSegment(value: 'staff', label: Text('Staff Pemesan')),
                  ButtonSegment(value: 'finance', label: Text('Finance')),
                ],
                selected: {_corp.activeRole},
                onSelectionChanged: (sel) =>
                    setState(() => _corp.activeRole = sel.first),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Daftar Anggota Tim
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Tim & Akses Pengguna (${_teamMembers.length})',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
            ),
            TextButton.icon(
              onPressed: _showAddMemberDialog,
              icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
              label: const Text('Tambah'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ..._teamMembers.map((m) {
          final role = m['role'] as String;
          final badgeColor = role == 'admin'
              ? AppColors.goGreenDark
              : (role == 'finance' ? AppColors.goPurple : AppColors.goBlueDark);
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppColors.cardBorder),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: badgeColor.withValues(alpha: 0.14),
                  child: Text(
                    (m['name'] as String)[0].toUpperCase(),
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: badgeColor,
                    ),
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        m['name'] as String,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.5,
                        ),
                      ),
                      Text(
                        '${m['email']} • ${m['limit']}',
                        style: const TextStyle(
                          fontSize: 11.2,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: badgeColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    m['role_label'] as String,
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
    );
  }

  // ==================== TAB 2: REPEAT ORDER & WEEKLY LOGISTICS ====================
  Widget _buildRepeatAndWeeklyTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
      children: [
        const Text(
          'Template & Repeat Order (1-Klik Pesan Ulang)',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
        ),
        const SizedBox(height: 8),
        ..._templates.map((t) {
          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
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
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.goGreenSoft,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        t['vehicle_label'] as String,
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.goGreenDark,
                        ),
                      ),
                    ),
                    const Spacer(),
                    Text(
                      t['schedule'] as String,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppColors.goBlueDark,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 7),
                Text(
                  t['name'] as String,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '${t['origin']} → ${t['dest']}',
                  style: const TextStyle(fontSize: 12.2),
                ),
                Text(
                  t['load'] as String,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      formatRupiah(t['price']),
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w900,
                        color: AppColors.goGreenDark,
                      ),
                    ),
                    FilledButton.icon(
                      onPressed: () => _triggerRepeatOrder(t),
                      icon: const Icon(Icons.replay_rounded, size: 17),
                      label: const Text('Repeat Order'),
                    ),
                  ],
                ),
              ],
            ),
          );
        }),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Jadwal Pemesanan Rutin (Weekly)',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
            ),
            TextButton.icon(
              onPressed: _showAddWeeklyScheduleDialog,
              icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
              label: const Text('Tambah'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ..._weeklySchedules.map((w) {
          final active = w['active'] == true;
          final days = (w['days'] as List).cast<String>();
          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: active ? AppColors.goBlue : AppColors.cardBorder,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        w['title'] as String,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.8,
                        ),
                      ),
                    ),
                    Switch(
                      value: active,
                      activeTrackColor: AppColors.goGreen,
                      onChanged: (v) => setState(() => w['active'] = v),
                    ),
                  ],
                ),
                Text(
                  '${w['vehicle']} • Jam ${w['time']} • ${w['route']}',
                  style: const TextStyle(
                    fontSize: 11.8,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: days.map((d) {
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: active
                            ? AppColors.goBlueSoft
                            : AppColors.surfaceBg,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        d,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: active
                              ? AppColors.goBlueDark
                              : AppColors.textSecondary,
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          );
        }),
      ],
    );
  }

  // ==================== TAB 3: LAPORAN & DASHBOARD ANALITIK ====================
  Widget _buildReportsTab() {
    if (_loadingReport) {
      return const Center(child: CircularProgressIndicator());
    }

    final validOrders = _reportOrders.where((o) {
      final s = (o['status'] ?? '').toString().toLowerCase();
      return s != 'cancelled' && s != 'canceled';
    }).toList();

    final byVehicle = <String, _AggMetric>{};
    final byDriver = <String, _AggMetric>{};
    double totalCost = 0;

    for (final o in validOrders) {
      final price = ((o['total_price'] as num?) ?? 0).toDouble();
      totalCost += price;
      final vLabel = vehicleCategoryLabel(o['vehicle_type'] ?? 'mpv');
      final dName = (o['driver_name'] ?? 'Mitra Pengemudi').toString();

      byVehicle.putIfAbsent(vLabel, () => _AggMetric()).add(price);
      byDriver.putIfAbsent(dName, () => _AggMetric()).add(price);
    }

    // Fallback contoh data korporat bila belum ada riwayat transaksi
    final isDemo = validOrders.isEmpty;
    if (isDemo) {
      byVehicle['Tronton'] = _AggMetric(trips: 4, cost: 25600000);
      byVehicle['Dump Truck'] = _AggMetric(trips: 6, cost: 7200000);
      byVehicle['Pick Up'] = _AggMetric(trips: 8, cost: 2800000);
      byVehicle['Travel MPV'] = _AggMetric(trips: 5, cost: 1950000);
      byDriver['Ahmad Fauzi (Tronton B2)'] =
          _AggMetric(trips: 7, cost: 26800000);
      byDriver['Hendra Kusuma (Dump)'] = _AggMetric(trips: 8, cost: 7550000);
      byDriver['Budi Hartono (Travel/PickUp)'] =
          _AggMetric(trips: 8, cost: 3200000);
      totalCost = 37550000;
    }

    final totalTrips = isDemo ? 23 : validOrders.length;
    final estSubsidySaved = (totalCost * _corp.loyaltySubsidyRate).round();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
      children: [
        if (isDemo)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.goBlueSoft,
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Text(
              'Menampilkan simulasi dashboard korporat. Data akan terisi otomatis dari pesanan nyata akun Anda.',
              style: TextStyle(fontSize: 11.5, color: AppColors.goBlueDark),
            ),
          ),
        Row(
          children: [
            _kpiBox('Total Trip', '$totalTrips Trip', AppColors.goGreenDark),
            const SizedBox(width: 10),
            _kpiBox('Total Biaya', formatRupiah(totalCost), AppColors.goBlueDark),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            _kpiBox(
              'Rata-rata / Trip',
              formatRupiah(totalTrips > 0 ? totalCost / totalTrips : 0),
              AppColors.goPurple,
            ),
            const SizedBox(width: 10),
            _kpiBox(
              'Hemat Subsidi',
              formatRupiah(estSubsidySaved),
              AppColors.goOrange,
            ),
          ],
        ),
        const SizedBox(height: 14),
        FilledButton.icon(
          onPressed: _exportingPdf
              ? null
              : () => _exportCorporateReportPdf(
                    totalTrips,
                    totalCost,
                    byVehicle,
                    byDriver,
                  ),
          icon: const Icon(Icons.picture_as_pdf_rounded, size: 18),
          label: Text(
            _exportingPdf
                ? 'Menyusun Laporan PDF...'
                : 'Ekspor Laporan Korporat (PDF A4)',
          ),
        ),
        const SizedBox(height: 16),
        _buildBreakdownCard(
          title: 'Biaya & Trip per Jenis Kendaraan',
          icon: Icons.local_shipping_rounded,
          entries: byVehicle,
          totalCost: totalCost,
          barColor: AppColors.goGreen,
        ),
        const SizedBox(height: 12),
        _buildBreakdownCard(
          title: 'Biaya & Trip per Pengemudi',
          icon: Icons.person_pin_circle_rounded,
          entries: byDriver,
          totalCost: totalCost,
          barColor: AppColors.goBlue,
        ),
      ],
    );
  }

  Widget _kpiBox(String label, String value, Color accent) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: AppColors.cardBorder),
          boxShadow: softCardShadow(),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(
                fontSize: 11.5,
                color: AppColors.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              value,
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w900,
                color: accent,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBreakdownCard({
    required String title,
    required IconData icon,
    required Map<String, _AggMetric> entries,
    required double totalCost,
    required Color barColor,
  }) {
    final sorted = entries.entries.toList()
      ..sort((a, b) => b.value.cost.compareTo(a.value.cost));
    return Container(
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
            children: [
              Icon(icon, size: 18, color: barColor),
              const SizedBox(width: 8),
              Text(
                title,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ...sorted.map((e) {
            final pct = totalCost > 0
                ? (e.value.cost / totalCost).clamp(0.0, 1.0)
                : 0.0;
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          '${e.key} (${e.value.trips} trip)',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 12.5,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text(
                        formatRupiah(e.value.cost),
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: pct,
                      minHeight: 7,
                      backgroundColor: AppColors.surfaceBg,
                      color: barColor,
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  // ==================== TAB 4: DASHBOARD DISTRIBUTOR ====================
  Widget _buildDistributorDashboardTab() {
    const fastestDrivers = [
      {
        'rank': 1,
        'name': 'H. Ahmad Fauzi',
        'fleet': 'Tronton 25 Ton',
        'avg_eta': '3 jam 42 mnt',
        'faster_by': '18 mnt lebih cepat',
        'ontime': '98%',
        'trips': 24,
      },
      {
        'rank': 2,
        'name': 'Hendra Kusuma',
        'fleet': 'Dump Truck 12 Ton',
        'avg_eta': '1 jam 15 mnt',
        'faster_by': '12 mnt lebih cepat',
        'ontime': '95%',
        'trips': 31,
      },
      {
        'rank': 3,
        'name': 'Budi Hartono',
        'fleet': 'Pick Up / Engkel',
        'avg_eta': '48 mnt',
        'faster_by': '9 mnt lebih cepat',
        'ontime': '94%',
        'trips': 42,
      },
    ];

    const routeCosts = [
      {
        'route': 'Palangka Raya → Banjarmasin',
        'trips': 18,
        'avg_cost': 4850000,
        'avg_eta': '4 jam 05 mnt',
        'per_km': 'Rp 24.800/km',
      },
      {
        'route': 'Palangka Raya → Sampit',
        'trips': 14,
        'avg_cost': 5900000,
        'avg_eta': '4 jam 50 mnt',
        'per_km': 'Rp 26.800/km',
      },
      {
        'route': 'Palangka Raya → Pangkalan Bun',
        'trips': 7,
        'avg_cost': 8400000,
        'avg_eta': '8 jam 20 mnt',
        'per_km': 'Rp 23.100/km',
      },
      {
        'route': 'Distribusi Dalam Kota (Multi-Drop)',
        'trips': 36,
        'avg_cost': 345000,
        'avg_eta': '52 mnt',
        'per_km': 'Rp 14.500/km',
      },
    ];

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [AppColors.goGreenDeep, AppColors.goBlueDark],
            ),
            borderRadius: BorderRadius.circular(22),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.analytics_rounded,
                      color: AppColors.goGreenGlow, size: 22),
                  SizedBox(width: 8),
                  Text(
                    'Dashboard Distributor (SLA & ETA)',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                ],
              ),
              SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Rata-Rata ETA',
                            style:
                                TextStyle(color: Colors.white70, fontSize: 11)),
                        Text('3 jam 14 mnt',
                            style: TextStyle(
                                color: AppColors.goGreenGlow,
                                fontWeight: FontWeight.w900,
                                fontSize: 16)),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Ketepatan (On-Time)',
                            style:
                                TextStyle(color: Colors.white70, fontSize: 11)),
                        Text('95,8% SLA',
                            style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w900,
                                fontSize: 16)),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Avg Bongkar Muat',
                            style:
                                TextStyle(color: Colors.white70, fontSize: 11)),
                        Text('28 menit',
                            style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w900,
                                fontSize: 16)),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'Leaderboard Driver Paling Cepat',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
        ),
        const SizedBox(height: 8),
        ...fastestDrivers.map((d) {
          final rank = d['rank'] as int;
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: rank == 1 ? AppColors.goGreen : AppColors.cardBorder,
              ),
              boxShadow: softCardShadow(),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: rank == 1
                      ? AppColors.goGreenSoft
                      : AppColors.goBlueSoft,
                  child: Text(
                    '#$rank',
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      color: rank == 1
                          ? AppColors.goGreenDark
                          : AppColors.goBlueDark,
                    ),
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${d['name']} • ${d['fleet']}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.2,
                        ),
                      ),
                      Text(
                        'Avg ETA: ${d['avg_eta']} (${d['faster_by']}) • ${d['trips']} trip',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.goGreenSoft,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${d['ontime']} On-Time',
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: AppColors.goGreenDark,
                    ),
                  ),
                ),
              ],
            ),
          );
        }),
        const SizedBox(height: 16),
        const Text(
          'Analisis Ongkir & Rata-Rata ETA per Rute',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
        ),
        const SizedBox(height: 8),
        ...routeCosts.map((r) {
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
                    Expanded(
                      child: Text(
                        r['route'] as String,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.4,
                        ),
                      ),
                    ),
                    Text(
                      formatRupiah(r['avg_cost']),
                      style: const TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 13.8,
                        color: AppColors.goGreenDark,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Rata-rata ETA: ${r['avg_eta']} • ${r['per_km']} • ${r['trips']} pengiriman',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          );
        }),
      ],
    );
  }

  // ==================== TAB 5: API & INTEGRASI MARKETPLACE / WMS ====================
  Widget _buildApiWmsTab() {
    const samplePayload = '''{
  "event": "order.status_updated",
  "po_number": "PO/B2B/202612/014",
  "vehicle_class": "tronton_25t",
  "status": "ongoing",
  "eta_minutes": 185,
  "tracking_url": "https://track.travelkargo.id/?track=ORD8821"
}''';

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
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
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.api_rounded, color: AppColors.goBlueDark, size: 20),
                  SizedBox(width: 8),
                  Text(
                    'REST API Key (Marketplace & WMS)',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.darkInk,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _apiKey,
                        style: const TextStyle(
                          color: AppColors.goGreenGlow,
                          fontFamily: 'monospace',
                          fontSize: 12,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.copy_rounded,
                          color: Colors.white, size: 18),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: _apiKey));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('API Key disalin!')),
                        );
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _isAdmin
                    ? () {
                        final rnd = math.Random();
                        const chars = 'abcdef0123456789';
                        final suffix = List.generate(
                          28,
                          (_) => chars[rnd.nextInt(chars.length)],
                        ).join();
                        setState(() => _apiKey = 'tk_live_$suffix');
                      }
                    : null,
                icon: const Icon(Icons.refresh_rounded, size: 17),
                label: Text(
                  _isAdmin
                      ? 'Putar / Generate API Key Baru'
                      : 'Khusus Admin untuk Rotate Key',
                ),
              ),
              const Divider(height: 22),
              TextField(
                controller: _webhookCtrl,
                decoration: const InputDecoration(
                  labelText: 'Webhook URL (Push Status ke WMS / ERP)',
                  prefixIcon: Icon(Icons.webhook_rounded),
                ),
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: () {
                  setState(() {
                    _lastWebhookTestResult =
                        'HTTP 200 OK • Terkirim ke ${_webhookCtrl.text.trim()} (124 ms)';
                  });
                },
                icon: const Icon(Icons.bolt_rounded, size: 18),
                label: const Text('Tes Ping Webhook WMS'),
              ),
              if (_lastWebhookTestResult != null) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.goGreenSoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _lastWebhookTestResult!,
                    style: const TextStyle(
                      fontSize: 11.8,
                      fontWeight: FontWeight.w700,
                      color: AppColors.goGreenDark,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: AppColors.cardBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Konektor Marketplace & Gudang',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
              ),
              const SizedBox(height: 6),
              ..._connectors.entries.map((e) {
                return SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  activeTrackColor: AppColors.goGreen,
                  title: Text(
                    e.key,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                  value: e.value,
                  onChanged: (v) => setState(() => _connectors[e.key] = v),
                );
              }),
              const Divider(height: 18),
              const Text(
                'Contoh Payload Webhook JSON:',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
              ),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.darkInk,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Text(
                  samplePayload,
                  style: TextStyle(
                    color: Colors.white,
                    fontFamily: 'monospace',
                    fontSize: 11,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ==================== TAB 5: SUBSIDI ONGKIR PELANGGAN SETIA ====================
  Widget _buildLoyaltySubsidyTab() {
    final pctLabel = '${(_corp.loyaltySubsidyRate * 100).round()}%';

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
      children: [
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [AppColors.goOrange, Color(0xFFEA580C)],
            ),
            borderRadius: BorderRadius.circular(24),
            boxShadow: softCardShadow(AppColors.goOrange),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.workspace_premium_rounded,
                      color: Colors.white, size: 26),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Tier Aktif: ${_corp.loyaltyTier}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                        fontSize: 16,
                      ),
                    ),
                  ),
                  Switch(
                    value: _corp.loyaltySubsidyEnabled,
                    activeTrackColor: AppColors.darkInk,
                    onChanged: (v) =>
                        setState(() => _corp.loyaltySubsidyEnabled = v),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                _corp.loyaltySubsidyEnabled
                    ? 'Subsidi Ongkir Otomatis AKTIF ($pctLabel hingga ${formatRupiah(_corp.loyaltySubsidyCap)}/order) — langsung terpotong saat booking!'
                    : 'Subsidi ongkir sedang dinonaktifkan.',
                style: const TextStyle(color: Colors.white, fontSize: 12.5),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        const Text(
          'Pilih / Simulasi Tier Subsidi Pelanggan Setia',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
        ),
        const SizedBox(height: 8),
        ..._subsidyTiers.map((t) {
          final tierName = t['tier'] as String;
          final active = _corp.loyaltyTier == tierName;
          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: active ? AppColors.goOrange : AppColors.cardBorder,
                width: active ? 1.6 : 1,
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$tierName (Min ${t['min_trips']} Trip/Bln)',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.8,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        t['desc'] as String,
                        style: const TextStyle(
                          fontSize: 11.8,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                active
                    ? Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.goOrangeSoft,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text(
                          'Aktif ✓',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 11.5,
                            color: AppColors.goOrange,
                          ),
                        ),
                      )
                    : OutlinedButton(
                        onPressed: () {
                          setState(() {
                            _corp.loyaltyTier = tierName;
                            _corp.loyaltySubsidyRate = t['rate'] as double;
                            _corp.loyaltySubsidyCap = t['cap'] as int;
                            _corp.loyaltySubsidyEnabled = true;
                          });
                        },
                        child: const Text('Pakai'),
                      ),
              ],
            ),
          );
        }),
      ],
    );
  }
}

class _AggMetric {
  int trips;
  double cost;

  _AggMetric({this.trips = 0, this.cost = 0});

  void add(double amount) {
    trips++;
    cost += amount;
  }
}
