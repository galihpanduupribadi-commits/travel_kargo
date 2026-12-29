import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app_theme.dart';
import 'format_utils.dart';

/// Fitur Pelanggan untuk:
/// 1. Broadcast Order ke Job Pool (langsung masuk ke semua Driver Online di area)
/// 2. Kontrak / Rental Carteran (Per Jam / Hari / Bulan) untuk Pelanggan Bisnis (B2B)
class BusinessRentalBroadcastScreen extends StatefulWidget {
  final int initialTab;

  const BusinessRentalBroadcastScreen({super.key, this.initialTab = 0});

  @override
  State<BusinessRentalBroadcastScreen> createState() =>
      _BusinessRentalBroadcastScreenState();
}

class _BusinessRentalBroadcastScreenState
    extends State<BusinessRentalBroadcastScreen>
    with SingleTickerProviderStateMixin {
  final _supabase = Supabase.instance.client;
  late final TabController _tabController;

  // Tab 1: Broadcast Order ke Job Pool
  String _broadcastMode = 'pickup'; // penumpang | pickup | truk | tronton
  final _bOriginCtrl = TextEditingController(text: 'Palangka Raya');
  final _bDestCtrl = TextEditingController(text: 'Banjarmasin');
  final _bLoadCtrl = TextEditingController(text: '900 Kg • 2,5 m³');
  final _bPriceCtrl = TextEditingController(text: '450000');
  String _bPayment = 'COD';
  bool _sendingBroadcast = false;
  final List<Map<String, dynamic>> _sentBroadcasts = [];

  // Tab 2: Kontrak / Rental Carteran (Jam / Hari / Bulan)
  String _periodType = 'Harian'; // Per Jam | Harian | Bulanan
  int _durationCount = 3;
  String _rentalFleet = 'pickup'; // penumpang | pickup | truk | tronton
  bool _includeDriver = true;
  bool _includeBbm = false;
  bool _includeHelper = false;
  final _companyCtrl = TextEditingController();
  final _routeAreaCtrl = TextEditingController(
    text: 'Distribusi Area Palangka Raya – Sampit',
  );
  bool _sendingContract = false;
  final List<Map<String, dynamic>> _submittedContracts = [];

  static const Map<String, Map<String, dynamic>> _fleetTariffs = {
    'penumpang': {
      'label': 'Travel MPV / HiAce (6–14 Kursi)',
      'hour': 125000,
      'day': 950000,
      'month': 16500000,
    },
    'pickup': {
      'label': 'Pick Up (1,5 Ton • 4 m³)',
      'hour': 95000,
      'day': 550000,
      'month': 11500000,
    },
    'truk': {
      'label': 'Truk Sedang / Dump (5–12 Ton)',
      'hour': 220000,
      'day': 1550000,
      'month': 28500000,
    },
    'tronton': {
      'label': 'Truk Tronton (25 Ton • 45 m³)',
      'hour': 420000,
      'day': 3200000,
      'month': 52000000,
    },
  };

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 1),
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    _bOriginCtrl.dispose();
    _bDestCtrl.dispose();
    _bLoadCtrl.dispose();
    _bPriceCtrl.dispose();
    _companyCtrl.dispose();
    _routeAreaCtrl.dispose();
    super.dispose();
  }

  int get _estimatedContractRate {
    final t = _fleetTariffs[_rentalFleet]!;
    final baseUnit = _periodType == 'Per Jam'
        ? (t['hour'] as int)
        : (_periodType == 'Harian' ? (t['day'] as int) : (t['month'] as int));
    var total = baseUnit * _durationCount;
    if (_includeBbm) total = (total * 1.18).round();
    if (_includeHelper) {
      total += (_periodType == 'Bulanan' ? 3500000 : 120000) * _durationCount;
    }
    if (!_includeDriver) total = (total * 0.85).round();
    // Diskon B2B otomatis untuk durasi panjang
    if (_periodType == 'Bulanan' && _durationCount >= 3) {
      total = (total * 0.90).round();
    } else if (_periodType == 'Harian' && _durationCount >= 5) {
      total = (total * 0.92).round();
    }
    return total;
  }

  Future<void> _sendJobPoolBroadcast() async {
    final origin = _bOriginCtrl.text.trim();
    final dest = _bDestCtrl.text.trim();
    final price =
        int.tryParse(_bPriceCtrl.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    if (origin.isEmpty || dest.isEmpty || price <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Lengkapi asal, tujuan, dan tarif penawaran order.'),
        ),
      );
      return;
    }

    setState(() => _sendingBroadcast = true);
    final jobId =
        'JP-${DateTime.now().millisecondsSinceEpoch.toString().substring(8)}';
    final userName =
        _supabase.auth.currentUser?.userMetadata?['full_name']?.toString() ??
            'Pelanggan';

    final payload = {
      'id': jobId,
      'mode': _broadcastMode,
      'title': 'Broadcast ${_broadcastMode.toUpperCase()}: $origin → $dest',
      'origin': origin,
      'dest': dest,
      'distance_km': 5.5,
      'load_spec': _bLoadCtrl.text.trim().isEmpty
          ? 'Sesuai armada'
          : _bLoadCtrl.text.trim(),
      'price': price,
      'payment': _bPayment,
      'status': 'open',
      'customer': userName,
      'created_label': 'Baru dikirim',
    };

    try {
      final ch = _supabase.channel('logistics-job-pool');
      final subReady = Completer<void>();
      ch.subscribe((status, [_]) {
        if (status == RealtimeSubscribeStatus.subscribed && !subReady.isCompleted) {
          subReady.complete();
        }
      });
      await subReady.future.timeout(
        const Duration(seconds: 2),
        onTimeout: () {},
      );
      await ch.sendBroadcastMessage(event: 'new_job', payload: payload);
      await _supabase.removeChannel(ch);
    } catch (_) {}

    try {
      await _supabase.from('job_pool_broadcasts').insert(payload);
    } catch (_) {}

    if (!mounted) return;
    setState(() {
      _sendingBroadcast = false;
      _sentBroadcasts.insert(0, payload);
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Order #$jobId di-broadcast ke semua Driver Online moda ${_broadcastMode.toUpperCase()}!',
        ),
        backgroundColor: AppColors.goGreenDark,
      ),
    );
  }

  Future<void> _submitBusinessContract() async {
    final company = _companyCtrl.text.trim();
    final route = _routeAreaCtrl.text.trim();
    if (company.isEmpty || route.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Isi nama perusahaan/instansi dan area rute kontrak.'),
        ),
      );
      return;
    }

    setState(() => _sendingContract = true);
    final cid =
        'CTR-${DateTime.now().millisecondsSinceEpoch.toString().substring(8)}';
    final fleetInfo = _fleetTariffs[_rentalFleet]!;
    final unitSuffix = _periodType == 'Per Jam'
        ? 'Jam'
        : (_periodType == 'Harian' ? 'Hari' : 'Bulan');
    final includes = <String>[
      if (_includeDriver) 'Sopir',
      if (_includeBbm) 'BBM',
      if (_includeHelper) 'Helper Bongkar-Muat',
    ];

    final payload = {
      'id': cid,
      'company': company,
      'period_type': _periodType,
      'duration': '$_durationCount $unitSuffix',
      'vehicle_mode': _rentalFleet,
      'vehicle_label': fleetInfo['label'],
      'route': route,
      'rate': _estimatedContractRate,
      'include_note': includes.isEmpty
          ? 'Lepas kunci / unit saja'
          : 'Termasuk ${includes.join(' + ')}',
      'status': 'open',
    };

    try {
      final ch = _supabase.channel('logistics-contract-rentals');
      final subReady = Completer<void>();
      ch.subscribe((status, [_]) {
        if (status == RealtimeSubscribeStatus.subscribed && !subReady.isCompleted) {
          subReady.complete();
        }
      });
      await subReady.future.timeout(
        const Duration(seconds: 2),
        onTimeout: () {},
      );
      await ch.sendBroadcastMessage(event: 'new_contract', payload: payload);
      await _supabase.removeChannel(ch);
    } catch (_) {}

    try {
      await _supabase.from('contract_rentals').insert(payload);
    } catch (_) {}

    if (!mounted) return;
    setState(() {
      _sendingContract = false;
      _submittedContracts.insert(0, payload);
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Permintaan Kontrak $cid dikirim ke jaringan Mitra Bisnis!',
        ),
        backgroundColor: AppColors.goGreenDark,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surfaceBg,
      appBar: AppBar(
        title: const Text('Job Pool & Kontrak Bisnis'),
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(text: 'Broadcast Job Pool'),
            Tab(text: 'Kontrak / Carteran'),
          ],
        ),
      ),
      body: AppViewport(
        child: TabBarView(
          controller: _tabController,
          children: [
            _buildBroadcastTab(),
            _buildContractRentalTab(),
          ],
        ),
      ),
    );
  }

  Widget _buildBroadcastTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [AppColors.goGreenDeep, AppColors.goGreenDark],
            ),
            borderRadius: BorderRadius.circular(20),
          ),
          child: const Row(
            children: [
              Icon(Icons.sensors_rounded, color: AppColors.goGreenGlow, size: 26),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Broadcast ke Semua Driver Online',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Order langsung masuk ke Job Pool driver aktif sesuai moda & radius area.',
                      style: TextStyle(color: Colors.white70, fontSize: 11.8),
                    ),
                  ],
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
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Target Armada Driver Online',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: const [
                  ('penumpang', 'Penumpang'),
                  ('pickup', 'Pick Up'),
                  ('truk', 'Truk / Dump'),
                  ('tronton', 'Tronton'),
                ].map((m) {
                  return ChoiceChip(
                    label: Text(m.$2),
                    selected: _broadcastMode == m.$1,
                    onSelected: (_) => setState(() => _broadcastMode = m.$1),
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _bOriginCtrl,
                decoration: const InputDecoration(
                  labelText: 'Lokasi Jemput / Asal',
                  prefixIcon: Icon(Icons.my_location_rounded),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _bDestCtrl,
                decoration: const InputDecoration(
                  labelText: 'Lokasi Tujuan',
                  prefixIcon: Icon(Icons.flag_rounded),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _bLoadCtrl,
                decoration: const InputDecoration(
                  labelText: 'Spesifikasi Muatan / Penumpang',
                  hintText: 'Contoh: 1,2 Ton • 3,5 m³ • 220×150×100 cm',
                  prefixIcon: Icon(Icons.inventory_2_outlined),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _bPriceCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Penawaran Tarif (Rp)',
                  prefixIcon: Icon(Icons.payments_outlined),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                children: ['Cash', 'COD', 'QRIS', 'Transfer'].map((p) {
                  return ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(p),
                    selected: _bPayment == p,
                    onSelected: (_) => setState(() => _bPayment = p),
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _sendingBroadcast ? null : _sendJobPoolBroadcast,
                icon: const Icon(Icons.campaign_rounded),
                label: Text(
                  _sendingBroadcast
                      ? 'Mengirim Broadcast...'
                      : 'Kirim Broadcast ke Driver Online',
                ),
              ),
            ],
          ),
        ),
        if (_sentBroadcasts.isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text(
            'Broadcast Aktif Anda',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
          ),
          const SizedBox(height: 8),
          ..._sentBroadcasts.map((j) {
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(13),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.goGreen),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${j['id']} • ${j['origin']} → ${j['dest']}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                          ),
                        ),
                        Text(
                          '${j['load_spec']} • ${j['payment']}',
                          style: const TextStyle(
                            fontSize: 11.8,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    formatRupiah(j['price']),
                    style: const TextStyle(
                      fontWeight: FontWeight.w900,
                      color: AppColors.goGreenDark,
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ],
    );
  }

  Widget _buildContractRentalTab() {
    final maxDur =
        _periodType == 'Per Jam' ? 12 : (_periodType == 'Harian' ? 14 : 12);
    final safeDur = _durationCount.clamp(1, maxDur);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(15),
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
                      'Kontrak / Rental Carteran Bisnis',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Sewa armada dedicated per Jam, Harian, atau Bulanan + e-Faktur B2B.',
                      style: TextStyle(color: Colors.white70, fontSize: 11.8),
                    ),
                  ],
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
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '1. Skema Durasi Kontrak',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
              ),
              const SizedBox(height: 8),
              SegmentedButton<String>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 'Per Jam', label: Text('Per Jam')),
                  ButtonSegment(value: 'Harian', label: Text('Harian')),
                  ButtonSegment(value: 'Bulanan', label: Text('Bulanan')),
                ],
                selected: {_periodType},
                onSelectionChanged: (sel) => setState(() {
                  _periodType = sel.first;
                  _durationCount =
                      _periodType == 'Per Jam' ? 6 : (_periodType == 'Harian' ? 3 : 1);
                }),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Lama Sewa: $safeDur ${_periodType == 'Per Jam' ? 'Jam' : (_periodType == 'Harian' ? 'Hari' : 'Bulan')}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                  if ((_periodType == 'Bulanan' && safeDur >= 3) ||
                      (_periodType == 'Harian' && safeDur >= 5))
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
                        _periodType == 'Bulanan'
                            ? 'Diskon Korporat -10%'
                            : 'Diskon Kontrak -8%',
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.goGreenDark,
                        ),
                      ),
                    ),
                ],
              ),
              Slider(
                value: safeDur.toDouble(),
                min: 1,
                max: maxDur.toDouble(),
                divisions: (maxDur - 1).clamp(1, 30),
                activeColor: AppColors.goBlueDark,
                onChanged: (v) => setState(() => _durationCount = v.round()),
              ),
              const SizedBox(height: 8),
              const Text(
                '2. Pilih Jenis Armada Carteran',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: _fleetTariffs.entries.map((e) {
                  return ChoiceChip(
                    label: Text(e.value['label'] as String),
                    selected: _rentalFleet == e.key,
                    onSelected: (_) => setState(() => _rentalFleet = e.key),
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: _includeDriver,
                onChanged: (v) => setState(() => _includeDriver = v ?? true),
                title: const Text('Termasuk Driver Bersertifikat'),
              ),
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: _includeBbm,
                onChanged: (v) => setState(() => _includeBbm = v ?? false),
                title: const Text('Paket All-In BBM (+18%)'),
              ),
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: _includeHelper,
                onChanged: (v) => setState(() => _includeHelper = v ?? false),
                title: const Text('Tambahan Helper Bongkar-Muat'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _companyCtrl,
                decoration: const InputDecoration(
                  labelText: 'Nama Perusahaan / Instansi / PIC',
                  hintText: 'Contoh: PT Kalimantan Konstruksi',
                  prefixIcon: Icon(Icons.apartment_rounded),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _routeAreaCtrl,
                decoration: const InputDecoration(
                  labelText: 'Area Operasional / Rute Utama',
                  prefixIcon: Icon(Icons.route_rounded),
                ),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.goGreenSoft,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Estimasi Nilai Kontrak',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      formatRupiah(_estimatedContractRate),
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        color: AppColors.goGreenDark,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: _sendingContract ? null : _submitBusinessContract,
                icon: const Icon(Icons.handshake_rounded),
                label: Text(
                  _sendingContract
                      ? 'Mengirim Pengajuan...'
                      : 'Ajukan Kontrak Carteran B2B',
                ),
              ),
            ],
          ),
        ),
        if (_submittedContracts.isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text(
            'Pengajuan Kontrak Anda',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
          ),
          const SizedBox(height: 8),
          ..._submittedContracts.map((c) {
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(13),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.goBlue),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${c['id']} • ${c['company']} (${c['period_type']} - ${c['duration']})',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                  ),
                  Text(
                    '${c['vehicle_label']} • ${c['include_note']}',
                    style: const TextStyle(
                      fontSize: 11.8,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    formatRupiah(c['rate']),
                    style: const TextStyle(
                      fontWeight: FontWeight.w900,
                      color: AppColors.goGreenDark,
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ],
    );
  }
}
