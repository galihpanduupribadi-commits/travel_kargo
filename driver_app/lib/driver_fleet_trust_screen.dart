import 'package:flutter/material.dart';
import 'app_theme.dart';
import 'driver_safety_screen.dart';
import 'format_utils.dart';

/// 7. Kelola Kendaraan & Kapasitas + 8. Rating & Kepercayaan:
/// - Daftar kendaraan (foto, plat, kapasitas kg & m3, tarif per jenis, mode sparepart multi-aktif)
/// - Kalibrasi kapasitas (set kg aktif & dimensi maks)
/// - Maintenance log (servis, ganti oli, pajak, KIR)
/// - Dokumen kendaraan & tracking masa berlaku (notif 30 hari sebelum habis)
/// - Riwayat inspeksi armada
/// - Rating terpisah (Penumpang vs Barang), Ulasan + Balas Ulasan
/// - Badge kepercayaan, Level (Bronze/Silver/Gold), Statistik vs Rata-rata & Insentif SLA
class DriverFleetTrustScreen extends StatefulWidget {
  final int initialTab;
  final List<dynamic> vehicles;
  final double ratingAvg;

  const DriverFleetTrustScreen({
    super.key,
    this.initialTab = 0,
    required this.vehicles,
    this.ratingAvg = 4.9,
  });

  @override
  State<DriverFleetTrustScreen> createState() => _DriverFleetTrustScreenState();
}

