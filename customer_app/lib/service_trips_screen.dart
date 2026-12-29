import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app_theme.dart';
import 'booking_sheet.dart';
import 'format_utils.dart';

class ServiceTripsScreen extends StatefulWidget {
  final String serviceType;
  final String serviceTitle;
  final String? initialVehicleFilter;
  final bool preferInstant;
  final bool preferPoolService;
  final String? initialOrigin;
  final String? initialDest;

  const ServiceTripsScreen({
    super.key,
    required this.serviceType,
    required this.serviceTitle,
    this.initialVehicleFilter,
    this.preferInstant = false,
    this.preferPoolService = false,
    this.initialOrigin,
    this.initialDest,
  });

  @override
  State<ServiceTripsScreen> createState() => _ServiceTripsScreenState();
}

class _ServiceTripsScreenState extends State<ServiceTripsScreen> {
  final _supabase = Supabase.instance.client;
  final _originFilterCtrl = TextEditingController();
  final _destFilterCtrl = TextEditingController();

  List<Map<String, dynamic>> _trips = [];
  DateTime? _selectedDate;
  late String _vehicleFilter; // 'all', 'mpv', 'minibus', 'dump_truck', 'flatbed_truck', 'other_cargo'
  String _sortBy = 'time'; // 'time' or 'price'
  bool _isLoading = true;

  static const _cargoTypes = {
    'pickup',
    'box_truck',
    'dump_truck',
    'flatbed_truck',
  };

  static const Map<String, String> _vehicleTypeLabels = {
    'mpv': 'Travel MPV',
    'minibus': 'Minibus (Hiace / Elf)',
    'pickup': 'Pick Up (1,5 Ton • 4 m³)',
    'box_truck': 'Truk Sedang (5 Ton • 14 m³)',
    'dump_truck': 'Truk Besar / Dump (12 Ton • 22 m³)',
    'flatbed_truck': 'Truk Tronton (25 Ton • 45 m³)',
  };

  @override
  void initState() {
    super.initState();
    _vehicleFilter = widget.initialVehicleFilter ?? 'all';
    if (widget.initialOrigin != null) {
      _originFilterCtrl.text = widget.initialOrigin!;
    }
    if (widget.initialDest != null) {
      _destFilterCtrl.text = widget.initialDest!;
    }
    _fetchFilteredTrips();
  }

  @override
  void dispose() {
    _originFilterCtrl.dispose();
    _destFilterCtrl.dispose();
    super.dispose();
  }

  num _numericPrice(Map<String, dynamic> trip) {
    if (widget.serviceType == 'charter' || widget.serviceType == 'full_cargo') {
      return (trip['charter_price'] as num? ?? 0);
    }
    if (widget.serviceType == 'parcel') {
      return (trip['price_per_kg'] as num? ?? 0);
    }
    return (trip['price_per_seat'] as num? ?? 0);
  }

  bool _matchesService(Map<String, dynamic> trip) {
    if (_selectedDate != null) {
      final dt =
          DateTime.tryParse(trip['departure_time']?.toString() ?? '')?.toLocal();
      if (dt == null ||
          dt.year != _selectedDate!.year ||
          dt.month != _selectedDate!.month ||
          dt.day != _selectedDate!.day) {
        return false;
      }
    }
    final vehicle = trip['vehicles'] is Map ? trip['vehicles'] as Map : null;
    final vehicleType = (vehicle?['vehicle_type'] ?? 'mpv').toString();
    final isCargo = _cargoTypes.contains(vehicleType);
    final availSeats = (trip['available_seats'] as num? ?? 0).toInt();
    final availCargo = (trip['available_cargo_kg'] as num? ?? 0).toDouble();

    if (widget.serviceType == 'full_cargo') {
      if (!isCargo || availCargo <= 0) return false;
    } else if (widget.serviceType == 'seat' || widget.serviceType == 'charter') {
      if (isCargo || availSeats <= 0) return false;
    } else if (widget.serviceType == 'parcel') {
      if (availCargo <= 0) return false;
    }

    // Fine-grained vehicle filter (Travel MPV / Minibus / Dump Truck / Tronton / Other)
    if (_vehicleFilter == 'other_cargo') {
      return vehicleType == 'pickup' || vehicleType == 'box_truck';
    } else if (_vehicleFilter != 'all') {
      return vehicleType == _vehicleFilter;
    }
    return true;
  }

