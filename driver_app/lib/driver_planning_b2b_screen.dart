import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'app_theme.dart';
import 'cargo_tender_screen.dart';
import 'format_utils.dart';
import 'tronton_bid_mode_screen.dart';

/// 9. Perencanaan & Produktivitas + 10. Bisnis & Kemitraan (B2B):
/// - Kalkulator Budget & Estimasi Pendapatan ("kalau terima 3 trip ini dapat Rp X")
/// - Peta Dapur (Heat Map permintaan tinggi) & Grafik Jam Ramai (Antrian Order)
/// - Navigasi Multi-Titik (urutkan sendiri dengan drag & drop) + Rekomendasi Harga Bid + ETA Lalu Lintas
/// - Mode Istirahat (jeda terima order tanpa menghapus notifikasi)
/// - Daftar Mitra Korporat (Profil, Visibilitas ke Perusahaan, Job Tender, BPJS Opsional)
/// - Pembayaran Termin 30/60 Hari + Faktur Pajak Otomatis (PDF A4)
class DriverPlanningB2BScreen extends StatefulWidget {
  final int initialTab;
  final List<dynamic> vehicles;
  final bool isRestMode;
  final ValueChanged<bool>? onRestModeChanged;

  const DriverPlanningB2BScreen({
    super.key,
    this.initialTab = 0,
    required this.vehicles,
    this.isRestMode = false,
    this.onRestModeChanged,
  });

  @override
  State<DriverPlanningB2BScreen> createState() =>
      _DriverPlanningB2BScreenState();
}

