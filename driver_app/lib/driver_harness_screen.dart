import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app_theme.dart';
import 'driver_route_map_screen.dart';
import 'driver_commission_invoice_screen.dart';
import 'format_utils.dart';

/// Pusat Harness Logistik Mitra:
/// 1. Job Pool Broadcast Area (Realtime sesuai mode & radius online)
/// 2. O-D & Rute Harian (poin-poin destinasi)
/// 3. Kontrak / Rental Carteran (Jam / Hari / Bulan) untuk Pelanggan Bisnis
/// 4. Rating + Review, Badge Special Skill, dan Setoran & Komisi Transparan
class DriverHarnessScreen extends StatefulWidget {
  final int initialTab;
  final bool isOnline;
  final String onlineMode; // penumpang | pickup | truk | tronton
  final double radiusKm;
  final Duration activeWorkDuration;
  final double ratingAvg;
  final List<dynamic> vehicles;
  final List<dynamic> activeTrips;
  final List<dynamic> activeOrders;
  final Set<String> selectedSkills;
  final ValueChanged<bool>? onOnlineChanged;
  final ValueChanged<String>? onModeChanged;
  final ValueChanged<double>? onRadiusChanged;
  final ValueChanged<Set<String>>? onSkillsChanged;

  const DriverHarnessScreen({
    super.key,
    this.initialTab = 0,
    required this.isOnline,
    required this.onlineMode,
    required this.radiusKm,
    required this.activeWorkDuration,
    required this.ratingAvg,
    required this.vehicles,
    required this.activeTrips,
    required this.activeOrders,
    required this.selectedSkills,
    this.onOnlineChanged,
    this.onModeChanged,
    this.onRadiusChanged,
    this.onSkillsChanged,
  });

  @override
  State<DriverHarnessScreen> createState() => _DriverHarnessScreenState();
}