  Future<void> _fetchFilteredTrips() async {
    setState(() => _isLoading = true);
    try {
      var query = _supabase
          .from('trips')
          .select(
            '*, users(full_name, partner_status), vehicles(vehicle_name, plate_number, vehicle_type)',
          )
          .eq('status', 'scheduled');

      final originQuery = _originFilterCtrl.text.trim();
      final destQuery = _destFilterCtrl.text.trim();

      if (originQuery.isNotEmpty) {
        query = query.ilike('origin_city', '%$originQuery%');
      }
      if (destQuery.isNotEmpty) {
        query = query.ilike('dest_city', '%$destQuery%');
      }

      final data = await query.order('departure_time', ascending: true);
      final rawList = List.from(data);
      final filtered = rawList
          .map((item) => Map<String, dynamic>.from(item as Map))
          .where((trip) {
            final u = trip['users'] is Map ? trip['users'] as Map : null;
            final pStatus = (u?['partner_status'] ?? 'verified').toString().toLowerCase();
            if (pStatus == 'suspended' || pStatus == 'expired_docs' || pStatus == 'pending_verification') {
              return false;
            }
            final kapasitas = (trip['kapasitas'] as num?)?.toInt();
            final terisi = (trip['terisi'] as num?)?.toInt() ?? 0;
            if (kapasitas != null && kapasitas > 0 && terisi >= kapasitas) {
              return false;
            }
            return _matchesService(trip);
          })
          .toList();

      if (_sortBy == 'price') {
        filtered.sort((a, b) => _numericPrice(a).compareTo(_numericPrice(b)));
      }

      if (!mounted) return;
      setState(() {
        _trips = filtered;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memuat jadwal: $e')),
      );
    }
  }

  String _formatPrice(Map<String, dynamic> trip) {
    final vehicle = trip['vehicles'] is Map ? trip['vehicles'] as Map : null;
    final vehicleType = (vehicle?['vehicle_type'] ?? 'mpv').toString();

    if (widget.serviceType == 'full_cargo') {
      final suffix = isDumpTruckType(vehicleType) ? '/Rit' : '/Trip';
      return '${formatRupiah(trip['charter_price'] ?? 0)}$suffix';
    }
    if (widget.serviceType == 'charter') {
      return '${formatRupiah(trip['charter_price'] ?? 0)}/Mobil';
    }
    if (widget.serviceType == 'parcel') {
      return '${formatRupiah(trip['price_per_kg'] ?? 0)}/Kg';
    }
    return '${formatRupiah(trip['price_per_seat'] ?? 0)}/Kursi';
  }

  void _swapCities() {
    final tmp = _originFilterCtrl.text;
    _originFilterCtrl.text = _destFilterCtrl.text;
    _destFilterCtrl.text = tmp;
    _fetchFilteredTrips();
  }

  bool _isSameDay(DateTime? a, DateTime b) {
    if (a == null) return false;
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  Future<void> _pickDateFilter() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate ?? now,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 90)),
    );
    if (picked == null) return;
    setState(() => _selectedDate = picked);
    _fetchFilteredTrips();
  }

  List<MapEntry<String, String>> _vehicleFilterOptions() {
    if (widget.serviceType == 'seat' || widget.serviceType == 'charter') {
      return const [
        MapEntry('all', 'Semua Travel'),
        MapEntry('mpv', 'Travel MPV'),
        MapEntry('minibus', 'Minibus'),
      ];
    }
    if (widget.serviceType == 'full_cargo') {
      return const [
        MapEntry('all', 'Semua Barang'),
        MapEntry('pickup', 'Pick Up'),
        MapEntry('box_truck', 'Truk Sedang'),
        MapEntry('dump_truck', 'Truk Besar / Dump'),
        MapEntry('flatbed_truck', 'Tronton'),
      ];
    }
    return const [
      MapEntry('all', 'Semua Armada'),
      MapEntry('mpv', 'Travel'),
      MapEntry('pickup', 'Pick Up'),
      MapEntry('box_truck', 'Truk Sedang'),
      MapEntry('dump_truck', 'Dump Truck'),
      MapEntry('flatbed_truck', 'Tronton'),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final today = DateTime.now();
    final tomorrow = today.add(const Duration(days: 1));
    final filterOpts = _vehicleFilterOptions();

    return Scaffold(
      backgroundColor: AppColors.surfaceBg,
      appBar: AppBar(
        title: Text(widget.serviceTitle),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Urutkan',
            icon: const Icon(Icons.sort_rounded),
            initialValue: _sortBy,
            onSelected: (val) {
              setState(() => _sortBy = val);
              _fetchFilteredTrips();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'time',
                child: Text('Urutkan: Jadwal Terdekat'),
              ),
              PopupMenuItem(
                value: 'price',
                child: Text('Urutkan: Tarif Termurah'),
              ),
            ],
          ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Muat Ulang',
            onPressed: _fetchFilteredTrips,
          ),
        ],
      ),
      body: AppViewport(
        child: Column(
          children: [
            // Route Search & Filter Card
            Container(
              margin: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: AppColors.cardBorder),
                boxShadow: softCardShadow(),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Column(
                        children: [
                          Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              color: AppColors.goGreen,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: AppColors.goGreenSoft,
                                width: 3,
                              ),
                            ),
                          ),
                          Container(
                            width: 2,
                            height: 30,
                            margin: const EdgeInsets.symmetric(vertical: 3),
                            color: AppColors.cardBorder,
                          ),
                          Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              color: AppColors.goOrange,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: AppColors.goOrangeSoft,
                                width: 3,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          children: [
                            TextField(
                              controller: _originFilterCtrl,
                              decoration: InputDecoration(
                                hintText: widget.serviceType == 'full_cargo'
                                    ? 'Kota / Lokasi muat...'
                                    : 'Kota asal jemput...',
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 11,
                                ),
                              ),
                              onSubmitted: (_) => _fetchFilteredTrips(),
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              controller: _destFilterCtrl,
                              decoration: InputDecoration(
                                hintText: widget.serviceType == 'full_cargo'
                                    ? 'Kota / Lokasi bongkar...'
                                    : 'Kota tujuan antar...',
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 11,
                                ),
                              ),
                              onSubmitted: (_) => _fetchFilteredTrips(),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Column(
                        children: [
                          IconButton(
                            onPressed: _swapCities,
                            tooltip: 'Tukar Kota',
                            style: IconButton.styleFrom(
                              backgroundColor: AppColors.inputFill,
                              foregroundColor: AppColors.textPrimary,
                            ),
                            icon: const Icon(Icons.swap_vert_rounded, size: 20),
                          ),
                          const SizedBox(height: 6),
                          IconButton.filled(
                            onPressed: _fetchFilteredTrips,
                            tooltip: 'Cari Rute',
                            style: IconButton.styleFrom(
                              backgroundColor: AppColors.goGreen,
                              foregroundColor: Colors.white,
                            ),
                            icon: const Icon(Icons.search_rounded, size: 20),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  // Vehicle Type Filter Chips
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: filterOpts.map((opt) {
                        final selected = _vehicleFilter == opt.key;
                        return Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(opt.value),
                            selected: selected,
                            onSelected: (_) {
                              setState(() => _vehicleFilter = opt.key);
                              _fetchFilteredTrips();
                            },
                          ),
                        );
                      }).toList(),
                    ),
                  ),

                  const SizedBox(height: 8),
                  // Quick Date Filter Chips
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        ChoiceChip(
                          label: const Text('Semua Tanggal'),
                          selected: _selectedDate == null,
                          onSelected: (_) {
                            setState(() => _selectedDate = null);
                            _fetchFilteredTrips();
                          },
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: const Text('Hari Ini'),
                          selected: _isSameDay(_selectedDate, today),
                          onSelected: (_) {
                            setState(() => _selectedDate = today);
                            _fetchFilteredTrips();
                          },
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: const Text('Besok'),
                          selected: _isSameDay(_selectedDate, tomorrow),
                          onSelected: (_) {
                            setState(() => _selectedDate = tomorrow);
                            _fetchFilteredTrips();
                          },
                        ),
                        const SizedBox(width: 8),
                        ActionChip(
                          avatar: const Icon(
                            Icons.calendar_month_rounded,
                            size: 16,
                            color: AppColors.goGreenDark,
                          ),
                          label: Text(
                            _selectedDate != null &&
                                    !_isSameDay(_selectedDate, today) &&
                                    !_isSameDay(_selectedDate, tomorrow)
                                ? '${_selectedDate!.day.toString().padLeft(2, '0')}/'
                                    '${_selectedDate!.month.toString().padLeft(2, '0')}/'
                                    '${_selectedDate!.year}'
                                : 'Pilih Tanggal',
                          ),
                          onPressed: _pickDateFilter,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // Daftar Jadwal
            Expanded(
              child: RefreshIndicator(
                color: AppColors.goGreen,
                onRefresh: _fetchFilteredTrips,
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator())
                    : _trips.isEmpty
                        ? ListView(
                            padding: const EdgeInsets.all(28),
                            children: [
                              const SizedBox(height: 36),
                              Center(
                                child: Container(
                                  padding: const EdgeInsets.all(20),
                                  decoration: const BoxDecoration(
                                    color: AppColors.goGreenSoft,
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.event_busy_rounded,
                                    size: 42,
                                    color: AppColors.goGreen,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 16),
                              Text(
                                'Belum Ada Armada ${widget.serviceTitle}',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 16,
                                ),
                              ),
                              const SizedBox(height: 6),
                              const Text(
                                'Coba ubah filter jenis armada/kota atau tarik ke bawah untuk menyegarkan jadwal.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: AppColors.textSecondary,
                                  fontSize: 13,
                                ),
                              ),
                              if (_vehicleFilter != 'all') ...[
                                const SizedBox(height: 14),
                                Center(
                                  child: OutlinedButton(
                                    onPressed: () {
                                      setState(() => _vehicleFilter = 'all');
                                      _fetchFilteredTrips();
                                    },
                                    child: const Text('Tampilkan Semua Armada'),
                                  ),
                                ),
                              ],
                            ],
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                            itemCount: _trips.length,
                            itemBuilder: (ctx, idx) {
                              return _buildTripCard(_trips[idx]);
                            },
                          ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTripCard(Map<String, dynamic> trip) {
    final driverName = (trip['users']?['full_name'] ?? 'Mitra Sopir').toString();
    final initial = driverName.isNotEmpty ? driverName[0].toUpperCase() : 'M';
    final vehicle = trip['vehicles'] is Map ? trip['vehicles'] as Map : null;
    final vehicleName = (vehicle?['vehicle_name'] ?? 'Armada').toString();
    final plateNumber = (vehicle?['plate_number'] ?? '-').toString();
    final vehicleType = (vehicle?['vehicle_type'] ?? 'mpv').toString();
    final typeLabel = _vehicleTypeLabels[vehicleType] ?? vehicleType;
    final catColor = vehicleCategoryColor(vehicleType);
    final isCargo = _cargoTypes.contains(vehicleType);
    final isDump = isDumpTruckType(vehicleType);
    final isTronton = vehicleType == 'flatbed_truck';
    final cargoKg = trip['available_cargo_kg'] ?? 0;

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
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
          // Top Category Tag + Price Tag
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: catColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isDump
                          ? Icons.fire_truck_rounded
                          : (isCargo
                              ? Icons.local_shipping_rounded
                              : Icons.directions_car_filled_rounded),
                      size: 13,
                      color: catColor,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      vehicleCategoryLabel(vehicleType),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: catColor,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.goGreenSoft,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  _formatPrice(trip),
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.goGreenDark,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Route & Time
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(
                  color: AppColors.goGreen,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  '${trip['origin_city']}',
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6),
                child: Icon(
                  Icons.arrow_forward_rounded,
                  size: 16,
                  color: AppColors.textSecondary,
                ),
              ),
              Flexible(
                child: Text(
                  '${trip['dest_city']}',
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Icon(
                Icons.schedule_rounded,
                size: 14,
                color: isCargo ? AppColors.goOrange : AppColors.goBlueDark,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  isCargo
                      ? 'Jadwal Fleksibel • ${formatDepartureTime(trip['departure_time'])}'
                      : 'Berangkat: ${formatDepartureTime(trip['departure_time'])}',
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),

          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Divider(height: 1, color: AppColors.cardBorder),
          ),

          // Driver & Vehicle Info
          Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: AppColors.goBlueSoft,
                child: Text(
                  initial,
                  style: const TextStyle(
                    color: AppColors.goBlueDark,
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            driverName,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13.5,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.goGreenSoft,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: const Text(
                            'Izin Valid ✓',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: AppColors.goGreenDark,
                            ),
                          ),
                        ),
                      ],
                    ),
                    Text(
                      '$typeLabel • $vehicleName ($plateNumber)',
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                    const Text(
                      'Jadwal & tarif ditetapkan Mitra • Bayar langsung ke Mitra',
                      style: TextStyle(
                        color: AppColors.goBlueDark,
                        fontSize: 10.8,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 12),

          // Smart Capacity Chips + Pill CTA
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (!isCargo) ...[
                      _buildMetaChip(
                        Icons.event_seat_rounded,
                        '${trip['available_seats']} Kursi',
                        AppColors.goGreenSoft,
                        AppColors.goGreenDark,
                      ),
                      _buildMetaChip(
                        Icons.luggage_rounded,
                        'Bagasi ${formatCargoCapacity(cargoKg)}',
                        AppColors.goBlueSoft,
                        AppColors.goBlueDark,
                      ),
                    ] else if (isDump) ...[
                      _buildMetaChip(
                        Icons.scale_rounded,
                        '${formatCargoCapacity(cargoKg)} (${estimateDumpCubic(cargoKg)})',
                        AppColors.goOrangeSoft,
                        AppColors.goOrange,
                      ),
                      _buildMetaChip(
                        Icons.hardware_rounded,
                        'Bak Hidrolik',
                        AppColors.goBlueSoft,
                        AppColors.goBlueDark,
                      ),
                    ] else if (isTronton) ...[
                      _buildMetaChip(
                        Icons.scale_rounded,
                        'Maks ${formatCargoCapacity(cargoKg)}',
                        AppColors.goPurpleSoft,
                        AppColors.goPurple,
                      ),
                      _buildMetaChip(
                        Icons.verified_outlined,
                        'Muatan Berat',
                        AppColors.goBlueSoft,
                        AppColors.goBlueDark,
                      ),
                    ] else ...[
                      _buildMetaChip(
                        Icons.inventory_2_outlined,
                        'Maks ${formatCargoCapacity(cargoKg)}',
                        AppColors.goBlueSoft,
                        AppColors.goBlueDark,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 8,
                  ),
                ),
                onPressed: () {
                  showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => BookingSheet(
                      trip: trip,
                      serviceType: widget.serviceType,
                      initialInstantMode: widget.preferInstant,
                      preferPoolService: widget.preferPoolService,
                      onSuccess: _fetchFilteredTrips,
                    ),
                  );
                },
                child: const Text('Pesan'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMetaChip(
    IconData icon,
    String text,
    Color bg,
    Color fg,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: 4),
          Text(
            text,
            style: TextStyle(
              fontSize: 11.2,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}