class _DriverPlanningB2BScreenState extends State<DriverPlanningB2BScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  // Tab 1: Budget & Heat Map
  int _plannedTrips = 3;
  String _plannedMode = 'truk'; // penumpang | pickup | truk | tronton
  double _trafficFactor = 1.15; // 1.0 lancar, 1.15 padat, 1.45 macet

  // Tab 2: Mode Istirahat & Multi-Stop Urut Sendiri
  late bool _restMode;
  int _restMinutes = 45;
  final List<Map<String, String>> _manualStops = [
    {'id': 'S1', 'label': 'Pool Utama Palangka Raya', 'type': 'Muat'},
    {'id': 'S2', 'label': 'Gudang Tjilik Riwut Km 8', 'type': 'Drop 1'},
    {'id': 'S3', 'label': 'Pasar Kahayan (Toko B)', 'type': 'Drop 2'},
    {'id': 'S4', 'label': 'Kawasan Proyek Km 14', 'type': 'Drop 3'},
  ];

  // Tab 3: Mitra Korporat B2B
  bool _corporateVisible = true;
  bool _bpjsB2bEnabled = true;
  final _corpProfileCtrl = TextEditingController(
    text: 'Armada Siap B2B: 1 Tronton 25T + 1 Pick Up • Radius 150 km • SIM B2 & KIR Aktif',
  );
  final List<Map<String, dynamic>> _partnerCompanies = [
    {
      'name': 'PT Mega Baja Kalimantan',
      'need': 'Tronton / Dump • 3x Seminggu',
      'term': 'Termin 30 Hari',
      'joined': true,
    },
    {
      'name': 'Distributor Sembako Borneo',
      'need': 'Pick Up / Engkel • Harian Pagi',
      'term': 'Termin 30 Hari',
      'joined': false,
    },
    {
      'name': 'PT Sawit Karya Abadi',
      'need': 'Tronton 25 Ton • Kontrak Bulanan',
      'term': 'Termin 60 Hari',
      'joined': false,
    },
  ];

  // Tab 4: Pembayaran Termin 30/60 Hari & Faktur Pajak Otomatis
  bool _exportingFaktur = false;
  final List<Map<String, dynamic>> _termInvoices = [
    {
      'inv': 'INV-B2B-2026-081',
      'company': 'PT Mega Baja Kalimantan',
      'npwp': '01.234.567.8-901.000',
      'term': 'NET-30 (30 Hari)',
      'due': '25/01/2027',
      'amount': 18500000,
      'status': 'Menunggu Jatuh Tempo',
    },
    {
      'inv': 'INV-B2B-2026-074',
      'company': 'CV Konstruksi Mandiri',
      'npwp': '02.881.334.2-711.000',
      'term': 'NET-60 (60 Hari)',
      'due': '18/02/2027',
      'amount': 24200000,
      'status': 'Siap Ditagih',
    },
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 4,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 3),
    );
    _restMode = widget.isRestMode;
  }

  @override
  void dispose() {
    _tabController.dispose();
    _corpProfileCtrl.dispose();
    super.dispose();
  }

  ({int gross, int fuel, int comm, int net}) _estimateBudget() {
    final perTrip = _plannedMode == 'tronton'
        ? 5800000
        : (_plannedMode == 'truk'
            ? 1250000
            : (_plannedMode == 'pickup' ? 320000 : 480000));
    final gross = perTrip * _plannedTrips;
    final fuel = (gross * 0.22).round();
    final commRate = _plannedMode == 'tronton' ? 0.10 : 0.15;
    final comm = (gross * commRate).round();
    return (gross: gross, fuel: fuel, comm: comm, net: gross - fuel - comm);
  }

  Future<void> _printTaxInvoicePdf(Map<String, dynamic> inv) async {
    setState(() => _exportingFaktur = true);
    try {
      final base = (inv['amount'] as num).toDouble();
      final ppn = (base * 0.11).roundToDouble();
      final grand = base + ppn;

      final pdf = pw.Document();
      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(28),
          build: (ctx) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(
                'FAKTUR PAJAK & INVOICE TERMIN B2B',
                style:
                    pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
              ),
              pw.SizedBox(height: 6),
              pw.Text('Nomor Invoice: ${inv['inv']}'),
              pw.Text('NSFP e-Faktur: 010.000-26.88910244'),
              pw.Text('Termin Pembayaran: ${inv['term']} • Jatuh Tempo: ${inv['due']}'),
              pw.Divider(height: 20),
              pw.Text('Ditagihkan Kepada: ${inv['company']}'),
              pw.Text('NPWP Perusahaan: ${inv['npwp']}'),
              pw.SizedBox(height: 16),
              pw.TableHelper.fromTextArray(
                headers: const ['Uraian', 'Jumlah'],
                data: [
                  ['Jasa Angkutan Logistik Korporat (DPP)', formatRupiah(base)],
                  ['PPN 11% (Faktur Pajak Otomatis)', formatRupiah(ppn)],
                  ['TOTAL TAGIHAN TERMIN', formatRupiah(grand)],
                ],
              ),
            ],
          ),
        ),
      );

      final Uint8List bytes = await pdf.save();
      await Printing.layoutPdf(
        onLayout: (_) async => bytes,
        name: 'Faktur_Pajak_${inv['inv']}.pdf',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal cetak faktur pajak: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _exportingFaktur = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surfaceBg,
      appBar: AppBar(
        backgroundColor: AppColors.darkInk,
        foregroundColor: Colors.white,
        surfaceTintColor: AppColors.darkInk,
        title: const Text(
          'Perencanaan, Heat Map & B2B',
          style: TextStyle(color: Colors.white),
        ),
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          labelColor: AppColors.goGreenGlow,
          unselectedLabelColor: Colors.white70,
          indicatorColor: AppColors.goGreenGlow,
          tabs: const [
            Tab(text: 'Budget & Heat Map'),
            Tab(text: 'Istirahat & Rute'),
            Tab(text: 'Mitra Korporat'),
            Tab(text: 'Termin & Pajak'),
          ],
        ),
      ),
      body: AppViewport(
        child: TabBarView(
          controller: _tabController,
          children: [
            _buildBudgetAndHeatMapTab(),
            _buildRestAndMultiStopTab(),
            _buildCorporatePartnerTab(),
            _buildTermsAndTaxTab(),
          ],
        ),
      ),
    );
  }

  // ==================== TAB 1: BUDGET, HEAT MAP, JAM RAMAI & ETA ====================
  Widget _buildBudgetAndHeatMapTab() {
    final est = _estimateBudget();
    final eta = calculateAdjustedEta(
      distanceKm: 42,
      vehicleType: _plannedMode == 'tronton'
          ? 'flatbed_truck'
          : (_plannedMode == 'truk' ? 'dump_truck' : 'mpv'),
      trafficMultiplier: _trafficFactor,
    );

    const hotZones = [
      (
        point: LatLng(-2.2085, 113.9175),
        label: 'Pasar Kahayan (Tinggi)',
        color: AppColors.danger
      ),
      (
        point: LatLng(-2.1920, 113.8840),
        label: 'Gudang Km 8 (Kargo Ramai)',
        color: AppColors.goOrange
      ),
      (
        point: LatLng(-2.2251, 113.9427),
        label: 'Bandara (Travel Puncak)',
        color: AppColors.goPurple
      ),
    ];

    const hourlyDemand = [
      ('06', 0.45),
      ('08', 0.92),
      ('10', 0.78),
      ('12', 0.55),
      ('14', 0.70),
      ('16', 0.96),
      ('18', 0.85),
      ('20', 0.40),
    ];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Kalkulator Budget & Estimasi Pendapatan
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: AppColors.cardBorder),
            boxShadow: softCardShadow(),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Simulasi Budget & Target Pendapatan',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.2),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                children: const [
                  ('penumpang', 'Penumpang'),
                  ('pickup', 'Pick Up'),
                  ('truk', 'Truk'),
                  ('tronton', 'Tronton'),
                ].map((m) {
                  return ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(m.$2, style: const TextStyle(fontSize: 11.5)),
                    selected: _plannedMode == m.$1,
                    onSelected: (_) => setState(() => _plannedMode = m.$1),
                  );
                }).toList(),
              ),
              Row(
                children: [
                  Text(
                    'Target: $_plannedTrips Trip',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 12.5,
                    ),
                  ),
                  Expanded(
                    child: Slider(
                      value: _plannedTrips.toDouble(),
                      min: 1,
                      max: 10,
                      divisions: 9,
                      activeColor: AppColors.goGreen,
                      onChanged: (v) =>
                          setState(() => _plannedTrips = v.round()),
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.goGreenSoft,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  children: [
                    Text(
                      'Kalau terima $_plannedTrips trip ${_plannedMode.toUpperCase()}, estimasi bawa pulang bersih:',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      formatRupiah(est.net),
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                        color: AppColors.goGreenDark,
                      ),
                    ),
                    Text(
                      'Omzet ${formatRupiah(est.gross)} • Solar ~${formatRupiah(est.fuel)} • Komisi ${formatRupiah(est.comm)}',
                      style: const TextStyle(
                        fontSize: 10.8,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Peta Dapur (Heat Map Permintaan Tinggi)
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: AppColors.cardBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.local_fire_department_rounded,
                      color: AppColors.danger, size: 20),
                  SizedBox(width: 6),
                  Text(
                    'Peta Dapur (Heat Map Zona Permintaan Tinggi)',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.8),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 175,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: FlutterMap(
                    options: const MapOptions(
                      initialCenter: LatLng(-2.2100, 113.9150),
                      initialZoom: 12.2,
                    ),
                    children: [
                      TileLayer(
                        urlTemplate:
                            'https://basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}@2x.png',
                        userAgentPackageName: 'com.travelkargo.driver_app',
                      ),
                      CircleLayer(
                        circles: hotZones
                            .map((z) => CircleMarker(
                                  point: z.point,
                                  radius: 34,
                                  color: z.color.withValues(alpha: 0.28),
                                  borderColor: z.color,
                                  borderStrokeWidth: 2,
                                ))
                            .toList(),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: hotZones.map((z) {
                  return Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: z.color.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      z.label,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: z.color,
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Antrian Order: Grafik Jam Ramai + Rekomendasi Harga Bid & ETA Traffic
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: AppColors.cardBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Antrian Order — Grafik Jam Ramai Hari Ini',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.8),
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 86,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: hourlyDemand.map((h) {
                    final peak = h.$2 >= 0.85;
                    return Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Container(
                              height: 62 * h.$2,
                              decoration: BoxDecoration(
                                color: peak
                                    ? AppColors.goOrange
                                    : AppColors.goBlue.withValues(alpha: 0.45),
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${h.$1}:00',
                              style: const TextStyle(fontSize: 9.5),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const Divider(height: 20),
              const Text(
                'Estimasi ETA Lalu Lintas Real-Time (42 km):',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                children: const [
                  (1.0, 'Lancar'),
                  (1.15, 'Padat'),
                  (1.45, 'Macet'),
                ].map((t) {
                  return ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(t.$2, style: const TextStyle(fontSize: 11.5)),
                    selected: _trafficFactor == t.$1,
                    onSelected: (_) => setState(() => _trafficFactor = t.$1),
                  );
                }).toList(),
              ),
              const SizedBox(height: 4),
              Text(
                'ETA: ${formatEtaMinutes(eta.totalMinutes)} (${eta.vehicleSpeedNote} • Bongkar ${eta.loadingMinutes} mnt)',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.goBlueDark,
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const DriverTrontonBidScreen(),
                    ),
                  );
                },
                icon: const Icon(Icons.price_change_rounded, size: 17),
                label: const Text('Buka Rekomendasi Harga & Bid Mode'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ==================== TAB 2: MODE ISTIRAHAT & MULTI-TITIK URUT SENDIRI ====================
  Widget _buildRestAndMultiStopTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Mode Istirahat (tidak dapat order, notif tetap disimpan)
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: _restMode ? AppColors.goOrangeSoft : Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: _restMode ? AppColors.goOrange : AppColors.cardBorder,
              width: _restMode ? 1.5 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.coffee_rounded,
                    color: _restMode
                        ? AppColors.goOrange
                        : AppColors.textSecondary,
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Mode Istirahat (Jeda Order)',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 14,
                          ),
                        ),
                        Text(
                          'Tidak dapat order otomatis, namun semua notifikasi tetap tersimpan (tidak dihapus).',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: _restMode,
                    activeTrackColor: AppColors.goOrange,
                    onChanged: (v) {
                      setState(() => _restMode = v);
                      widget.onRestModeChanged?.call(v);
                    },
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                children: [30, 45, 60, 90].map((m) {
                  return ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    label: Text('$m Menit'),
                    selected: _restMinutes == m,
                    onSelected: (_) => setState(() => _restMinutes = m),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        const Text(
          'Navigasi Multi-Titik (Tarik & Urutkan Sendiri)',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
        ),
        const SizedBox(height: 4),
        const Text(
          'Geser ikon garis untuk menyusun urutan jemput/antar paling nyaman versi Anda.',
          style: TextStyle(fontSize: 11.8, color: AppColors.textSecondary),
        ),
        const SizedBox(height: 8),
        ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: _manualStops.length,
          onReorderItem: (oldIdx, newIdx) {
            setState(() {
              final item = _manualStops.removeAt(oldIdx);
              _manualStops.insert(newIdx, item);
            });
          },
          itemBuilder: (context, i) {
            final s = _manualStops[i];
            return Container(
              key: ValueKey(s['id']),
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.cardBorder),
              ),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 13,
                    backgroundColor: AppColors.goGreenSoft,
                    child: Text(
                      '${i + 1}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: AppColors.goGreenDark,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s['label']!,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                          ),
                        ),
                        Text(
                          s['type']!,
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.drag_handle_rounded,
                      color: AppColors.textSecondary),
                ],
              ),
            );
          },
        ),
      ],
    );
  }

  // ==================== TAB 3: MITRA KORPORAT B2B ====================
  Widget _buildCorporatePartnerTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.cardBorder),
            boxShadow: softCardShadow(),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                activeTrackColor: AppColors.goGreen,
                title: const Text(
                  'Visibilitas Mitra Korporat (Terpisah dari Job Pool)',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                ),
                subtitle: const Text(
                  'Perusahaan B2B dapat melihat profil armada & ketersediaan Anda untuk kontrak rutin.',
                  style: TextStyle(fontSize: 11.5),
                ),
                value: _corporateVisible,
                onChanged: (v) => setState(() => _corporateVisible = v),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _corpProfileCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Profil Armada B2B (Kendaraan, Kapasitas, Radius)',
                ),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text(
                  'Sertakan Perlindungan BPJS / Asuransi Kargo B2B',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                ),
                value: _bpjsB2bEnabled,
                onChanged: (v) => setState(() => _bpjsB2bEnabled = v),
              ),
              const SizedBox(height: 6),
              FilledButton.icon(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          DriverTenderScreen(driverVehicles: widget.vehicles),
                    ),
                  );
                },
                icon: const Icon(Icons.gavel_rounded, size: 17),
                label: const Text('Lihat Tawaran Order Korporat (Job Tender)'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        const Text(
          'Gabung Jaringan Perusahaan (Order Rutin)',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
        ),
        const SizedBox(height: 8),
        ..._partnerCompanies.map((c) {
          final joined = c['joined'] == true;
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: joined ? AppColors.goGreen : AppColors.cardBorder,
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        c['name'] as String,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.5,
                        ),
                      ),
                      Text(
                        '${c['need']} • ${c['term']}',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                joined
                    ? Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.goGreenSoft,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text(
                          'Tergabung ✓',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: AppColors.goGreenDark,
                          ),
                        ),
                      )
                    : FilledButton.tonal(
                        onPressed: () => setState(() => c['joined'] = true),
                        child: const Text('Daftar'),
                      ),
              ],
            ),
          );
        }),
      ],
    );
  }

  // ==================== TAB 4: TERMIN 30/60 HARI & FAKTUR PAJAK ====================
  Widget _buildTermsAndTaxTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Invoice Termin 30 / 60 Hari & Faktur Pajak Otomatis',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
        ),
        const SizedBox(height: 8),
        ..._termInvoices.map((inv) {
          return Container(
            margin: const EdgeInsets.only(bottom: 12),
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
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      inv['inv'] as String,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.goBlueSoft,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        inv['term'] as String,
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.goBlueDark,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  inv['company'] as String,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14.5,
                  ),
                ),
                Text(
                  'Jatuh Tempo: ${inv['due']} • Status: ${inv['status']}',
                  style: const TextStyle(
                    fontSize: 11.8,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      formatRupiah(inv['amount']),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: AppColors.goGreenDark,
                      ),
                    ),
                    FilledButton.icon(
                      onPressed:
                          _exportingFaktur ? null : () => _printTaxInvoicePdf(inv),
                      icon: const Icon(Icons.receipt_long_rounded, size: 17),
                      label: const Text('Faktur Pajak PDF'),
                    ),
                  ],
                ),
              ],
            ),
          );
        }),
      ],
    );
  }
}