class _DriverHarnessScreenState extends State<DriverHarnessScreen>
    with SingleTickerProviderStateMixin {
  final _supabase = Supabase.instance.client;
  late final TabController _tabController;

  late bool _isOnline;
  late String _onlineMode;
  late double _radiusKm;
  late Set<String> _skills;

  RealtimeChannel? _jobPoolChannel;
  RealtimeChannel? _contractChannel;

  // 1. Job Pool Broadcast list
  final List<Map<String, dynamic>> _jobPool = [
    {
      'id': 'JP-8801',
      'mode': 'penumpang',
      'title': 'Travel Door-to-Door 4 Penumpang',
      'origin': 'Palangka Raya (Jl. Yos Sudarso)',
      'dest': 'Banjarmasin (Bandara Syamsudin Noor)',
      'distance_km': 4.2,
      'load_spec': '4 Kursi • 3 Koper',
      'price': 560000,
      'payment': 'QRIS',
      'status': 'open',
      'customer': 'Rombongan PT Kalteng Makmur',
      'created_label': 'Baru saja',
    },
    {
      'id': 'JP-8802',
      'mode': 'pickup',
      'title': 'Kirim Stok Dapur & Bahan Kering',
      'origin': 'Pasar Kahayan, Palangka Raya',
      'dest': 'Resto Borneo & 2 Cabang (Multi-Drop)',
      'distance_km': 6.8,
      'load_spec': '850 Kg • 2,4 m³ • 180×120×100 cm',
      'price': 245000,
      'payment': 'COD',
      'status': 'open',
      'customer': 'Dapur Nusantara Group',
      'created_label': '2 menit lalu',
    },
    {
      'id': 'JP-8803',
      'mode': 'truk',
      'title': 'Material Proyek: Pasir & Batu Split',
      'origin': 'Quarry Tangkiling Km 32',
      'dest': 'Proyek Perumahan Tjilik Riwut Km 10',
      'distance_km': 19.5,
      'load_spec': '9,5 Ton • 11 m³ • Dump Hidrolik',
      'price': 1150000,
      'payment': 'Transfer',
      'status': 'open',
      'customer': 'CV Karya Mandiri Konstruksi',
      'created_label': '5 menit lalu',
    },
    {
      'id': 'JP-8804',
      'mode': 'tronton',
      'title': 'Angkut Baja Ringan & Semen Proyek B2B',
      'origin': 'Pelabuhan Trisakti Banjarmasin',
      'dest': 'Gudang Distribusi Sampit',
      'distance_km': 42.0,
      'load_spec': '22 Ton • 38 m³ • 900×240×210 cm',
      'price': 6800000,
      'payment': 'DP 30% + Transfer',
      'status': 'open',
      'customer': 'PT Mega Baja Kalimantan',
      'created_label': '8 menit lalu',
    },
  ];

  // 2. O-D & Rute Harian
  int _selectedDayIndex = 0; // 0: Hari Ini, 1: Besok, 2: Lusa
  final List<Map<String, dynamic>> _customOdStops = [];

  // 3. Kontrak / Rental Carteran Bisnis
  final List<Map<String, dynamic>> _contracts = [
    {
      'id': 'CTR-201',
      'company': 'PT Sawit Jaya Abadi',
      'period_type': 'Bulanan',
      'duration': '3 Bulan (26 Hari/Bln)',
      'vehicle_mode': 'tronton',
      'vehicle_label': 'Tronton 25 Ton',
      'route': 'Estate Katingan ↔ Pelabuhan Sampit',
      'rate': 42000000,
      'include_note': 'Termasuk Sopir + Helper • BBM ditanggung penyewa',
      'status': 'open',
    },
    {
      'id': 'CTR-202',
      'company': 'Distributor Sembako Berkah',
      'period_type': 'Harian',
      'duration': '5 Hari Kerja',
      'vehicle_mode': 'pickup',
      'vehicle_label': 'Pick Up 1,5 Ton',
      'route': 'Multi-Drop Toko Dalam Kota Palangka Raya',
      'rate': 2250000,
      'include_note': 'Termasuk Sopir + Jasa Bongkar-Muat',
      'status': 'open',
    },
    {
      'id': 'CTR-203',
      'company': 'Kantor Konsultan Infrastruktur',
      'period_type': 'Per Jam',
      'duration': '10 Jam Carteran',
      'vehicle_mode': 'penumpang',
      'vehicle_label': 'HiAce Commuter (14 Kursi)',
      'route': 'Kunjungan Lapangan 4 Titik Palangka Raya – Pulang Pisau',
      'rate': 1450000,
      'include_note': 'All-in Sopir + BBM',
      'status': 'open',
    },
  ];

  // 4. Special Skills & Reviews
  static const List<Map<String, dynamic>> _allSkillBadges = [
    {
      'id': 'bongkar_muat',
      'label': 'Ahli Bongkar-Muat',
      'icon': Icons.fitness_center_rounded,
      'color': AppColors.goOrange,
    },
    {
      'id': 'sim_b2',
      'label': 'Driver Truk Bersertifikat (SIM B2)',
      'icon': Icons.verified_user_rounded,
      'color': AppColors.goBlueDark,
    },
    {
      'id': 'tronton_heavy',
      'label': 'Spesialis Tronton & Alat Berat',
      'icon': Icons.local_shipping_rounded,
      'color': AppColors.goPurple,
    },
    {
      'id': 'fragile_care',
      'label': 'Handling Fragile & Elektronik',
      'icon': Icons.shield_rounded,
      'color': AppColors.goGreenDark,
    },
    {
      'id': 'long_haul_24h',
      'label': 'Travel Jarak Jauh 24 Jam',
      'icon': Icons.nightlight_round,
      'color': Color(0xFF0F766E),
    },
    {
      'id': 'material_proyek',
      'label': 'Kargo Material Proyek & Dump',
      'icon': Icons.construction_rounded,
      'color': Color(0xFFB45309),
    },
  ];

  static const List<Map<String, dynamic>> _customerReviews = [
    {
      'name': 'Hendra Wijaya (PT Borneo Logistik)',
      'rating': 5,
      'date': 'Hari ini',
      'comment':
          'Pengiriman material tepat waktu, sopir sigap bantu koordinasi bongkar di gudang.',
      'service': 'Tronton B2B',
    },
    {
      'name': 'Siti Rahmawati',
      'rating': 5,
      'date': 'Kemarin',
      'comment':
          'Mobil travel bersih, penjemputan door-to-door cepat dan rute sangat efisien.',
      'service': 'Travel Penumpang',
    },
    {
      'name': 'CV Sinar Bangunan',
      'rating': 4,
      'date': '3 hari lalu',
      'comment':
          'Dump truck aman sampai lokasi proyek, laporan posisi GPS selalu update.',
      'service': 'Dump Truck',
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
    _isOnline = widget.isOnline;
    _onlineMode = widget.onlineMode;
    _radiusKm = widget.radiusKm;
    _skills = Set<String>.from(widget.selectedSkills);
    _subscribeRealtimePools();
    _loadOptionalDbPools();
  }

  void _subscribeRealtimePools() {
    _jobPoolChannel = _supabase
        .channel('logistics-job-pool')
        .onBroadcast(
          event: 'new_job',
          callback: (payload) {
            if (!mounted) return;
            final job = Map<String, dynamic>.from(payload);
            final id = job['id']?.toString() ?? '';
            if (id.isEmpty) return;
            setState(() {
              _jobPool.removeWhere((e) => e['id'] == id);
              _jobPool.insert(0, job);
            });
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Broadcast Order Baru masuk area: ${job['title'] ?? 'Order'}!',
                ),
                backgroundColor: AppColors.goGreenDark,
              ),
            );
          },
        )
        .onBroadcast(
          event: 'job_claimed',
          callback: (payload) {
            if (!mounted) return;
            final id = payload['id']?.toString() ?? '';
            final by = payload['claimed_by']?.toString() ?? 'Mitra lain';
            setState(() {
              for (final j in _jobPool) {
                if (j['id'] == id) {
                  j['status'] = 'claimed';
                  j['claimed_by'] = by;
                }
              }
            });
          },
        )
        .subscribe();

    _contractChannel = _supabase
        .channel('logistics-contract-rentals')
        .onBroadcast(
          event: 'new_contract',
          callback: (payload) {
            if (!mounted) return;
            final c = Map<String, dynamic>.from(payload);
            final id = c['id']?.toString() ?? '';
            if (id.isEmpty) return;
            setState(() {
              _contracts.removeWhere((e) => e['id'] == id);
              _contracts.insert(0, c);
            });
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Permintaan Kontrak/Carteran baru dari ${c['company'] ?? 'Pelanggan Bisnis'}!',
                ),
                backgroundColor: AppColors.goBlueDark,
              ),
            );
          },
        )
        .subscribe();
  }

  Future<void> _loadOptionalDbPools() async {
    try {
      final jobs = await _supabase
          .from('job_pool_broadcasts')
          .select()
          .order('created_at', ascending: false)
          .limit(20);
      if (mounted && (jobs as List).isNotEmpty) {
        setState(() {
          for (final row in jobs) {
            final m = Map<String, dynamic>.from(row as Map);
            final id = m['id']?.toString() ?? '';
            if (id.isNotEmpty && !_jobPool.any((e) => e['id'] == id)) {
              _jobPool.insert(0, m);
            }
          }
        });
      }
    } catch (_) {}

    try {
      final rows = await _supabase
          .from('contract_rentals')
          .select()
          .order('created_at', ascending: false)
          .limit(20);
      if (mounted && (rows as List).isNotEmpty) {
        setState(() {
          for (final row in rows) {
            final m = Map<String, dynamic>.from(row as Map);
            final id = m['id']?.toString() ?? '';
            if (id.isNotEmpty && !_contracts.any((e) => e['id'] == id)) {
              _contracts.insert(0, m);
            }
          }
        });
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    if (_jobPoolChannel != null) _supabase.removeChannel(_jobPoolChannel!);
    if (_contractChannel != null) _supabase.removeChannel(_contractChannel!);
    _tabController.dispose();
    super.dispose();
  }

  void _setOnline(bool val) {
    setState(() => _isOnline = val);
    widget.onOnlineChanged?.call(val);
  }

  void _setMode(String mode) {
    final autoRad = defaultRadiusForOnlineMode(mode);
    setState(() {
      _onlineMode = mode;
      _radiusKm = autoRad;
    });
    widget.onModeChanged?.call(mode);
    widget.onRadiusChanged?.call(autoRad);
  }

  void _setRadius(double val) {
    setState(() => _radiusKm = val);
    widget.onRadiusChanged?.call(val);
  }

  void _toggleSkill(String skillId) {
    setState(() {
      if (_skills.contains(skillId)) {
        _skills.remove(skillId);
      } else {
        _skills.add(skillId);
      }
    });
    widget.onSkillsChanged?.call(Set<String>.from(_skills));
  }

  Future<void> _claimBroadcastJob(Map<String, dynamic> job) async {
    if (!_isOnline) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Aktifkan status Go-Online terlebih dahulu untuk mengambil order.'),
        ),
      );
      return;
    }
    final id = job['id']?.toString() ?? '';
    final uid = _supabase.auth.currentUser?.id ?? 'mitra';

    setState(() {
      job['status'] = 'claimed_by_me';
      job['claimed_by'] = 'Anda';
    });

    try {
      await _jobPoolChannel?.sendBroadcastMessage(
        event: 'job_claimed',
        payload: {'id': id, 'claimed_by': uid},
      );
    } catch (_) {}

    try {
      await _supabase
          .from('job_pool_broadcasts')
          .update({'status': 'claimed', 'claimed_by': uid})
          .eq('id', id);
    } catch (_) {}

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Order #$id berhasil diambil! Siapkan armada sesuai spesifikasi muatan.',
        ),
        backgroundColor: AppColors.goGreenDark,
      ),
    );
  }

  void _simulateAreaBroadcast() {
    final nowCode = DateTime.now().millisecondsSinceEpoch.toString().substring(9);
    final spec = vehicleLoadSpecFor(_onlineMode);
    final simulated = {
      'id': 'JP-$nowCode',
      'mode': _onlineMode,
      'title': _onlineMode == 'penumpang'
          ? 'Broadcast Cepat: Travel 3 Penumpang'
          : (_onlineMode == 'pickup'
              ? 'Broadcast Cepat: Pindahan & Kargo Ringan'
              : (_onlineMode == 'truk'
                  ? 'Broadcast Cepat: Distribusi Material Gudang'
                  : 'Broadcast Cepat: Muatan Berat Tronton B2B')),
      'origin': 'Palangka Raya (Titik Area Terdekat)',
      'dest': _onlineMode == 'tronton'
          ? 'Sampit (Kawasan Industri)'
          : 'Banjarmasin / Tujuan Dalam Area',
      'distance_km': (_radiusKm * 0.35).clamp(1.5, _radiusKm - 1),
      'load_spec':
          '${formatCargoCapacity(spec.defaultMaxKg * 0.7)} • ${(spec.maxVolumeM3 * 0.65).toStringAsFixed(1)} m³',
      'price': _onlineMode == 'tronton'
          ? 5200000
          : (_onlineMode == 'truk'
              ? 1350000
              : (_onlineMode == 'pickup' ? 320000 : 420000)),
      'payment': 'COD / Transfer',
      'status': 'open',
      'customer': 'Pelanggan Area Radius ${_radiusKm.round()} km',
      'created_label': 'Baru masuk',
    };
    setState(() => _jobPool.insert(0, simulated));
  }

  Future<void> _showAddOdStopDialog() async {
    final originCtrl = TextEditingController(text: 'Pool Utama Palangka Raya');
    final destCtrl = TextEditingController();
    final timeCtrl = TextEditingController(text: '09:00');
    final noteCtrl = TextEditingController();

    final added = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tambah Poin O-D Rute Harian'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: originCtrl,
                decoration: const InputDecoration(
                  labelText: 'Titik Asal (Origin)',
                  prefixIcon: Icon(Icons.my_location_rounded),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: destCtrl,
                decoration: const InputDecoration(
                  labelText: 'Titik Destinasi (Destination)',
                  hintText: 'Contoh: Gudang Km 12 / Pelabuhan',
                  prefixIcon: Icon(Icons.flag_rounded),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: timeCtrl,
                decoration: const InputDecoration(
                  labelText: 'Jam Target',
                  hintText: '09:00',
                  prefixIcon: Icon(Icons.schedule_rounded),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: noteCtrl,
                decoration: const InputDecoration(
                  labelText: 'Catatan Muatan / PIC',
                  prefixIcon: Icon(Icons.notes_rounded),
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
            onPressed: () {
              if (destCtrl.text.trim().isEmpty) return;
              Navigator.pop(ctx, true);
            },
            child: const Text('Simpan Rute'),
          ),
        ],
      ),
    );

    if (added == true && mounted) {
      setState(() {
        _customOdStops.add({
          'day': _selectedDayIndex,
          'origin': originCtrl.text.trim(),
          'dest': destCtrl.text.trim(),
          'time': timeCtrl.text.trim(),
          'note': noteCtrl.text.trim(),
        });
      });
    }
    originCtrl.dispose();
    destCtrl.dispose();
    timeCtrl.dispose();
    noteCtrl.dispose();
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
          'Harness Logistik Mitra',
          style: TextStyle(color: Colors.white),
        ),
        bottom: TabBar(
          controller: _tabController,
          labelColor: AppColors.goGreenGlow,
          unselectedLabelColor: Colors.white70,
          indicatorColor: AppColors.goGreenGlow,
          isScrollable: true,
          tabs: const [
            Tab(text: 'Job Pool'),
            Tab(text: 'O-D Harian'),
            Tab(text: 'Kontrak B2B'),
            Tab(text: 'Skill & Setoran'),
          ],
        ),
      ),
      body: AppViewport(
        child: TabBarView(
          controller: _tabController,
          children: [
            _buildJobPoolTab(),
            _buildDailyOdTab(),
            _buildContractsTab(),
            _buildProfileSkillsSetoranTab(),
          ],
        ),
      ),
    );
  }

  // ==================== TAB 1: JOB POOL BROADCAST ====================
  Widget _buildJobPoolTab() {
    final matchingJobs = _jobPool.where((j) {
      final modeMatch = j['mode'] == _onlineMode || j['mode'] == 'all';
      final dist = (j['distance_km'] as num?)?.toDouble() ?? 0;
      return modeMatch && dist <= _radiusKm;
    }).toList();

    final otherJobs =
        _jobPool.where((j) => !matchingJobs.contains(j)).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
      children: [
        // Go-Online + Mode + Radius Control Box
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: _isOnline ? AppColors.goGreen : AppColors.cardBorder,
              width: _isOnline ? 1.5 : 1,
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
                      color: _isOnline
                          ? AppColors.goGreenSoft
                          : AppColors.surfaceBg,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.sensors_rounded,
                      color: _isOnline
                          ? AppColors.goGreen
                          : AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _isOnline
                              ? 'Status: ONLINE (Menerima Broadcast)'
                              : 'Status: OFFLINE',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13.8,
                            color: _isOnline
                                ? AppColors.goGreenDark
                                : AppColors.textSecondary,
                          ),
                        ),
                        Text(
                          'Jam kerja aktif: ${formatWorkDuration(widget.activeWorkDuration)}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: _isOnline,
                    activeTrackColor: AppColors.goGreen,
                    onChanged: _setOnline,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Text(
                'Kendaraan Online Aktif:',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: const [
                  ('penumpang', 'Penumpang'),
                  ('pickup', 'Pick Up'),
                  ('truk', 'Truk'),
                  ('tronton', 'Tronton'),
                ].map((item) {
                  return ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(item.$2),
                    selected: _onlineMode == item.$1,
                    onSelected: (_) => _setMode(item.$1),
                  );
                }).toList(),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Radius Area Otomatis',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.goBlueSoft,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '${_radiusKm.round()} km',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: AppColors.goBlueDark,
                      ),
                    ),
                  ),
                ],
              ),
              Slider(
                value: _radiusKm.clamp(5, 200),
                min: 5,
                max: 200,
                divisions: 39,
                activeColor: AppColors.goGreen,
                onChanged: _setRadius,
              ),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _simulateAreaBroadcast,
                      icon: const Icon(Icons.campaign_rounded, size: 17),
                      label: const Text('Tes Broadcast Masuk'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'Job Pool Cocok Area Anda (${matchingJobs.length})',
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
        ),
        const SizedBox(height: 8),
        if (!_isOnline)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.goOrangeSoft,
              borderRadius: BorderRadius.circular(18),
            ),
            child: const Text(
              'Anda sedang Offline. Aktifkan toggle Go-Online di atas untuk mengambil order broadcast yang masuk ke area Anda.',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
        const SizedBox(height: 8),
        if (matchingJobs.isEmpty)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppColors.cardBorder),
            ),
            child: const Text(
              'Belum ada order broadcast untuk moda & radius ini. Perlebar radius atau tekan "Tes Broadcast Masuk".',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 12.5),
            ),
          )
        else
          ...matchingJobs.map((j) => _buildJobPoolCard(j, highlight: true)),
        if (otherJobs.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text(
            'Job Pool Moda / Radius Lain (${otherJobs.length})',
            style: const TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 13.5,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          ...otherJobs.map((j) => _buildJobPoolCard(j, highlight: false)),
        ],
      ],
    );
  }

  Widget _buildJobPoolCard(Map<String, dynamic> job, {required bool highlight}) {
    final status = (job['status'] ?? 'open').toString();
    final isOpen = status == 'open';
    final isMine = status == 'claimed_by_me';
    final dist = (job['distance_km'] as num?)?.toDouble() ?? 0;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isMine
              ? AppColors.goGreen
              : (highlight
                  ? AppColors.goBlue.withValues(alpha: 0.45)
                  : AppColors.cardBorder),
        ),
        boxShadow: softCardShadow(),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.goBlueSoft,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${(job['mode'] ?? '').toString().toUpperCase()} • ${dist.toStringAsFixed(1)} km',
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.goBlueDark,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.goGreenSoft,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  (job['payment'] ?? 'Cash').toString(),
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.goGreenDark,
                  ),
                ),
              ),
              const Spacer(),
              Text(
                (job['created_label'] ?? '').toString(),
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            (job['title'] ?? 'Order Broadcast').toString(),
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
          ),
          const SizedBox(height: 4),
          Text(
            '${job['origin']} → ${job['dest']}',
            style: const TextStyle(
              fontSize: 12.2,
              fontWeight: FontWeight.w600,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Muatan: ${job['load_spec']} • Pengirim: ${job['customer']}',
            style: const TextStyle(
              fontSize: 11.8,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                formatRupiah(job['price']),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w900,
                  color: AppColors.goGreenDark,
                ),
              ),
              if (isOpen)
                FilledButton.icon(
                  onPressed: () => _claimBroadcastJob(job),
                  icon: const Icon(Icons.flash_on_rounded, size: 17),
                  label: const Text('Ambil Order'),
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: isMine ? AppColors.goGreenSoft : AppColors.surfaceBg,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    isMine ? 'Order Anda ✓' : 'Diambil Mitra Lain',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 12,
                      color: isMine
                          ? AppColors.goGreenDark
                          : AppColors.textSecondary,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  // ==================== TAB 2: O-D & RUTE HARIAN ====================
  Widget _buildDailyOdTab() {
    final dayLabels = ['Hari Ini', 'Besok', 'Lusa'];
    final now = DateTime.now();
    final targetDay = DateTime(now.year, now.month, now.day)
        .add(Duration(days: _selectedDayIndex));

    final dayTrips = widget.activeTrips.where((t) {
      final dt = DateTime.tryParse(t['departure_time']?.toString() ?? '')
          ?.toLocal();
      if (dt == null) return _selectedDayIndex == 0;
      return dt.year == targetDay.year &&
          dt.month == targetDay.month &&
          dt.day == targetDay.day;
    }).toList();

    final dayCustom = _customOdStops
        .where((s) => s['day'] == _selectedDayIndex)
        .toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
      children: [
        SegmentedButton<int>(
          showSelectedIcon: false,
          segments: List.generate(
            3,
            (i) => ButtonSegment<int>(value: i, label: Text(dayLabels[i])),
          ),
          selected: {_selectedDayIndex},
          onSelectionChanged: (sel) =>
              setState(() => _selectedDayIndex = sel.first),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _showAddOdStopDialog,
                icon: const Icon(Icons.add_location_alt_rounded, size: 18),
                label: const Text('Tambah Poin O-D'),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: () {
                final orders = widget.activeOrders
                    .map((e) => Map<String, dynamic>.from(e as Map))
                    .toList();
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => DriverRouteMapScreen(
                      activeOrders: orders,
                      tripTitle: 'O-D ${dayLabels[_selectedDayIndex]}',
                    ),
                  ),
                );
              },
              icon: const Icon(Icons.alt_route_rounded, size: 18),
              label: const Text('Optimasi Peta'),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          'Poin Destinasi & O-D (${dayLabels[_selectedDayIndex]})',
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
        ),
        const SizedBox(height: 8),
        if (dayTrips.isEmpty && dayCustom.isEmpty)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppColors.cardBorder),
            ),
            child: Text(
              'Belum ada jadwal O-D untuk ${dayLabels[_selectedDayIndex]}. Tambahkan poin destinasi atau buat jadwal di Dasbor.',
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 12.5,
              ),
            ),
          ),
        ...dayTrips.map((t) {
          final m = Map<String, dynamic>.from(t as Map);
          final veh = m['vehicles'] is Map ? m['vehicles'] as Map : null;
          final spec = vehicleLoadSpecFor(veh?['vehicle_type']);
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
                      '${m['origin_city'] ?? '-'} → ${m['dest_city'] ?? '-'}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                      ),
                    ),
                    Text(
                      formatDepartureTime(m['departure_time']),
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.goBlueDark,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Armada: ${veh?['vehicle_name'] ?? '-'} • Maks ${formatCargoCapacity(spec.defaultMaxKg)} (${spec.maxVolumeM3} m³)',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          );
        }),
        ...dayCustom.asMap().entries.map((entry) {
          final idx = entry.key + 1;
          final s = entry.value;
          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppColors.goGreen.withValues(alpha: 0.4)),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 14,
                  backgroundColor: AppColors.goGreenSoft,
                  child: Text(
                    '$idx',
                    style: const TextStyle(
                      fontSize: 12,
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
                        '${s['origin']} → ${s['dest']}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.5,
                        ),
                      ),
                      Text(
                        'Jam ${s['time']}${(s['note'] ?? '').toString().isNotEmpty ? ' • ${s['note']}' : ''}',
                        style: const TextStyle(
                          fontSize: 11.8,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline_rounded, size: 19),
                  onPressed: () => setState(() => _customOdStops.remove(s)),
                ),
              ],
            ),
          );
        }),
        const SizedBox(height: 14),
        // Tabel Kapasitas Muat Armada Saya (kg, m3, dimensi maks)
        const Text(
          'Spesifikasi Kapasitas Muat Armada Anda',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
        ),
        const SizedBox(height: 8),
        if (widget.vehicles.isEmpty)
          const Text(
            'Belum ada armada terdaftar.',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 12.5),
          )
        else
          ...widget.vehicles.map((v) {
            final vm = Map<String, dynamic>.from(v as Map);
            final spec = vehicleLoadSpecFor(
              vm['vehicle_type'],
              customKg: vm['max_cargo_kg'],
            );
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
                  Text(
                    '${vm['vehicle_name']} (${vm['plate_number']}) • ${vehicleCategoryLabel(vm['vehicle_type'])}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13.2,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      _specPill(
                        Icons.scale_rounded,
                        'Maks ${formatCargoCapacity(spec.defaultMaxKg)}',
                      ),
                      _specPill(
                        Icons.view_in_ar_rounded,
                        'Volume ${spec.maxVolumeM3} m³',
                      ),
                      _specPill(
                        Icons.straighten_rounded,
                        'Dimensi ${spec.maxDimensionsCm}',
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

  Widget _specPill(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.surfaceBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: AppColors.goBlueDark),
          const SizedBox(width: 4),
          Text(
            label,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }

  // ==================== TAB 3: KONTRAK / RENTAL CARTERAN B2B ====================
  Widget _buildContractsTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [AppColors.goBlueDark, AppColors.goBlue],
            ),
            borderRadius: BorderRadius.circular(20),
          ),
          child: const Row(
            children: [
              Icon(Icons.business_center_rounded, color: Colors.white, size: 26),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Kontrak & Rental Carteran Bisnis',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 14.5,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Sewa unit per Jam, Harian, atau Bulanan dengan komisi B2B transparan.',
                      style: TextStyle(color: Colors.white70, fontSize: 11.8),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        ..._contracts.map((c) {
          final status = (c['status'] ?? 'open').toString();
          final accepted = status == 'accepted';
          return Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: accepted ? AppColors.goGreen : AppColors.cardBorder,
              ),
              boxShadow: softCardShadow(),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.goPurpleSoft,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '${c['period_type']} • ${c['duration']}',
                        style: const TextStyle(
                          fontSize: 10.8,
                          fontWeight: FontWeight.w800,
                          color: AppColors.goPurple,
                        ),
                      ),
                    ),
                    const Spacer(),
                    Text(
                      (c['vehicle_label'] ?? '').toString(),
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.goBlueDark,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  (c['company'] ?? 'Perusahaan').toString(),
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14.8,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Area/Rute: ${c['route']}',
                  style: const TextStyle(
                    fontSize: 12.2,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  (c['include_note'] ?? '').toString(),
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                const Divider(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Nilai Kontrak',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        Text(
                          formatRupiah(c['rate']),
                          style: const TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w900,
                            color: AppColors.goGreenDark,
                          ),
                        ),
                      ],
                    ),
                    if (!accepted)
                      FilledButton.icon(
                        onPressed: () {
                          setState(() => c['status'] = 'accepted');
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Kontrak ${c['company']} diterima! Tim B2B akan mengirimkan dokumen SPK.',
                              ),
                              backgroundColor: AppColors.goGreenDark,
                            ),
                          );
                        },
                        icon: const Icon(Icons.handshake_rounded, size: 17),
                        label: const Text('Terima Kontrak'),
                      )
                    else
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.goGreenSoft,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text(
                          'Kontrak Aktif ✓',
                          style: TextStyle(
                            color: AppColors.goGreenDark,
                            fontWeight: FontWeight.w800,
                            fontSize: 12,
                          ),
                        ),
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

  // ==================== TAB 4: SKILL BADGE, RATING & SETORAN ====================
  Widget _buildProfileSkillsSetoranTab() {
    double grossActive = 0;
    for (final o in widget.activeOrders) {
      grossActive += ((o['total_price'] as num?) ?? 0).toDouble();
    }
    final estSetoran = (grossActive * 0.15).roundToDouble();
    final estNet = (grossActive - estSetoran).clamp(0.0, double.infinity);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
      children: [
        // Setoran & Komisi Transparan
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
                  Icon(Icons.account_balance_wallet_rounded,
                      color: AppColors.goGreen, size: 20),
                  SizedBox(width: 8),
                  Text(
                    'Setoran & Komisi Transparan',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _rowInfo('Order Aktif Hari Ini', '${widget.activeOrders.length} Trip'),
              _rowInfo('Total Tarif Dibayar Langsung ke Mitra', formatRupiah(grossActive)),
              _rowInfo('Estimasi Invoice Komisi (15%)', '-${formatRupiah(estSetoran)}'),
              const Divider(height: 16),
              _rowInfo('Estimasi Bersih Mitra', formatRupiah(estNet), boldGreen: true),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const DriverCommissionInvoiceScreen(),
                      ),
                    );
                  },
                  icon: const Icon(Icons.receipt_long_rounded, size: 18),
                  label: const Text('Buka Tagihan & Invoice Komisi 15%'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Badge Special Skill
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
              const Text(
                'Badge Special Skill Mitra',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
              ),
              const SizedBox(height: 4),
              const Text(
                'Aktifkan keahlian khusus Anda agar diprioritaskan pada order logistik & B2B.',
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _allSkillBadges.map((b) {
                  final id = b['id'] as String;
                  final active = _skills.contains(id);
                  final color = b['color'] as Color;
                  return FilterChip(
                    selected: active,
                    selectedColor: color.withValues(alpha: 0.16),
                    checkmarkColor: color,
                    avatar: Icon(b['icon'] as IconData, size: 15, color: color),
                    label: Text(
                      b['label'] as String,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: active ? color : AppColors.textPrimary,
                      ),
                    ),
                    onSelected: (_) => _toggleSkill(id),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Rating & Review Pelanggan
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
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Rating & Ulasan Pelanggan',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.goOrangeSoft,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.star_rounded,
                          color: AppColors.goOrange,
                          size: 16,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '${widget.ratingAvg.toStringAsFixed(2)} / 5.0',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ..._customerReviews.map((r) {
                final stars = r['rating'] as int;
                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceBg,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              r['name'] as String,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 12.8,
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
                                size: 14,
                                color: AppColors.goOrange,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        r['comment'] as String,
                        style: const TextStyle(fontSize: 12.2),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${r['service']} • ${r['date']}',
                        style: const TextStyle(
                          fontSize: 10.8,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ],
          ),
        ),
      ],
    );
  }

  Widget _rowInfo(String label, String value, {bool boldGreen = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 12.5,
              color: AppColors.textSecondary,
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: boldGreen ? 15 : 12.8,
              fontWeight: FontWeight.w800,
              color: boldGreen ? AppColors.goGreenDark : AppColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