class _DriverFleetTrustScreenState extends State<DriverFleetTrustScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  // Mode Sparepart: aktifkan lebih dari 1 kendaraan sekaligus
  final Set<String> _activeMultiVehicles = {};

  // Kalibrasi kapasitas & tarif custom per plate
  final Map<String, Map<String, dynamic>> _calibratedSpecs = {};

  // Maintenance Log
  final List<Map<String, dynamic>> _maintenanceLogs = [
    {
      'plate': 'KH 1234 AB',
      'type': 'Ganti Oli & Filter',
      'date': '20/12/2026',
      'cost': 650000,
      'km': '84.500 km',
      'note': 'Oli mesin + filter solar diganti rutin',
    },
    {
      'plate': 'KH 8899 TR',
      'type': 'Uji KIR (BLU-e)',
      'date': '05/12/2026',
      'cost': 350000,
      'km': '142.000 km',
      'note': 'Lulus uji rem & emisi Dishub',
    },
  ];

  // Tracking Masa Berlaku Dokumen (Notif H-30 sebelum habis)
  final List<Map<String, dynamic>> _docTrackers = [
    {
      'doc': 'Uji KIR (BLU-e) — Tronton',
      'expiry': '18/01/2027',
      'days_left': 21,
      'status': 'warning',
    },
    {
      'doc': 'Pajak Tahunan STNK',
      'expiry': '10/01/2027',
      'days_left': 13,
      'status': 'warning',
    },
    {
      'doc': 'SIM B2 Umum Sopir',
      'expiry': '14/09/2028',
      'days_left': 625,
      'status': 'ok',
    },
    {
      'doc': 'Asuransi All-Risk Armada',
      'expiry': '30/06/2027',
      'days_left': 184,
      'status': 'ok',
    },
  ];

  // Riwayat Inspeksi
  final List<Map<String, dynamic>> _inspections = [
    {
      'date': '26/12/2026',
      'inspector': 'Tim Safety Pool Palangka Raya',
      'score': '96 / 100 (Layak Jalan)',
      'items': 'Rem Angin ✓ • Ban 85% ✓ • Lampu ✓ • APAR ✓ • Tali Lashing ✓',
    },
    {
      'date': '12/12/2026',
      'inspector': 'Inspeksi Mandiri Mitra',
      'score': '92 / 100 (Layak Jalan)',
      'items': 'Oli ✓ • Air Radiator ✓ • Terpal Anti-Air ✓',
    },
  ];

  // Ulasan Pelanggan + Balas Ulasan
  final List<Map<String, dynamic>> _reviews = [
    {
      'id': 'REV-1',
      'service': 'Barang & Kargo',
      'customer': 'PT Mega Baja Kalimantan',
      'stars': 5,
      'date': 'Hari ini',
      'comment':
          'Muatan 20 ton tiba tepat waktu tanpa lecet, e-POD 4 sisi dan tanda tangan langsung dikirim.',
      'reply': 'Terima kasih atas kepercayaannya Pak, siap melayani ritase berikutnya!',
    },
    {
      'id': 'REV-2',
      'service': 'Travel Penumpang',
      'customer': 'Ibu Sari Wulandari',
      'stars': 5,
      'date': 'Kemarin',
      'comment':
          'AC dingin, mobil sangat bersih, sopir sabar menjemput sampai depan rumah.',
      'reply': '',
    },
    {
      'id': 'REV-3',
      'service': 'Barang & Kargo',
      'customer': 'Toko Bangunan Makmur',
      'stars': 4,
      'date': '3 hari lalu',
      'comment':
          'Pengiriman aman, hanya antre bongkar di gudang sedikit lama karena hujan.',
      'reply': '',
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
    for (final raw in widget.vehicles) {
      if (raw is Map && raw['id'] != null) {
        _activeMultiVehicles.add(raw['id'].toString());
      }
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _showCalibrateVehicleDialog(Map<String, dynamic> v) async {
    final plate = (v['plate_number'] ?? '-').toString();
    final spec = vehicleLoadSpecFor(
      v['vehicle_type'],
      customKg: v['max_cargo_kg'],
    );
    final cur = _calibratedSpecs[plate];
    final kgCtrl = TextEditingController(
      text: (cur?['kg'] ?? spec.defaultMaxKg.round()).toString(),
    );
    final m3Ctrl = TextEditingController(
      text: (cur?['m3'] ?? spec.maxVolumeM3).toString(),
    );
    final dimCtrl = TextEditingController(
      text: (cur?['dim'] ?? spec.maxDimensionsCm).toString(),
    );
    final rateCtrl = TextEditingController(
      text: (cur?['rate'] ?? (spec.modeKey == 'tronton' ? 25000 : 12000))
          .toString(),
    );

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Kalibrasi Kapasitas • $plate'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: kgCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Kapasitas Muat Aktif (Kg)',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: m3Ctrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Volume Kubikasi Aktif (m³)',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: dimCtrl,
                decoration: const InputDecoration(
                  labelText: 'Dimensi Maks Barang (P × L × T cm)',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: rateCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Tarif Dasar per Km / Jenis (Rp)',
                ),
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
            child: const Text('Simpan Kalibrasi'),
          ),
        ],
      ),
    );

    if (ok == true && mounted) {
      setState(() {
        _calibratedSpecs[plate] = {
          'kg': double.tryParse(kgCtrl.text) ?? spec.defaultMaxKg,
          'm3': double.tryParse(m3Ctrl.text) ?? spec.maxVolumeM3,
          'dim': dimCtrl.text.trim(),
          'rate': int.tryParse(rateCtrl.text) ?? 12000,
        };
      });
      DriverSafetyState.instance.addAuditLog(
        event: 'CAPACITY_CALIBRATED',
        note:
            'Kalibrasi armada $plate: ${kgCtrl.text} kg • ${m3Ctrl.text} m³ • ${dimCtrl.text}',
      );
    }
    kgCtrl.dispose();
    m3Ctrl.dispose();
    dimCtrl.dispose();
    rateCtrl.dispose();
  }

  Future<void> _showAddMaintenanceDialog() async {
    String type = 'Servis Berkala';
    final plateCtrl = TextEditingController(
      text: widget.vehicles.isNotEmpty
          ? ((widget.vehicles.first as Map)['plate_number'] ?? 'KH 1234 AB')
              .toString()
          : 'KH 1234 AB',
    );
    final kmCtrl = TextEditingController(text: '92.000 km');
    final costCtrl = TextEditingController(text: '450000');
    final noteCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Catat Maintenance / Servis'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: type,
                  decoration: const InputDecoration(labelText: 'Jenis Perawatan'),
                  items: const [
                    DropdownMenuItem(
                        value: 'Servis Berkala', child: Text('Servis Berkala')),
                    DropdownMenuItem(
                        value: 'Ganti Oli & Filter',
                        child: Text('Ganti Oli & Filter')),
                    DropdownMenuItem(
                        value: 'Pajak STNK', child: Text('Pajak STNK')),
                    DropdownMenuItem(
                        value: 'Uji KIR (BLU-e)',
                        child: Text('Uji KIR (BLU-e)')),
                    DropdownMenuItem(
                        value: 'Ban & Rem', child: Text('Ban & Rem')),
                  ],
                  onChanged: (v) {
                    if (v != null) setD(() => type = v);
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: plateCtrl,
                  decoration: const InputDecoration(labelText: 'Plat Armada'),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: kmCtrl,
                        decoration:
                            const InputDecoration(labelText: 'Odometer'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: costCtrl,
                        keyboardType: TextInputType.number,
                        decoration:
                            const InputDecoration(labelText: 'Biaya (Rp)'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: noteCtrl,
                  decoration: const InputDecoration(labelText: 'Catatan'),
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
              child: const Text('Simpan Log'),
            ),
          ],
        ),
      ),
    );

    if (ok == true && mounted) {
      final now = DateTime.now();
      setState(() {
        _maintenanceLogs.insert(0, {
          'plate': plateCtrl.text.trim(),
          'type': type,
          'date':
              '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}',
          'cost': int.tryParse(costCtrl.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0,
          'km': kmCtrl.text.trim(),
          'note': noteCtrl.text.trim().isEmpty
              ? 'Perawatan terjadwal selesai'
              : noteCtrl.text.trim(),
        });
      });
    }
    plateCtrl.dispose();
    kmCtrl.dispose();
    costCtrl.dispose();
    noteCtrl.dispose();
  }

  Future<void> _showReplyReviewDialog(Map<String, dynamic> rev) async {
    final ctrl = TextEditingController(text: rev['reply']?.toString() ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Balas Ulasan ${rev['customer']}'),
        content: TextField(
          controller: ctrl,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: 'Tulis Balasan / Klarifikasi Mitra',
            hintText: 'Terima kasih atas masukannya...',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Kirim Balasan'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      setState(() => rev['reply'] = ctrl.text.trim());
    }
    ctrl.dispose();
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
          'Armada, Rating & Kepercayaan',
          style: TextStyle(color: Colors.white),
        ),
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          labelColor: AppColors.goGreenGlow,
          unselectedLabelColor: Colors.white70,
          indicatorColor: AppColors.goGreenGlow,
          tabs: const [
            Tab(text: 'Armada & Kalibrasi'),
            Tab(text: 'Servis & H-30'),
            Tab(text: 'Rating & Ulasan'),
            Tab(text: 'Badge & Level'),
          ],
        ),
      ),
      body: AppViewport(
        child: TabBarView(
          controller: _tabController,
          children: [
            _buildFleetCalibrationTab(),
            _buildMaintenanceAndDocsTab(),
            _buildRatingReviewsTab(),
            _buildBadgesLevelSlaTab(),
          ],
        ),
      ),
    );
  }

  // ==================== TAB 1: ARMADA, KALIBRASI & MODE SPAREPART ====================
  Widget _buildFleetCalibrationTab() {
    final displayVehicles = widget.vehicles.isNotEmpty
        ? widget.vehicles
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList()
        : [
            {
              'id': 'demo-1',
              'vehicle_type': 'mpv',
              'vehicle_name': 'Toyota Innova Reborn',
              'plate_number': 'KH 1234 AB',
              'max_cargo_kg': 250,
            },
            {
              'id': 'demo-2',
              'vehicle_type': 'flatbed_truck',
              'vehicle_name': 'Hino 500 Tronton',
              'plate_number': 'KH 8899 TR',
              'max_cargo_kg': 25000,
            },
          ];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.goBlueSoft,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(
            children: [
              const Icon(Icons.layers_rounded, color: AppColors.goBlueDark),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Mode Sparepart (Multi-Armada): Aktifkan ${_activeMultiVehicles.length} dari ${displayVehicles.length} kendaraan sekaligus agar tetap menerima order sesuai kapasitas kalibrasi.',
                  style: const TextStyle(
                    fontSize: 11.8,
                    fontWeight: FontWeight.w700,
                    color: AppColors.goBlueDark,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        ...displayVehicles.map((v) {
          final vid = (v['id'] ?? '').toString();
          final plate = (v['plate_number'] ?? '-').toString();
          final vType = (v['vehicle_type'] ?? 'mpv').toString();
          final baseSpec = vehicleLoadSpecFor(vType, customKg: v['max_cargo_kg']);
          final cal = _calibratedSpecs[plate];
          final kg = (cal?['kg'] as num?)?.toDouble() ?? baseSpec.defaultMaxKg;
          final m3 = (cal?['m3'] as num?)?.toDouble() ?? baseSpec.maxVolumeM3;
          final dim = (cal?['dim'] ?? baseSpec.maxDimensionsCm).toString();
          final rate =
              (cal?['rate'] as int?) ?? (baseSpec.modeKey == 'tronton' ? 25000 : 12000);
          final isOn = _activeMultiVehicles.contains(vid);

          return Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: isOn ? AppColors.goGreen : AppColors.cardBorder,
              ),
              boxShadow: softCardShadow(),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: vehicleCategoryColor(vType).withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(
                        isCargoVehicleType(vType)
                            ? Icons.local_shipping_rounded
                            : Icons.directions_car_filled_rounded,
                        color: vehicleCategoryColor(vType),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${v['vehicle_name']} • $plate',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 14,
                            ),
                          ),
                          Text(
                            '${vehicleCategoryLabel(vType)} • Tarif ${formatRupiah(rate)}/km',
                            style: const TextStyle(
                              fontSize: 11.8,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Switch(
                      value: isOn,
                      activeTrackColor: AppColors.goGreen,
                      onChanged: (val) => setState(() {
                        if (val) {
                          _activeMultiVehicles.add(vid);
                        } else {
                          _activeMultiVehicles.remove(vid);
                        }
                      }),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Kapasitas Aktif: ${formatCargoCapacity(kg)} • ${m3.toStringAsFixed(1)} m³ • Dimensi $dim',
                  style: const TextStyle(
                    fontSize: 11.8,
                    fontWeight: FontWeight.w700,
                    color: AppColors.goBlueDark,
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () => _showCalibrateVehicleDialog(v),
                    icon: const Icon(Icons.tune_rounded, size: 17),
                    label: const Text('Kalibrasi Kapasitas & Tarif'),
                  ),
                ),
              ],
            ),
          );
        }),
      ],
    );
  }

  // ==================== TAB 2: MAINTENANCE, EXPIRY H-30 & INSPEKSI ====================
  Widget _buildMaintenanceAndDocsTab() {
    final warningCount =
        _docTrackers.where((d) => (d['days_left'] as int) <= 30).length;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (warningCount > 0)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: AppColors.dangerSoft,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppColors.danger.withValues(alpha: 0.45)),
            ),
            child: Row(
              children: [
                const Icon(Icons.notifications_active_rounded,
                    color: AppColors.danger),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Pengingat H-30: $warningCount dokumen kendaraan akan habis dalam < 30 hari! Segera perpanjang agar operasional tidak terhenti.',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: AppColors.danger,
                    ),
                  ),
                ),
              ],
            ),
          ),
        const Text(
          'Tracking Masa Berlaku Dokumen (Alert H-30)',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
        ),
        const SizedBox(height: 8),
        ..._docTrackers.map((d) {
          final days = d['days_left'] as int;
          final warn = days <= 30;
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: warn ? AppColors.goOrange : AppColors.cardBorder,
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        d['doc'] as String,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                        ),
                      ),
                      Text(
                        'Berlaku s/d ${d['expiry']}',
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
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: warn ? AppColors.goOrangeSoft : AppColors.goGreenSoft,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    warn ? 'H-$days Segera Urus' : '$days hari lagi',
                    style: TextStyle(
                      fontSize: 10.8,
                      fontWeight: FontWeight.w800,
                      color: warn ? AppColors.goOrange : AppColors.goGreenDark,
                    ),
                  ),
                ),
              ],
            ),
          );
        }),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Maintenance Log (Servis, Oli, Pajak, KIR)',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
            ),
            TextButton.icon(
              onPressed: _showAddMaintenanceDialog,
              icon: const Icon(Icons.add_circle_rounded, size: 17),
              label: const Text('Catat'),
            ),
          ],
        ),
        ..._maintenanceLogs.map((m) {
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.cardBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '${m['type']} • ${m['plate']}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13.2,
                      ),
                    ),
                    Text(
                      formatRupiah(m['cost']),
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: AppColors.goBlueDark,
                      ),
                    ),
                  ],
                ),
                Text(
                  '${m['date']} • ${m['km']} • ${m['note']}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          );
        }),
        const SizedBox(height: 14),
        const Text(
          'Riwayat Inspeksi Kelayakan Armada',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
        ),
        const SizedBox(height: 8),
        ..._inspections.map((ins) {
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.goGreen.withValues(alpha: 0.4)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      ins['score'] as String,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: AppColors.goGreenDark,
                        fontSize: 13,
                      ),
                    ),
                    Text(
                      ins['date'] as String,
                      style: const TextStyle(
                        fontSize: 11.2,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
                Text(
                  ins['inspector'] as String,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  ins['items'] as String,
                  style: const TextStyle(
                    fontSize: 11.2,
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

  // ==================== TAB 3: RATING PER LAYANAN & BALAS ULASAN ====================
  Widget _buildRatingReviewsTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Skor Terpisah: Penumpang vs Barang
        Row(
          children: [
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppColors.goGreen.withValues(alpha: 0.4)),
                  boxShadow: softCardShadow(),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Rating Penumpang',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.goGreenDark,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${widget.ratingAvg.toStringAsFixed(2)} ★',
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const Text(
                      'Kenyamanan • AC • Ramah',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppColors.goBlue.withValues(alpha: 0.4)),
                  boxShadow: softCardShadow(),
                ),
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Rating Barang/Kargo',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.goBlueDark,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      '4.88 ★',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    Text(
                      'Utuh • Bongkar Rapi • e-POD',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        const Text(
          'Ulasan Pelanggan (Bisa Dibalas untuk Klarifikasi)',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
        ),
        const SizedBox(height: 8),
        ..._reviews.map((rev) {
          final stars = rev['stars'] as int;
          final reply = (rev['reply'] ?? '').toString();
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
                  children: [
                    Expanded(
                      child: Text(
                        rev['customer'] as String,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.5,
                        ),
                      ),
                    ),
                    Row(
                      children: List.generate(
                        5,
                        (i) => Icon(
                          i < stars
                              ? Icons.star_rounded
                              : Icons.star_outline_rounded,
                          size: 15,
                          color: AppColors.goOrange,
                        ),
                      ),
                    ),
                  ],
                ),
                Text(
                  '${rev['service']} • ${rev['date']}',
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  rev['comment'] as String,
                  style: const TextStyle(fontSize: 12.6),
                ),
                if (reply.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.goGreenSoft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      'Balasan Anda: $reply',
                      style: const TextStyle(
                        fontSize: 11.8,
                        fontWeight: FontWeight.w600,
                        color: AppColors.goGreenDark,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: () => _showReplyReviewDialog(rev),
                    icon: const Icon(Icons.reply_rounded, size: 16),
                    label: Text(reply.isEmpty ? 'Balas Ulasan' : 'Ubah Balasan'),
                  ),
                ),
              ],
            ),
          );
        }),
      ],
    );
  }

  // ==================== TAB 4: BADGE, LEVEL, BENCHMARK & INSENTIF SLA ====================
  Widget _buildBadgesLevelSlaTab() {
    const badges = [
      ('Top Driver', Icons.emoji_events_rounded, AppColors.goOrange, true),
      ('Fast Response', Icons.bolt_rounded, AppColors.goBlueDark, true),
      ('Damage-Free', Icons.verified_user_rounded, AppColors.goGreenDark, true),
      ('On-Time', Icons.timer_rounded, AppColors.goPurple, true),
    ];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Level Mitra (Bronze -> Silver -> Gold)
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFFB45309), Color(0xFFF59E0B)],
            ),
            borderRadius: BorderRadius.circular(22),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Level Mitra: GOLD PARTNER',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w900,
                      fontSize: 15.5,
                    ),
                  ),
                  Icon(Icons.workspace_premium_rounded,
                      color: Colors.white, size: 28),
                ],
              ),
              SizedBox(height: 6),
              Text(
                'Bronze ✓ → Silver ✓ → Gold Aktif (Bonus Mingguan +Rp 75rb & Prioritas Order B2B)',
                style: TextStyle(color: Colors.white, fontSize: 12),
              ),
              SizedBox(height: 8),
              LinearProgressIndicator(
                value: 0.86,
                backgroundColor: Colors.white24,
                color: Colors.white,
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        const Text(
          'Badge Kepercayaan Mitra',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: badges.map((b) {
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: b.$3.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: b.$3.withValues(alpha: 0.45)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(b.$2, size: 16, color: b.$3),
                  const SizedBox(width: 6),
                  Text(
                    '${b.$1} ✓',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 12,
                      color: b.$3,
                    ),
                  ),
                ],
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 16),
        // Statistik Perbandingan vs Rata-rata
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
                'Statistik Anda vs Rata-Rata Mitra Area',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
              ),
              const SizedBox(height: 12),
              _benchmarkRow('Kecepatan Respon Order (SLA)', '18 dtk', '45 dtk', 0.92),
              _benchmarkRow('Ketepatan Waktu (On-Time)', '97%', '88%', 0.97),
              _benchmarkRow('Kargo Utuh (Damage-Free)', '99,4%', '94%', 0.99),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // Insentif Kecepatan Respon (SLA)
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.goGreenSoft,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppColors.goGreen.withValues(alpha: 0.4)),
          ),
          child: const Row(
            children: [
              Icon(Icons.bolt_rounded, color: AppColors.goGreenDark, size: 24),
              SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Insentif Kecepatan Respon (SLA) TERCAPAI ✓',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                        color: AppColors.goGreenDark,
                      ),
                    ),
                    Text(
                      'Respon rata-rata < 30 detik membuka bonus SLA +Rp 25.000/minggu otomatis ke dompet!',
                      style: TextStyle(fontSize: 11.6),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _benchmarkRow(
    String label,
    String mine,
    String avg,
    double ratio,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(label,
                  style: const TextStyle(
                      fontSize: 12.2, fontWeight: FontWeight.w700)),
              Text(
                'Anda: $mine (Rata²: $avg)',
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: AppColors.goGreenDark,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 7,
              backgroundColor: AppColors.surfaceBg,
              color: AppColors.goGreen,
            ),
          ),
        ],
      ),
    );
  }
}
