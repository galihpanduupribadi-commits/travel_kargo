import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher/url_launcher.dart';
import 'app_theme.dart';
import 'storage_helper.dart';
import 'cargo_tender_screen.dart';
import 'chat_notifier.dart';
import 'driver_auth_screen.dart';
import 'driver_compliance_growth_screen.dart';
import 'driver_dashboard_widgets.dart';
import 'driver_fleet_trust_screen.dart';
import 'driver_harness_screen.dart';
import 'driver_live_tracking_screen.dart';
import 'driver_onboarding_screen.dart';
import 'driver_order_management_screen.dart';
import 'driver_planning_b2b_screen.dart';
import 'driver_route_map_screen.dart';
import 'driver_safety_screen.dart';
import 'driver_commission_invoice_screen.dart';
import 'epod_capture_screen.dart';
import 'format_utils.dart';
import 'my_bookings_screen.dart';
import 'order_chat_screen.dart';
import 'settings_screen.dart';
import 'tronton_bid_mode_screen.dart';

class DriverHomeScreen extends StatefulWidget {
  const DriverHomeScreen({super.key});

  @override
  State<DriverHomeScreen> createState() => _DriverHomeScreenState();
}

class _DriverHomeScreenState extends State<DriverHomeScreen> {
  final _supabase = Supabase.instance.client;
  int _navIndex = 0; // 0: Beranda, 1: Order, 2: Invoice, 3: Armada & Akun

  Map<String, dynamic>? _wallet;
  double _unpaidCommissionTotal = 0;
  int _unpaidInvoiceCount = 0;
  String _partnerStatus = 'pending_verification';
  String? _suspendedReason;
  int _expiringDocCount = 0;
  List<dynamic> _vehicles = [];
  List<dynamic> _trips = [];
  List<dynamic> _pastTrips = [];
  bool _showPastTrips = false;
  List<dynamic> _activeBookings = [];
  List<Map<String, dynamic>> _allOrdersCache = [];
  int _todayTripCount = 0;
  int _todayCompletedCount = 0;
  double _todayNetIncome = 0;
  bool _isOnline = true;
  bool _isSiagaMode = false; // Tetap terima order, notif senyap
  bool _isRestMode = false; // Mode istirahat: jeda order, notif tetap disimpan
  String? _activeVehicleId; // Portofolio kendaraan yang dipakai hari ini
  final List<Map<String, String>> _blockedSlots = [
    {'range': '12:00 – 13:00', 'reason': 'Istirahat Siang'},
  ];
  String _onlineMode = 'penumpang'; // penumpang | pickup | truk | tronton
  double _autoRadiusKm = 15;
  Duration _activeWorkDuration = const Duration(minutes: 42);
  Timer? _workTimer;
  Timer? _gps30sTimer;
  RealtimeChannel? _fleetGpsChannel;
  Set<String> _selectedSkills = {'bongkar_muat', 'sim_b2'};
  final Set<String> _updatingOrderIds = <String>{};
  RealtimeChannel? _walletChannel;
  bool _isLoading = true;

  static const Map<String, String> _vehicleTypeLabels = {
    'mpv': 'Travel MPV (Avanza / Innova)',
    'minibus': 'Minibus Travel (Hiace / Elf)',
    'pickup': 'Pick Up (1,5 Ton • 4 m³)',
    'box_truck': 'Truk Sedang (Engkel / Box • 5 Ton)',
    'dump_truck': 'Truk Besar / Dump Truck (12 Ton)',
    'flatbed_truck': 'Truk Tronton (Muatan Berat • 25 Ton)',
  };

  bool _isCargoVehicle(String type) {
    return type == 'pickup' ||
        type == 'box_truck' ||
        type == 'dump_truck' ||
        type == 'flatbed_truck';
  }

  @override
  void initState() {
    super.initState();
    _loadDashboardData();
    _subscribeWalletRealtime();
    _startWorkTimer();
    _startGps30sTelemetry();
  }

  void _startGps30sTelemetry() {
    _gps30sTimer?.cancel();
    _fleetGpsChannel = _supabase.channel('fleet-gps-telemetry').subscribe();
    _pushGps30sPing(initial: true);
    _gps30sTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _pushGps30sPing(),
    );
  }

  Future<void> _pushGps30sPing({bool initial = false}) async {
    if (!mounted || !_isOnline) return;
    LatLng pt = DriverSafetyState.instance.lastGpsPoint ??
        const LatLng(-2.2136, 113.9108);
    double speedKmh = 0;

    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (enabled) {
        var perm = await Geolocator.checkPermission();
        if (perm == LocationPermission.denied && initial) {
          perm = await Geolocator.requestPermission();
        }
        if (perm == LocationPermission.always ||
            perm == LocationPermission.whileInUse) {
          final pos = await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.medium,
            ),
          ).timeout(const Duration(seconds: 5));
          pt = LatLng(pos.latitude, pos.longitude);
          speedKmh = pos.speed > 0 ? pos.speed * 3.6 : 0;
        }
      }
    } catch (_) {}

    DriverSafetyState.instance.recordGpsPing(
      pt,
      speedKmh: speedKmh,
      contextLabel: 'Online ${_onlineMode.toUpperCase()}',
    );
    try {
      await _fleetGpsChannel?.sendBroadcastMessage(
        event: 'gps_ping_30s',
        payload: {
          'driver_id': _supabase.auth.currentUser?.id ?? '',
          'mode': _onlineMode,
          'lat': pt.latitude,
          'lng': pt.longitude,
          'speed_kmh': speedKmh,
          'ts': DateTime.now().toIso8601String(),
        },
      );
    } catch (_) {}
    if (mounted) setState(() {});
  }

  void _openOrderManagement({int initialTab = 0}) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DriverOrderManagementScreen(
          initialTab: initialTab,
          activeOrders: _activeBookings,
          activeTrips: _trips,
          radiusKm: _autoRadiusKm,
          onlineMode: _onlineMode,
          onOrdersUpdated: _loadDashboardData,
        ),
      ),
    );
  }

  void _openSafetyHub({int initialTab = 0}) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DriverSafetyScreen(
          initialTab: initialTab,
          vehicles: _vehicles,
          isGps30sActive: _isOnline,
          onTriggerManualPing: () => _pushGps30sPing(),
        ),
      ),
    );
  }

  void _startWorkTimer() {
    _workTimer?.cancel();
    _workTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted || !_isOnline) return;
      setState(() {
        _activeWorkDuration += const Duration(seconds: 30);
      });
    });
  }

  void _toggleDriverOnline(bool value) {
    setState(() => _isOnline = value);
    DriverSafetyState.instance.addAuditLog(
      event: value ? 'SHIFT_ONLINE' : 'SHIFT_OFFLINE',
      note: value
          ? 'Driver Go-Online moda ${_onlineMode.toUpperCase()} (radius ${_autoRadiusKm.round()} km, GPS 30 detik aktif).'
          : 'Driver Offline (telemetri GPS 30 detik dijeda).',
    );
    if (value) _pushGps30sPing();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          value
              ? 'Anda sekarang ONLINE (${_onlineMode.toUpperCase()} • Radius ${_autoRadiusKm.round()} km).'
              : 'Anda sekarang OFFLINE. Broadcast Job Pool dijeda.',
        ),
        backgroundColor: value ? AppColors.goGreenDark : AppColors.darkInk,
      ),
    );
  }

  void _selectOnlineMode(String mode) {
    final autoRad = defaultRadiusForOnlineMode(mode);
    setState(() {
      _onlineMode = mode;
      _autoRadiusKm = autoRad;
    });
  }

  void _openHarnessHub({int initialTab = 0}) {
    final ratingAvg = (_wallet?['rating_avg'] as num? ?? 5.0).toDouble();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DriverHarnessScreen(
          initialTab: initialTab,
          isOnline: _isOnline,
          onlineMode: _onlineMode,
          radiusKm: _autoRadiusKm,
          activeWorkDuration: _activeWorkDuration,
          ratingAvg: ratingAvg,
          vehicles: _vehicles,
          activeTrips: _trips,
          activeOrders: _activeBookings,
          selectedSkills: _selectedSkills,
          onOnlineChanged: (v) {
            if (mounted) setState(() => _isOnline = v);
          },
          onModeChanged: (m) {
            if (mounted) setState(() => _onlineMode = m);
          },
          onRadiusChanged: (r) {
            if (mounted) setState(() => _autoRadiusKm = r);
          },
          onSkillsChanged: (sk) {
            if (mounted) setState(() => _selectedSkills = sk);
          },
        ),
      ),
    );
  }

  void _subscribeWalletRealtime() {
    final uid = _supabase.auth.currentUser?.id;
    if (uid == null) return;
    _walletChannel = _supabase
        .channel('driver-wallet-sync-$uid')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'driver_wallets',
          callback: (_) {
            if (mounted) _loadDashboardData();
          },
        )
        .subscribe();
  }

  @override
  void dispose() {
    _workTimer?.cancel();
    _gps30sTimer?.cancel();
    if (_fleetGpsChannel != null) {
      _supabase.removeChannel(_fleetGpsChannel!);
    }
    if (_walletChannel != null) {
      _supabase.removeChannel(_walletChannel!);
    }
    super.dispose();
  }

  Future<void> _loadDashboardData() async {
    setState(() => _isLoading = true);
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }

    try {
      final results = await Future.wait<dynamic>([
        _supabase
            .from('driver_wallets')
            .select()
            .eq('driver_id', userId)
            .maybeSingle()
            .catchError((_) => null),
        _supabase
            .from('commission_invoices')
            .select('commission_amount, status')
            .eq('mitra_id', userId)
            .inFilter('status', ['unpaid', 'overdue'])
            .catchError((_) => <dynamic>[]),
        _supabase
            .from('users')
            .select('partner_status, suspended_reason')
            .eq('id', userId)
            .maybeSingle()
            .catchError((_) => null),
        _supabase
            .from('partner_documents')
            .select('expires_at, verification_status')
            .eq('mitra_id', userId)
            .catchError((_) => <dynamic>[]),
        _supabase
            .from('vehicles')
            .select()
            .eq('driver_id', userId)
            .order('created_at', ascending: false),
        _supabase
            .from('trips')
            .select('*, vehicles(vehicle_name, plate_number, vehicle_type)')
            .eq('driver_id', userId)
            .order('departure_time', ascending: false),
      ]);

      final walletData = results[0] as Map<String, dynamic>?;
      final invRows = results[1] as List<dynamic>;
      final uRow = results[2] as Map<String, dynamic>?;
      final docRows = results[3] as List<dynamic>;
      final vehiclesData = results[4];
      final tripsData = results[5];

      double unpaidCommission = 0;
      int unpaidInvCount = 0;
      for (final row in invRows) {
        final m = Map<String, dynamic>.from(row as Map);
        unpaidInvCount++;
        unpaidCommission += ((m['commission_amount'] as num?) ?? 0).toDouble();
      }

      String partnerStatus = 'pending_verification';
      String? suspendedReason;
      if (uRow != null) {
        partnerStatus =
            (uRow['partner_status'] ?? 'pending_verification').toString();
        suspendedReason = uRow['suspended_reason']?.toString();
      }

      int expiringDocs = 0;
      final limitDate = DateTime.now().add(const Duration(days: 30));
      for (final row in docRows) {
        final m = Map<String, dynamic>.from(row as Map);
        final exp = DateTime.tryParse((m['expires_at'] ?? '').toString());
        if (exp != null && !exp.isAfter(limitDate)) {
          expiringDocs++;
        }
      }

      List<dynamic> ordersData = [];
      List<Map<String, dynamic>> allOrdersCache = [];
      int todayCount = 0;
      int todayDoneCount = 0;
      double todayIncome = 0;
      final completedTripIds = <String>{};
      final activeTripOrderCounts = <String, int>{};
      final completedTripOrderCounts = <String, int>{};
      try {
        final tripList = tripsData as List<dynamic>;
        final tripMap = <String, Map<String, dynamic>>{};
        for (final t in tripList) {
          final tMap = Map<String, dynamic>.from(t as Map);
          final tid = tMap['id']?.toString() ?? '';
          if (tid.isNotEmpty) tripMap[tid] = tMap;
        }

        if (tripMap.isNotEmpty) {
          final res = await _supabase
              .from('orders')
              .select()
              .inFilter('trip_id', tripMap.keys.toList())
              .order('id', ascending: false);
          final allOrders = (res as List<dynamic>)
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
          allOrdersCache = allOrders;

          for (final o in allOrders) {
            final tid = o['trip_id']?.toString() ?? '';
            if (tid.isEmpty) continue;
            final s = (o['status'] ?? 'pending').toString().trim().toLowerCase();
            final isDone = s == 'completed' ||
                s == 'finished' ||
                s == 'done' ||
                s == 'selesai';
            final isCancel = s == 'cancelled' ||
                s == 'canceled' ||
                s == 'dibatalkan' ||
                s == 'rejected';
            if (isDone) {
              completedTripOrderCounts[tid] =
                  (completedTripOrderCounts[tid] ?? 0) + 1;
              todayDoneCount++;
            } else if (!isCancel) {
              activeTripOrderCounts[tid] =
                  (activeTripOrderCounts[tid] ?? 0) + 1;
            }
            if (!isCancel) {
              todayCount++;
              final price = ((o['total_price'] as num?) ?? 0).toDouble();
              final st = (o['service_type'] ?? '').toString().toLowerCase();
              final rate = st == 'full_cargo' ? 0.10 : 0.15;
              todayIncome += (price * (1 - rate));
            }
          }

          // Jadwal yang sudah punya order selesai & tidak punya order aktif lagi otomatis ditandai completed
          for (final entry in tripMap.entries) {
            final tid = entry.key;
            final tStatus =
                (entry.value['status'] ?? 'scheduled').toString().toLowerCase();
            final doneCnt = completedTripOrderCounts[tid] ?? 0;
            final activeCnt = activeTripOrderCounts[tid] ?? 0;
            if (tStatus == 'scheduled' && doneCnt > 0 && activeCnt == 0) {
              completedTripIds.add(tid);
              entry.value['status'] = 'completed';
              try {
                await _supabase
                    .from('trips')
                    .update({'status': 'completed'})
                    .eq('id', tid)
                    .eq('driver_id', userId);
              } catch (_) {}
            }
          }

          // Tampilkan hanya pesanan aktif di dasbor utama
          ordersData = allOrders.where((o) {
            final s = (o['status'] ?? 'pending').toString().trim().toLowerCase();
            return s != 'completed' &&
                s != 'finished' &&
                s != 'done' &&
                s != 'selesai' &&
                s != 'cancelled' &&
                s != 'canceled';
          }).toList();

          // Prioritaskan pesanan pending di atas
          ordersData.sort((a, b) {
            final sa = (a['status'] ?? 'pending').toString().toLowerCase();
            final sb = (b['status'] ?? 'pending').toString().toLowerCase();
            final aPending = sa == 'pending' || sa == 'waiting' || sa == 'menunggu';
            final bPending = sb == 'pending' || sb == 'waiting' || sb == 'menunggu';
            if (aPending != bPending) return aPending ? -1 : 1;
            return 0;
          });

          final customerIds = ordersData
              .map((o) => o['customer_id']?.toString() ?? '')
              .where((id) => id.isNotEmpty)
              .toSet()
              .toList();

          final Map<String, Map<String, dynamic>> customerMap = {};
          if (customerIds.isNotEmpty) {
            try {
              final usersRes = await _supabase
                  .from('users')
                  .select('id, full_name, phone')
                  .inFilter('id', customerIds);
              for (final u in (usersRes as List<dynamic>)) {
                final uMap = Map<String, dynamic>.from(u as Map);
                final uid = uMap['id']?.toString() ?? '';
                if (uid.isNotEmpty) customerMap[uid] = uMap;
              }
            } catch (_) {}
          }

          for (final o in ordersData) {
            final cid = o['customer_id']?.toString() ?? '';
            final user = customerMap[cid];
            if (user != null) {
              o['customer_name'] ??= user['full_name'];
              o['customer_phone'] ??= user['phone'];
            }
            final tid = o['trip_id']?.toString() ?? '';
            final trip = tripMap[tid];
            if (trip != null) {
              o['origin_city'] ??= trip['origin_city'];
              o['dest_city'] ??= trip['dest_city'];
              final veh = trip['vehicles'] is Map ? trip['vehicles'] as Map : null;
              if (veh != null) {
                o['vehicle_type'] ??= veh['vehicle_type'];
              }
            }
          }
        }
      } catch (e) {
        debugPrint('DRIVER_ORDERS_ERR: $e');
      }

      final allTrips = (tripsData as List<dynamic>)
          .map((t) => Map<String, dynamic>.from(t as Map))
          .toList();
      final activeTrips = <Map<String, dynamic>>[];
      final pastTrips = <Map<String, dynamic>>[];
      for (final t in allTrips) {
        final tid = t['id']?.toString() ?? '';
        if (completedTripIds.contains(tid)) {
          t['status'] = 'completed';
        }
        final st = (t['status'] ?? 'scheduled').toString().trim().toLowerCase();
        if (st == 'scheduled' || st == 'active' || st == 'ongoing') {
          activeTrips.add(t);
        } else {
          pastTrips.add(t);
        }
      }

      if (!mounted) return;
      final vList = vehiclesData as List<dynamic>;
      DriverOnboardingState.instance.syncFromUser(
        _supabase.auth.currentUser,
        vList,
      );
      if (vList.isNotEmpty && _activeVehicleId == null) {
        final first = vList.first is Map ? vList.first as Map : null;
        _activeVehicleId = first?['id']?.toString();
        final firstType = first?['vehicle_type'];
        final firstSpec = vehicleLoadSpecFor(firstType);
        _onlineMode = firstSpec.modeKey;
        _autoRadiusKm = firstSpec.defaultRadiusKm;
      }
      setState(() {
        _wallet = walletData;
        _unpaidCommissionTotal = unpaidCommission;
        _unpaidInvoiceCount = unpaidInvCount;
        _partnerStatus = partnerStatus;
        _suspendedReason = suspendedReason;
        _expiringDocCount = expiringDocs;
        _vehicles = vList;
        _trips = activeTrips;
        _pastTrips = pastTrips;
        _activeBookings = ordersData;
        _allOrdersCache = allOrdersCache;
        _todayTripCount = todayCount;
        _todayCompletedCount = todayDoneCount;
        _todayNetIncome = todayIncome;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memuat data dasbor: $e')),
      );
    }
  }

  Future<void> _logout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Keluar dari Akun Mitra?'),
        content: const Text(
          'Apakah Anda yakin ingin keluar dari akun Mitra Pengemudi ini?',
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
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const DriverAuthScreen()),
    );
  }

  Future<void> _showAddVehicleDialog() async {
    String selectedType = 'mpv';
    final nameCtrl = TextEditingController();
    final plateCtrl = TextEditingController();
    final seatsCtrl = TextEditingController(text: '6');
    final cargoCtrl = TextEditingController(text: '250');
    final stnkCtrl = TextEditingController();
    final simCtrl = TextEditingController();
    final ktpCtrl = TextEditingController();
    final kirCtrl = TextEditingController();
    final kirExpCtrl = TextEditingController(text: '12/2027');
    Uint8List? stnkBytes;
    String? stnkFileName;
    String? kirFileName;
    bool isSaving = false;

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final isCargo = _isCargoVehicle(selectedType);

          Future<void> pickStnkPhoto() async {
            try {
              final picker = ImagePicker();
              final picked = await picker.pickImage(
                source: ImageSource.gallery,
                maxWidth: 1600,
                imageQuality: 80,
              );
              if (picked == null) return;
              final bytes = await picked.readAsBytes();
              if (bytes.lengthInBytes > 5 * 1024 * 1024) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Ukuran foto STNK maksimal 5 MB.'),
                  ),
                );
                return;
              }
              setDialogState(() {
                stnkBytes = bytes;
                stnkFileName = picked.name;
              });
            } catch (e) {
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Gagal memilih foto STNK: $e')),
              );
            }
          }

          return AlertDialog(
            title: const Text('Tambah Armada Baru'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: selectedType,
                    decoration: const InputDecoration(labelText: 'Jenis Kendaraan'),
                    items: _vehicleTypeLabels.entries
                        .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
                        .toList(),
                    onChanged: isSaving
                        ? null
                        : (val) {
                            if (val == null) return;
                            setDialogState(() {
                              selectedType = val;
                              if (_isCargoVehicle(val)) {
                                seatsCtrl.text = '0';
                                if (val == 'dump_truck') {
                                  cargoCtrl.text = '8000';
                                } else if (val == 'flatbed_truck') {
                                  cargoCtrl.text = '20000';
                                } else if (val == 'box_truck') {
                                  cargoCtrl.text = '5000';
                                } else {
                                  cargoCtrl.text = '1500';
                                }
                              } else {
                                seatsCtrl.text = val == 'minibus' ? '12' : '6';
                                cargoCtrl.text = '250';
                              }
                            });
                          },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: nameCtrl,
                    enabled: !isSaving,
                    decoration: InputDecoration(
                      labelText: 'Nama / Merek Kendaraan',
                      hintText: selectedType == 'dump_truck'
                          ? 'Contoh: Hino Dutro / Mitsubishi Canter HD'
                          : (selectedType == 'flatbed_truck'
                              ? 'Contoh: Hino 500 Tronton / Fuso Fighter'
                              : 'Contoh: Toyota Innova / Hiace Commuter'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: plateCtrl,
                    enabled: !isSaving,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(
                      labelText: 'Nomor Polisi (Plat)',
                      hintText: 'KH 1234 AB',
                    ),
                  ),
                  if (!isCargo) ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: seatsCtrl,
                      enabled: !isSaving,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Kapasitas Kursi Penumpang',
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  TextField(
                    controller: cargoCtrl,
                    enabled: !isSaving,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setDialogState(() {}),
                    decoration: InputDecoration(
                      labelText: selectedType == 'dump_truck'
                          ? 'Kapasitas Muatan Dump Truck (Kg)'
                          : (selectedType == 'flatbed_truck'
                              ? 'Kapasitas Muatan Tronton (Kg)'
                              : (isCargo
                                  ? 'Kapasitas Muatan Maksimal (Kg)'
                                  : 'Kapasitas Bagasi Barang (Kg)')),
                      helperText: isCargo
                          ? 'Setara: ${formatCargoCapacity(cargoCtrl.text)}${selectedType == 'dump_truck' ? ' (${estimateDumpCubic(cargoCtrl.text)})' : ''}'
                          : null,
                    ),
                  ),
                  if (selectedType == 'dump_truck' ||
                      selectedType == 'flatbed_truck') ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: (selectedType == 'dump_truck'
                              ? const [
                                  MapEntry('8000', '8 Ton (±6 m³)'),
                                  MapEntry('15000', '15 Ton (±11 m³)'),
                                  MapEntry('20000', '20 Ton (±14 m³)'),
                                ]
                              : const [
                                  MapEntry('15000', '15 Ton'),
                                  MapEntry('20000', '20 Ton'),
                                  MapEntry('30000', '30 Ton'),
                                ])
                          .map((preset) {
                        return ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            preset.value,
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          selected: cargoCtrl.text.trim() == preset.key,
                          onSelected: isSaving
                              ? null
                              : (_) => setDialogState(
                                    () => cargoCtrl.text = preset.key,
                                  ),
                        );
                      }).toList(),
                    ),
                  ],
                  const SizedBox(height: 10),
                  TextField(
                    controller: ktpCtrl,
                    enabled: !isSaving,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Nomor NIK KTP Sopir (Wajib)',
                      hintText: '16 digit NIK sesuai KTP',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: stnkCtrl,
                    enabled: !isSaving,
                    decoration: const InputDecoration(
                      labelText: 'Nomor Registrasi STNK (Wajib)',
                      hintText: 'Untuk verifikasi daya angkut',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: simCtrl,
                    enabled: !isSaving,
                    decoration: InputDecoration(
                      labelText: selectedType == 'flatbed_truck'
                          ? 'Nomor SIM B2 Umum (Wajib Tronton)'
                          : 'Nomor SIM Sopir (A / B1 / B2)',
                    ),
                  ),
                  if (isCargo) ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: kirCtrl,
                      enabled: !isSaving,
                      decoration: InputDecoration(
                        labelText: selectedType == 'flatbed_truck'
                            ? 'Nomor Uji KIR / BLU-e (WAJIB Tronton)'
                            : 'Nomor Uji KIR / BLU-e (Opsional/Disarankan)',
                        hintText: 'Contoh: KIR-KH-2026-08812',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: kirExpCtrl,
                      enabled: !isSaving,
                      decoration: const InputDecoration(
                        labelText: 'Masa Berlaku Uji KIR (MM/YYYY)',
                      ),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: isSaving
                          ? null
                          : () async {
                              final picked = await ImagePicker().pickImage(
                                source: ImageSource.gallery,
                                maxWidth: 1400,
                                imageQuality: 78,
                              );
                              if (picked != null) {
                                setDialogState(() => kirFileName = picked.name);
                              }
                            },
                      icon: Icon(
                        kirFileName != null
                            ? Icons.verified_rounded
                            : Icons.upload_file_rounded,
                        size: 17,
                        color: kirFileName != null
                            ? AppColors.goGreenDark
                            : AppColors.goBlueDark,
                      ),
                      label: Text(
                        kirFileName != null
                            ? 'Foto Uji KIR: $kirFileName'
                            : (selectedType == 'flatbed_truck'
                                ? 'Upload Foto Uji KIR (Wajib Tronton)'
                                : 'Upload Foto Uji KIR (Opsional)'),
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: stnkBytes != null
                          ? AppColors.goGreenSoft
                          : AppColors.surfaceBg,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: stnkBytes != null
                            ? AppColors.goGreen
                            : AppColors.cardBorder,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(
                              stnkBytes != null
                                  ? Icons.verified_rounded
                                  : Icons.document_scanner_outlined,
                              size: 18,
                              color: stnkBytes != null
                                  ? AppColors.goGreenDark
                                  : AppColors.goBlueDark,
                            ),
                            const SizedBox(width: 8),
                            const Expanded(
                              child: Text(
                                'Foto STNK Mobil (Wajib)',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          stnkBytes != null
                              ? 'File terpilih: ${stnkFileName ?? 'stnk.jpg'}'
                              : 'Unggah foto STNK yang jelas untuk autentikasi & verifikasi armada.',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        if (stnkBytes != null) ...[
                          const SizedBox(height: 10),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Image.memory(
                              stnkBytes!,
                              height: 130,
                              width: double.infinity,
                              fit: BoxFit.cover,
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          onPressed: isSaving ? null : pickStnkPhoto,
                          icon: const Icon(Icons.upload_file_rounded, size: 18),
                          label: Text(
                            stnkBytes != null
                                ? 'Ganti Foto STNK'
                                : 'Upload Foto STNK',
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSaving ? null : () => Navigator.pop(ctx),
                child: const Text('Batal'),
              ),
              FilledButton(
                onPressed: isSaving
                    ? null
                    : () async {
                        if (nameCtrl.text.trim().isEmpty ||
                            plateCtrl.text.trim().isEmpty ||
                            ktpCtrl.text.trim().isEmpty ||
                            stnkCtrl.text.trim().isEmpty ||
                            simCtrl.text.trim().isEmpty) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Lengkapi nama kendaraan, plat, NIK KTP, nomor STNK, dan nomor SIM.',
                              ),
                            ),
                          );
                          return;
                        }
                        if (selectedType == 'flatbed_truck' &&
                            (kirCtrl.text.trim().isEmpty ||
                                kirFileName == null)) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Armada Tronton WAJIB mengisi Nomor Uji KIR dan mengunggah Foto Buku/Kartu Uji KIR!',
                              ),
                              backgroundColor: AppColors.danger,
                            ),
                          );
                          return;
                        }
                        if (stnkBytes == null) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Harap upload foto STNK mobil terlebih dahulu untuk verifikasi armada.',
                              ),
                            ),
                          );
                          return;
                        }

                        setDialogState(() => isSaving = true);
                        final uid = _supabase.auth.currentUser!.id;
                        final isCargoFinal = _isCargoVehicle(selectedType);
                        try {
                          final rawName = (stnkFileName ?? 'stnk.jpg').toLowerCase();
                          final ext = rawName.endsWith('.png')
                              ? 'png'
                              : (rawName.endsWith('.webp') ? 'webp' : 'jpg');
                          final mime = ext == 'png'
                              ? 'image/png'
                              : (ext == 'webp' ? 'image/webp' : 'image/jpeg');
                          final storagePath =
                              '$uid/stnk_${DateTime.now().millisecondsSinceEpoch}.$ext';

                          await _supabase.storage
                              .from('stnk_documents')
                              .uploadBinary(
                                storagePath,
                                stnkBytes!,
                                fileOptions: FileOptions(
                                  contentType: mime,
                                  upsert: false,
                                ),
                              );
                          // Simpan path privat (akses melalui Signed URL, bukan public URL)
                          final stnkPhotoUrl = 'stnk_documents::$storagePath';

                          final encodedStnk = kirCtrl.text.trim().isNotEmpty
                              ? '${stnkCtrl.text.trim()} | KIR:${kirCtrl.text.trim()}'
                              : stnkCtrl.text.trim();
                          final encodedSim =
                              '${simCtrl.text.trim()} | KTP:${ktpCtrl.text.trim()}';

                          await _supabase.from('vehicles').insert({
                            'driver_id': uid,
                            'vehicle_type': selectedType,
                            'vehicle_name': nameCtrl.text.trim(),
                            'plate_number': plateCtrl.text.trim().toUpperCase(),
                            'max_passengers': isCargoFinal
                                ? 0
                                : (int.tryParse(seatsCtrl.text) ?? 4),
                            'max_cargo_kg': double.tryParse(cargoCtrl.text) ?? 0,
                            'stnk_number': encodedStnk,
                            'stnk_photo_url': stnkPhotoUrl,
                            'sim_number': encodedSim,
                            'verification_status': 'pending',
                          });
                          DriverSafetyState.instance.saveVehicleDocs(
                            plateNumber: plateCtrl.text.trim().toUpperCase(),
                            ktpNumber: ktpCtrl.text.trim(),
                            simNumber: simCtrl.text.trim(),
                            stnkNumber: stnkCtrl.text.trim(),
                            kirNumber: kirCtrl.text.trim(),
                            kirExpiry: kirExpCtrl.text.trim(),
                            kirPhotoName: kirFileName,
                          );
                          if (!ctx.mounted) return;
                          Navigator.pop(ctx);
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Armada & foto STNK berhasil diunggah. Menunggu verifikasi admin.',
                              ),
                            ),
                          );
                          _loadDashboardData();
                        } catch (e) {
                          setDialogState(() => isSaving = false);
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Gagal menambah armada: $e'),
                              duration: const Duration(seconds: 6),
                            ),
                          );
                        }
                      },
                child: Text(isSaving ? 'Mengunggah...' : 'Simpan Armada'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showCreateTripDialog() async {
    if (_vehicles.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Tambahkan armada terlebih dahulu sebelum membuka keberangkatan.'),
        ),
      );
      return;
    }

    if (_partnerStatus == 'suspended') {
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Akun Mitra Sedang Disuspend'),
          content: Text(
            'Anda tidak dapat membuka keberangkatan baru saat status akun disuspend.\n\n'
            'Alasan: ${_suspendedReason ?? 'Pelanggaran ketentuan kemitraan / keselamatan.'}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Tutup'),
            ),
          ],
        ),
      );
      return;
    }

    Map<String, dynamic> selectedVehicle =
        Map<String, dynamic>.from(_vehicles.first as Map);
    final originCtrl = TextEditingController();
    final destCtrl = TextEditingController();
    final seatPriceCtrl = TextEditingController(text: '150000');
    final kgPriceCtrl = TextEditingController(text: '5000');
    final charterPriceCtrl = TextEditingController(text: '850000');
    final initialSeats = (selectedVehicle['max_passengers'] as num? ?? 6).toInt();
    final kuotaCtrl = TextEditingController(
      text: _isCargoVehicle(selectedVehicle['vehicle_type'].toString())
          ? '1'
          : '${initialSeats > 0 ? initialSeats : 6}',
    );
    DateTime departureTime = DateTime.now().add(const Duration(hours: 3));

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final vType = selectedVehicle['vehicle_type'].toString();
          final isCargo = _isCargoVehicle(vType);
          final isDump = isDumpTruckType(vType);
          final isTronton = vType == 'flatbed_truck';
          final needsVerification = _partnerStatus != 'verified';

          return AlertDialog(
            title: Text(
              isDump
                  ? 'Buka Keberangkatan Dump Truck'
                  : (isTronton
                      ? 'Buka Keberangkatan Tronton'
                      : 'Buka Keberangkatan Mitra'),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (needsVerification) ...[
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.goOrangeSoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Text(
                        'Catatan Izin: Keberangkatan Anda hanya akan tampil di aplikasi pelanggan setelah dokumen wajib (STNK, SIM, Asuransi, dan KIR/Izin Trayek bila berlaku) terverifikasi & aktif.',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: AppColors.goOrange,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                  DropdownButtonFormField<String>(
                    initialValue: selectedVehicle['id'].toString(),
                    decoration: const InputDecoration(labelText: 'Pilih Armada'),
                    items: _vehicles.map((raw) {
                      final v = Map<String, dynamic>.from(raw as Map);
                      final cat = vehicleCategoryLabel(v['vehicle_type']);
                      return DropdownMenuItem<String>(
                        value: v['id'].toString(),
                        child: Text(
                          '$cat • ${v['vehicle_name']} (${v['plate_number']})',
                          overflow: TextOverflow.ellipsis,
                        ),
                      );
                    }).toList(),
                    onChanged: (val) {
                      if (val == null) return;
                      final found = _vehicles.firstWhere(
                        (raw) => (raw as Map)['id'].toString() == val,
                        orElse: () => _vehicles.first,
                      );
                      setDialogState(() {
                        selectedVehicle = Map<String, dynamic>.from(found as Map);
                        final nextIsCargo = _isCargoVehicle(
                          selectedVehicle['vehicle_type'].toString(),
                        );
                        final seats =
                            (selectedVehicle['max_passengers'] as num? ?? 6).toInt();
                        kuotaCtrl.text =
                            nextIsCargo ? '1' : '${seats > 0 ? seats : 6}';
                      });
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: originCtrl,
                    decoration: InputDecoration(
                      labelText: isDump
                          ? 'Kota / Area Muat Material'
                          : (isCargo ? 'Kota / Lokasi Muat' : 'Kota Asal'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: destCtrl,
                    decoration: InputDecoration(
                      labelText: isDump
                          ? 'Kota / Area Bongkar Proyek'
                          : (isCargo ? 'Kota / Lokasi Bongkar' : 'Kota Tujuan'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: kuotaCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: isCargo
                          ? 'Kuota Unit / Slot Pesanan Mitra'
                          : 'Kapasitas Kursi Keberangkatan (Kuota Mitra)',
                      helperText: 'Otomatis tutup & kirim notifikasi saat kuota penuh.',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              vertical: 12,
                              horizontal: 10,
                            ),
                            alignment: Alignment.centerLeft,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: () async {
                            final now = DateTime.now();
                            final date = await showDatePicker(
                              context: ctx,
                              initialDate: departureTime,
                              firstDate: DateTime(now.year, now.month, now.day),
                              lastDate: now.add(const Duration(days: 90)),
                            );
                            if (date == null) return;
                            setDialogState(() {
                              departureTime = DateTime(
                                date.year,
                                date.month,
                                date.day,
                                departureTime.hour,
                                departureTime.minute,
                              );
                            });
                          },
                          icon: const Icon(Icons.calendar_today, size: 18),
                          label: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Tanggal Berangkat',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Colors.grey.shade600,
                                ),
                              ),
                              Text(
                                '${departureTime.day.toString().padLeft(2, '0')}/'
                                '${departureTime.month.toString().padLeft(2, '0')}/'
                                '${departureTime.year}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              vertical: 12,
                              horizontal: 10,
                            ),
                            alignment: Alignment.centerLeft,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: () async {
                            final time = await showTimePicker(
                              context: ctx,
                              initialTime: TimeOfDay.fromDateTime(departureTime),
                            );
                            if (time == null) return;
                            setDialogState(() {
                              departureTime = DateTime(
                                departureTime.year,
                                departureTime.month,
                                departureTime.day,
                                time.hour,
                                time.minute,
                              );
                            });
                          },
                          icon: const Icon(Icons.access_time, size: 18),
                          label: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Jam Berangkat',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Colors.grey.shade600,
                                ),
                              ),
                              Text(
                                '${departureTime.hour.toString().padLeft(2, '0')}:'
                                '${departureTime.minute.toString().padLeft(2, '0')} WIB',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (!isCargo) ...[
                    const SizedBox(height: 8),
                    TextField(
                      controller: seatPriceCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Harga Mitra Per Kursi (Rp)',
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  TextField(
                    controller: kgPriceCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: isCargo
                          ? 'Harga Mitra Muatan / Paket Per Kg (Rp)'
                          : 'Harga Mitra Titip Paket Per Kg (Rp)',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: charterPriceCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: isDump
                          ? 'Harga Mitra Per Ritase Dump Truck (Rp)'
                          : (isTronton
                              ? 'Harga Mitra Sewa Penuh Tronton (Rp)'
                              : (isCargo
                                  ? 'Harga Mitra Sewa Penuh Pikap/Truk (Rp)'
                                  : 'Harga Mitra Charter Mobil Penuh (Rp)')),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.goBlueSoft,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: AppColors.goBlue.withValues(alpha: 0.35),
                      ),
                    ),
                    child: const Text(
                      'Tanpa deposit/top-up! Rute, jam berangkat, kuota, dan harga ditetapkan penuh oleh Mitra. Pelanggan membayar langsung ke Anda; komisi jasa aplikasi 15% ditagihkan via Invoice Komisi berkala.',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppColors.goBlueDark,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Batal'),
              ),
              FilledButton(
                onPressed: () async {
                  if (originCtrl.text.trim().isEmpty ||
                      destCtrl.text.trim().isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Kota asal dan kota tujuan wajib diisi.'),
                      ),
                    );
                    return;
                  }

                  final isCargoFinal = _isCargoVehicle(
                    selectedVehicle['vehicle_type'].toString(),
                  );
                  final kapasitas =
                      (int.tryParse(kuotaCtrl.text.trim()) ?? 1).clamp(1, 100);
                  final seatPrice = isCargoFinal
                      ? 0.0
                      : (double.tryParse(seatPriceCtrl.text.trim()) ?? 0.0);
                  final kgPrice =
                      double.tryParse(kgPriceCtrl.text.trim()) ?? 0.0;
                  final charterPrice =
                      double.tryParse(charterPriceCtrl.text.trim()) ?? 0.0;
                  final mitraId = _supabase.auth.currentUser!.id;
                  final berangkatIso = departureTime.toUtc().toIso8601String();

                  try {
                    await _supabase.from('trips').insert({
                      'driver_id': mitraId,
                      'mitra_id': mitraId,
                      'vehicle_id': selectedVehicle['id'],
                      'origin_city': originCtrl.text.trim(),
                      'dest_city': destCtrl.text.trim(),
                      'departure_time': berangkatIso,
                      'berangkat_at': berangkatIso,
                      'kapasitas': kapasitas,
                      'terisi': 0,
                      'available_seats': isCargoFinal ? 0 : kapasitas,
                      'available_cargo_kg': selectedVehicle['max_cargo_kg'],
                      'price_per_seat': seatPrice,
                      'price_per_kg': kgPrice,
                      'charter_price': charterPrice,
                      'harga_mitra':
                          isCargoFinal ? charterPrice : seatPrice,
                      'status': 'scheduled',
                    });
                    if (!ctx.mounted) return;
                    Navigator.pop(ctx);
                    _loadDashboardData();
                  } catch (e) {
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Gagal membuka keberangkatan: $e')),
                    );
                  }
                },
                child: const Text('Buka Keberangkatan'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _removeOrCancelTrip(String tripId) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus / Batalkan Jadwal?'),
        content: const Text(
          'Jika belum ada pesanan, jadwal akan dihapus bersih tanpa penalti. '
          'Jika sudah ada pesanan aktif, jadwal dibatalkan dan dikenakan pemotongan kredit penalti.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Lanjutkan'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      final result = await _supabase.rpc(
        'driver_remove_or_cancel_trip',
        params: {'p_trip_id': tripId},
      );

      if (!mounted) return;
      final message = result == 'CANCELLED_WITH_PENALTY'
          ? 'Jadwal dibatalkan. Penalti kredit telah dipotong dari dompet Anda.'
          : 'Jadwal kosong berhasil dihapus.';

      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      await _loadDashboardData();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memproses jadwal: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final availBalance = (_wallet?['available_balance'] as num? ?? 0).toDouble();
    final heldBalance = (_wallet?['held_balance'] as num? ?? 0).toDouble();
    final ratingAvg = (_wallet?['rating_avg'] as num? ?? 5.0).toDouble();
    final cancelCount = (_wallet?['cancel_count'] as num? ?? 0).toInt();
    final isNegative = availBalance < 0;

    return Scaffold(
      backgroundColor: AppColors.surfaceBg,
      appBar: AppBar(
        backgroundColor: AppColors.darkInk,
        foregroundColor: Colors.white,
        surfaceTintColor: AppColors.darkInk,
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: AppColors.goGreen,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Icons.local_shipping_rounded,
                size: 18,
                color: Colors.white,
              ),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Dasbor Mitra',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.2,
                  ),
                ),
                Row(
                  children: [
                    Container(
                      width: 6.5,
                      height: 6.5,
                      decoration: BoxDecoration(
                        color: _isOnline
                            ? AppColors.goGreenGlow
                            : Colors.orangeAccent,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      !_isOnline
                          ? 'Mitra Offline'
                          : (_isSiagaMode
                              ? 'Mode Siaga (Senyap) • ${_autoRadiusKm.round()} km'
                              : 'Mitra Aktif • ${_autoRadiusKm.round()} km'),
                      style: TextStyle(
                        color: !_isOnline
                            ? Colors.orangeAccent
                            : (_isSiagaMode
                                ? const Color(0xFFFBBF24)
                                : AppColors.goGreenGlow),
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
        actions: [
          ValueListenableBuilder<Map<String, int>>(
            valueListenable: ChatNotifier.instance.unreadByBooking,
            builder: (context, unreadMap, _) {
              final chatUnread = unreadMap.values.fold<int>(0, (s, n) => s + n);
              final badgeCount = _activeBookings.length + chatUnread;
              return IconButton(
                tooltip: 'Notifikasi Mitra (Order, Chat, Bayar, Pengumuman)',
                icon: Badge(
                  isLabelVisible: badgeCount > 0,
                  backgroundColor: _isSiagaMode
                      ? const Color(0xFFFBBF24)
                      : AppColors.danger,
                  label: Text('$badgeCount'),
                  child: Icon(
                    _isSiagaMode
                        ? Icons.notifications_paused_rounded
                        : Icons.notifications_active_rounded,
                  ),
                ),
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => DriverNotificationsScreen(
                        isSiagaMode: _isSiagaMode,
                        activeOrders: _activeBookings,
                        unreadChatCount: chatUnread,
                        availableBalance: availBalance,
                      ),
                    ),
                  );
                },
              );
            },
          ),
          IconButton(
            icon: const Icon(
              Icons.emergency_rounded,
              color: Color(0xFFFF6B81),
            ),
            tooltip: 'SOS Darurat, Uji KIR & Log Audit',
            onPressed: () => _openSafetyHub(initialTab: 0),
          ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Muat Ulang Data',
            onPressed: _loadDashboardData,
          ),
        ],
      ),
      floatingActionButton: (_navIndex == 0 || _navIndex == 1)
          ? FloatingActionButton.extended(
              onPressed: _showCreateTripDialog,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Buat Jadwal'),
            )
          : null,
      bottomNavigationBar: _buildDriverBottomNav(),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              color: AppColors.goGreen,
              onRefresh: _loadDashboardData,
              child: AppViewport(
                child: _navIndex == 0
                    ? _buildHomeOverviewTab(availBalance, ratingAvg)
                    : (_navIndex == 1
                        ? _buildOrderManagementTab()
                        : (_navIndex == 2
                            ? _buildWalletFinanceTab(
                                availBalance,
                                heldBalance,
                                ratingAvg,
                                cancelCount,
                                isNegative,
                              )
                            : _buildFleetAndAccountTab(ratingAvg))),
              ),
            ),
    );
  }

  Widget _buildDriverBottomNav() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        border: const Border(top: BorderSide(color: AppColors.cardBorder)),
        boxShadow: [
          BoxShadow(
            color: AppColors.darkInk.withValues(alpha: 0.06),
            blurRadius: 18,
            offset: const Offset(0, -6),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: AppViewport(
          shrinkHeight: true,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Row(
              children: [
                _driverNavItem(
                  index: 0,
                  icon: Icons.home_outlined,
                  activeIcon: Icons.home_rounded,
                  label: 'Beranda',
                ),
                _driverNavItem(
                  index: 1,
                  icon: Icons.local_shipping_outlined,
                  activeIcon: Icons.local_shipping_rounded,
                  label: 'Order',
                  badgeCount: _activeBookings.length,
                ),
                _driverNavItem(
                  index: 2,
                  icon: Icons.receipt_long_outlined,
                  activeIcon: Icons.receipt_long_rounded,
                  label: 'Invoice',
                  badgeCount: _unpaidInvoiceCount,
                ),
                _driverNavItem(
                  index: 3,
                  icon: Icons.garage_outlined,
                  activeIcon: Icons.garage_rounded,
                  label: 'Armada',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _driverNavItem({
    required int index,
    required IconData icon,
    required IconData activeIcon,
    required String label,
    int badgeCount = 0,
  }) {
    final active = _navIndex == index;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: () => setState(() => _navIndex = index),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 7),
          decoration: BoxDecoration(
            color: active ? AppColors.goGreenSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Badge(
                isLabelVisible: badgeCount > 0,
                backgroundColor: AppColors.danger,
                label: Text('$badgeCount'),
                child: Icon(
                  active ? activeIcon : icon,
                  color: active ? AppColors.goGreen : AppColors.textSecondary,
                  size: 22,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                  color: active ? AppColors.goGreenDark : AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ==================== TAB 0: BERANDA (RINGKAS & FOKUS OPERASIONAL) ====================
  Widget _buildHomeOverviewTab(double availBalance, double ratingAvg) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 92),
      children: [
        _buildLightweightHomeShortcutWidget(availBalance),
        const SizedBox(height: 12),
        _buildOnlineHarnessControlCard(),
        const SizedBox(height: 12),
        _buildDailyPerformanceStrip(ratingAvg),
        const SizedBox(height: 14),
        // Navigasi & Strategi Posisi (2 tombol sejajar rapi)
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.goGreenDeep,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onPressed: _openRouteOptimizerMap,
                icon: const Icon(Icons.alt_route_rounded, size: 18),
                label: const Text('Optimasi Rute'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => DriverPlanningB2BScreen(
                        initialTab: 0,
                        vehicles: _vehicles,
                        isRestMode: _isRestMode,
                        onRestModeChanged: (v) {
                          if (mounted) setState(() => _isRestMode = v);
                        },
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.local_fire_department_rounded,
                    size: 18, color: AppColors.goOrange),
                label: const Text('Heat Map & Budget'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Pesanan Aktif (${_activeBookings.length})',
              style: const TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.2,
              ),
            ),
            TextButton(
              onPressed: () => setState(() => _navIndex = 1),
              child: const Text('Kelola Order →'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (_activeBookings.isEmpty)
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.cardBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Belum ada pesanan aktif saat ini.',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Buka Job Pool di tab Order untuk mengambil order broadcast di sekitar Anda.',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 10),
                FilledButton.tonalIcon(
                  onPressed: () => _openOrderManagement(initialTab: 0),
                  icon: const Icon(Icons.swipe_rounded, size: 17),
                  label: const Text('Buka Job Pool Sekarang'),
                ),
              ],
            ),
          )
        else
          ..._activeBookings.take(5).map(
                (b) => _buildBookingChatCard(Map<String, dynamic>.from(b as Map)),
              ),
      ],
    );
  }

  // ==================== TAB 1: ORDER, JOB POOL, BID, TENDER & JADWAL ====================
  Widget _buildOrderManagementTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 92),
      children: [
        const Text(
          'Sumber Order & Penawaran',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 10),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          childAspectRatio: 1.5,
          children: [
            _buildCleanHubCard(
              icon: Icons.swipe_rounded,
              title: 'Job Pool Area',
              subtitle: 'Geser Terima / Tolak cepat',
              color: AppColors.goGreen,
              onTap: () => _openOrderManagement(initialTab: 0),
            ),
            _buildCleanHubCard(
              icon: Icons.layers_rounded,
              title: 'Multi-Trip & Checklist',
              subtitle: '${_activeBookings.length} order • 6 langkah',
              color: AppColors.goBlueDark,
              onTap: () => _openOrderManagement(initialTab: 1),
            ),
            _buildCleanHubCard(
              icon: Icons.price_change_rounded,
              title: 'Bid Mode Tronton',
              subtitle: 'Tawar harga & margin',
              color: AppColors.goPurple,
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const DriverTrontonBidScreen(),
                  ),
                );
              },
            ),
            _buildCleanHubCard(
              icon: Icons.gavel_rounded,
              title: 'Job Tender B2B',
              subtitle: 'Brief muatan perusahaan',
              color: AppColors.goOrange,
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        DriverTenderScreen(driverVehicles: _vehicles),
                  ),
                );
              },
            ),
          ],
        ),
        const SizedBox(height: 12),
        // Grup Menu Operasional Order
        Material(
          color: Colors.white,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: AppColors.cardBorder),
          ),
          child: Column(
            children: [
              _menuRowTile(
                icon: Icons.route_rounded,
                color: AppColors.goBlueDark,
                title: 'O-D Harian & Kontrak Carteran B2B',
                subtitle: 'Atur poin destinasi harian & kontrak Jam/Hari/Bulan',
                onTap: () => _openHarnessHub(initialTab: 1),
              ),
              const Divider(height: 1, indent: 54),
              _menuRowTile(
                icon: Icons.repeat_rounded,
                color: AppColors.goGreenDark,
                title: 'Rute Langganan & Chat Grup Gudang B2B',
                subtitle: 'Auto-broadcast rute rutin & koordinasi tim gudang',
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => DriverComplianceGrowthScreen(
                        initialTab: 2,
                        activeWorkDuration: _activeWorkDuration,
                      ),
                    ),
                  );
                },
              ),
              const Divider(height: 1, indent: 54),
              _menuRowTile(
                icon: Icons.receipt_long_rounded,
                color: AppColors.goPurple,
                title: 'Riwayat Semua Pesanan & Chat',
                subtitle: 'Arsip pesanan selesai, batal & riwayat percakapan',
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const MyBookingsScreen()),
                  );
                  _loadDashboardData();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              _showPastTrips
                  ? 'Riwayat Jadwal (${_pastTrips.length})'
                  : 'Jadwal Aktif (${_trips.length})',
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
            SegmentedButton<bool>(
              showSelectedIcon: false,
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              segments: [
                ButtonSegment<bool>(
                  value: false,
                  label: Text('Aktif (${_trips.length})',
                      style: const TextStyle(fontSize: 11.5)),
                ),
                ButtonSegment<bool>(
                  value: true,
                  label: Text('Riwayat (${_pastTrips.length})',
                      style: const TextStyle(fontSize: 11.5)),
                ),
              ],
              selected: {_showPastTrips},
              onSelectionChanged: (sel) =>
                  setState(() => _showPastTrips = sel.first),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (!_showPastTrips && _trips.isEmpty)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppColors.cardBorder),
            ),
            child: const Text(
              'Belum ada jadwal aktif. Tekan "+ Buat Jadwal" di kanan bawah.',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 12.5),
            ),
          )
        else if (_showPastTrips && _pastTrips.isEmpty)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppColors.cardBorder),
            ),
            child: const Text(
              'Belum ada riwayat jadwal selesai/dibatalkan.',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 12.5),
            ),
          )
        else
          ...(_showPastTrips ? _pastTrips : _trips).map(
            (t) => _buildTripCard(Map<String, dynamic>.from(t as Map)),
          ),
      ],
    );
  }

  // ==================== TAB 2: DOMPET, GRAFIK, BONUS & TERMIN B2B ====================
  Widget _buildWalletFinanceTab(
    double availBalance,
    double heldBalance,
    double ratingAvg,
    int cancelCount,
    bool isNegative,
  ) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
      children: [
        _buildWalletAndRatingCard(
          availBalance,
          heldBalance,
          ratingAvg,
          cancelCount,
          isNegative,
        ),
        const SizedBox(height: 14),
        DriverIncomeChartCard(
          todayIncome: _todayNetIncome,
          allOrders: _allOrdersCache,
        ),
        const SizedBox(height: 14),
        const Text(
          'Keuangan, Bonus & Kemitraan B2B',
          style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Material(
          color: Colors.white,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: AppColors.cardBorder),
          ),
          child: Column(
            children: [
              _menuRowTile(
                icon: Icons.receipt_long_rounded,
                color: AppColors.goGreenDark,
                title: 'Tagihan & Invoice Komisi 15% (Ekspor PDF)',
                subtitle: 'Pembayaran langsung ke mitra, cetak invoice & riwayat',
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const DriverCommissionInvoiceScreen(),
                    ),
                  );
                  _loadDashboardData();
                },
              ),
              const Divider(height: 1, indent: 54),
              _menuRowTile(
                icon: Icons.stars_rounded,
                color: AppColors.goPurple,
                title: 'Bonus Bensin, Poin Loyalty & Referral',
                subtitle: 'Klaim bonus 10 trip, tukar asuransi gratis & ajak teman',
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => DriverComplianceGrowthScreen(
                        initialTab: 1,
                        activeWorkDuration: _activeWorkDuration,
                      ),
                    ),
                  );
                },
              ),
              const Divider(height: 1, indent: 54),
              _menuRowTile(
                icon: Icons.business_center_rounded,
                color: AppColors.goBlueDark,
                title: 'Mitra Korporat, Termin 30/60 & Faktur Pajak',
                subtitle: 'Gabung perusahaan B2B & cetak faktur pajak otomatis',
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => DriverPlanningB2BScreen(
                        initialTab: 2,
                        vehicles: _vehicles,
                        isRestMode: _isRestMode,
                        onRestModeChanged: (v) {
                          if (mounted) setState(() => _isRestMode = v);
                        },
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ==================== TAB 3: ARMADA, VERIFIKASI, RATING, SAFETY & AKUN ====================
  Widget _buildFleetAndAccountTab(double ratingAvg) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
      children: [
        _buildVerificationStatusBanner(),
        const SizedBox(height: 12),
        if (_vehicles.isNotEmpty) ...[
          _buildActiveVehiclePortfolioCard(),
          const SizedBox(height: 12),
        ],
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Armada Saya (${_vehicles.length})',
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
            TextButton.icon(
              onPressed: _showAddVehicleDialog,
              icon: const Icon(Icons.add_circle_rounded, size: 18),
              label: const Text('Tambah Armada'),
            ),
          ],
        ),
        if (_vehicles.isEmpty)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppColors.cardBorder),
            ),
            child: const Text(
              'Belum ada armada terdaftar. Tambahkan kendaraan Anda.',
              style: TextStyle(color: AppColors.textSecondary),
            ),
          )
        else
          ..._vehicles.map(
            (v) => _buildVehicleCard(Map<String, dynamic>.from(v as Map)),
          ),
        const SizedBox(height: 14),
        const Text(
          'Pengelolaan Armada, Reputasi & Keselamatan',
          style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Material(
          color: Colors.white,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: AppColors.cardBorder),
          ),
          child: Column(
            children: [
              _menuRowTile(
                icon: Icons.build_circle_rounded,
                color: AppColors.goGreenDark,
                title: 'Kalibrasi, Mode Sparepart, Servis & Alert H-30',
                subtitle: 'Atur kg/m³, maintenance log, pajak/KIR & inspeksi',
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => DriverFleetTrustScreen(
                        initialTab: 0,
                        vehicles: _vehicles,
                        ratingAvg: ratingAvg,
                      ),
                    ),
                  );
                },
              ),
              const Divider(height: 1, indent: 54),
              _menuRowTile(
                icon: Icons.workspace_premium_rounded,
                color: AppColors.goOrange,
                title: 'Rating, Balas Ulasan, Badge & Insentif SLA',
                subtitle: 'Rating penumpang vs barang, level Bronze–Gold & skill',
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => DriverFleetTrustScreen(
                        initialTab: 2,
                        vehicles: _vehicles,
                        ratingAvg: ratingAvg,
                      ),
                    ),
                  );
                },
              ),
              const Divider(height: 1, indent: 54),
              _menuRowTile(
                icon: Icons.shield_rounded,
                color: AppColors.danger,
                title: 'Safety, SOS, Uji KIR & Log Audit GPS 30 dtk',
                subtitle: 'Panic button, dokumen wajib tronton & ekspor CSV',
                onTap: () => _openSafetyHub(initialTab: 0),
              ),
              const Divider(height: 1, indent: 54),
              _menuRowTile(
                icon: Icons.favorite_rounded,
                color: AppColors.goPurple,
                title: 'Driver Mode, Kesehatan 4 Jam & Voice-to-Text',
                subtitle: 'Kunci layar fokus, audio trip, lapor masalah & dikte',
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => DriverComplianceGrowthScreen(
                        initialTab: 3,
                        activeWorkDuration: _activeWorkDuration,
                      ),
                    ),
                  );
                },
              ),
              const Divider(height: 1, indent: 54),
              _menuRowTile(
                icon: Icons.settings_outlined,
                color: AppColors.goBlueDark,
                title: 'Pengaturan Profil & Akun',
                subtitle: 'Ubah nama, nomor HP WhatsApp & preferensi',
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => SettingsScreen(
                        loginScreen: const DriverAuthScreen(),
                        onOpenCommissionInvoice: () async {
                          await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) =>
                                  const DriverCommissionInvoiceScreen(),
                            ),
                          );
                          _loadDashboardData();
                        },
                      ),
                    ),
                  );
                },
              ),
              const Divider(height: 1, indent: 54),
              _menuRowTile(
                icon: Icons.logout_rounded,
                color: AppColors.danger,
                title: 'Keluar dari Akun Mitra',
                subtitle: 'Akhiri sesi login perangkat ini',
                onTap: _logout,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCleanHubCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.28)),
          boxShadow: softCardShadow(),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, size: 19, color: color),
            ),
            const SizedBox(height: 8),
            Text(
              title,
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 13,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              subtitle,
              style: const TextStyle(
                fontSize: 10.8,
                color: AppColors.textSecondary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget _menuRowTile({
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return ListTile(
      onTap: onTap,
      leading: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(icon, color: color, size: 20),
      ),
      title: Text(
        title,
        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.2),
      ),
      subtitle: Text(
        subtitle,
        style: const TextStyle(fontSize: 11.4, color: AppColors.textSecondary),
      ),
      trailing: const Icon(
        Icons.chevron_right_rounded,
        color: AppColors.textSecondary,
      ),
    );
  }

  /// Shortcut Widget Layar Utama (Ringan): Status, Saldo, Order Hari Ini + Fokus Driver Mode
  Widget _buildLightweightHomeShortcutWidget(double availBalance) {
    final statusLabel = !_isOnline
        ? 'OFFLINE'
        : (_isRestMode
            ? 'ISTIRAHAT'
            : (_isSiagaMode ? 'SIAGA' : 'ONLINE'));
    final statusColor = !_isOnline
        ? Colors.grey
        : (_isRestMode || _isSiagaMode
            ? const Color(0xFFFBBF24)
            : AppColors.goGreenGlow);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.darkInk,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white12),
      ),
      child: Row(
        children: [
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              color: statusColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 7),
          Text(
            statusLabel,
            style: TextStyle(
              color: statusColor,
              fontWeight: FontWeight.w900,
              fontSize: 11,
            ),
          ),
          Container(
            width: 1,
            height: 16,
            margin: const EdgeInsets.symmetric(horizontal: 9),
            color: Colors.white24,
          ),
          Expanded(
            child: Text(
              'Komisi 15%: ${formatRupiah(_unpaidCommissionTotal)} • $_todayTripCount Order',
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: 11.8,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => DriverComplianceGrowthScreen(
                    initialTab: 0,
                    activeWorkDuration: _activeWorkDuration,
                  ),
                ),
              );
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: AppColors.goGreen.withValues(alpha: 0.25),
                borderRadius: BorderRadius.circular(999),
              ),
              child: const Text(
                'Driver Mode',
                style: TextStyle(
                  color: AppColors.goGreenGlow,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVerificationStatusBanner() {
    final ob = DriverOnboardingState.instance;
    final st = ob.verificationStatus;
    final isApproved = st == 'approved';
    final isRejected = st == 'rejected';
    final accent = isApproved
        ? AppColors.goGreenDark
        : (isRejected ? AppColors.danger : AppColors.goOrange);

    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: accent.withValues(alpha: 0.45),
        ),
        boxShadow: softCardShadow(),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  isApproved
                      ? Icons.verified_rounded
                      : (isRejected
                          ? Icons.error_outline_rounded
                          : Icons.fact_check_outlined),
                  color: accent,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          isApproved
                              ? 'Mitra Terverifikasi ✓'
                              : (isRejected
                                  ? 'Verifikasi Ditolak'
                                  : 'Verifikasi: Pending'),
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13.2,
                            color: accent,
                          ),
                        ),
                        if (ob.isB2BPartner) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.goBlueSoft,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: const Text(
                              'NPWP B2B',
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                                color: AppColors.goBlueDark,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    Text(
                      isRejected
                          ? (ob.rejectionReason ?? 'Dokumen perlu diperbaiki.')
                          : (isApproved
                              ? 'Liveness, KTP, SIM & dokumen armada telah disetujui.'
                              : 'Lengkapi Onboarding 2 Tahap, Liveness, KIR & Tutorial.'),
                      style: const TextStyle(
                        fontSize: 11.4,
                        color: AppColors.textSecondary,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => DriverOnboardingScreen(
                          initialTab: isRejected ? 1 : 2,
                        ),
                      ),
                    );
                    _loadDashboardData();
                  },
                  icon: const Icon(Icons.verified_user_outlined, size: 15),
                  label: Text(
                    isRejected ? 'Perbaiki Dokumen' : 'Onboarding & Status',
                    style: const TextStyle(fontSize: 11.8),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                onPressed: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const DriverOnboardingScreen(
                        initialTab: 3,
                      ),
                    ),
                  );
                  if (mounted) setState(() {});
                },
                icon: const Icon(Icons.play_circle_outline_rounded, size: 15),
                label: const Text(
                  'Tutorial',
                  style: TextStyle(fontSize: 11.8),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _showBlockedScheduleSheet() async {
    final startCtrl = TextEditingController(text: '14:00');
    final endCtrl = TextEditingController(text: '16:00');
    final reasonCtrl = TextEditingController(text: 'Istirahat / Servis');

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            4,
            20,
            MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Blokir Jadwal (Jam Tidak Terima Order)',
                  style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Sistem tidak akan mengirim order otomatis pada rentang jam yang Anda blokir.',
                  style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: const [
                    ('12:00 – 13:30', 'Istirahat Siang'),
                    ('17:30 – 19:00', 'Istirahat Sore'),
                    ('22:00 – 05:00', 'Tidur Malam'),
                  ].map((preset) {
                    return ActionChip(
                      visualDensity: VisualDensity.compact,
                      label: Text('${preset.$1} (${preset.$2})',
                          style: const TextStyle(fontSize: 11.2)),
                      onPressed: () {
                        setState(() {
                          if (!_blockedSlots
                              .any((s) => s['range'] == preset.$1)) {
                            _blockedSlots.add({
                              'range': preset.$1,
                              'reason': preset.$2,
                            });
                          }
                        });
                        setModal(() {});
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: startCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Jam Mulai',
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: endCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Jam Selesai',
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: reasonCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Alasan (Opsional)',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                FilledButton.icon(
                  onPressed: () {
                    final range =
                        '${startCtrl.text.trim()} – ${endCtrl.text.trim()}';
                    if (startCtrl.text.trim().isEmpty ||
                        endCtrl.text.trim().isEmpty) {
                      return;
                    }
                    setState(() {
                      _blockedSlots.add({
                        'range': range,
                        'reason': reasonCtrl.text.trim().isEmpty
                            ? 'Blokir Jadwal'
                            : reasonCtrl.text.trim(),
                      });
                    });
                    setModal(() {});
                  },
                  icon: const Icon(Icons.block_rounded, size: 17),
                  label: const Text('Tambahkan Blokir Jam'),
                ),
                if (_blockedSlots.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  const Text(
                    'Jadwal Diblokir Aktif:',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                  ),
                  const SizedBox(height: 6),
                  ..._blockedSlots.map((slot) {
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.schedule_rounded,
                          color: AppColors.danger, size: 19),
                      title: Text(
                        slot['range'] ?? '-',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      subtitle: Text(slot['reason'] ?? '-'),
                      trailing: IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () {
                          setState(() => _blockedSlots.remove(slot));
                          setModal(() {});
                        },
                      ),
                    );
                  }),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    startCtrl.dispose();
    endCtrl.dispose();
    reasonCtrl.dispose();
  }

  Widget _buildActiveVehiclePortfolioCard() {
    return Container(
      padding: const EdgeInsets.all(14),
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
            children: [
              const Icon(Icons.garage_rounded,
                  color: AppColors.goBlueDark, size: 19),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  'Portofolio Armada — Dipakai Hari Ini (${_vehicles.length})',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                  ),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: _showAddVehicleDialog,
                child: const Text('+ Unit'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: _vehicles.map((raw) {
                final v = Map<String, dynamic>.from(raw as Map);
                final vid = (v['id'] ?? '').toString();
                final selected = vid == _activeVehicleId;
                final vType = (v['vehicle_type'] ?? 'mpv').toString();
                final spec = vehicleLoadSpecFor(
                  vType,
                  customKg: v['max_cargo_kg'],
                );
                return GestureDetector(
                  onTap: () {
                    setState(() {
                      _activeVehicleId = vid;
                      _onlineMode = spec.modeKey;
                      _autoRadiusKm = spec.defaultRadiusKm;
                    });
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          'Armada aktif hari ini: ${v['vehicle_name']} (${v['plate_number']}) • Radius ${spec.defaultRadiusKm.round()} km.',
                        ),
                        backgroundColor: AppColors.goGreenDark,
                      ),
                    );
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: 195,
                    margin: const EdgeInsets.only(right: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: selected
                          ? AppColors.goGreenSoft
                          : AppColors.surfaceBg,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: selected
                            ? AppColors.goGreen
                            : AppColors.cardBorder,
                        width: selected ? 1.8 : 1,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              vehicleCategoryLabel(vType),
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: vehicleCategoryColor(vType),
                              ),
                            ),
                            if (selected)
                              const Icon(
                                Icons.check_circle_rounded,
                                size: 16,
                                color: AppColors.goGreen,
                              ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${v['vehicle_name']}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          '${v['plate_number']} • ${formatCargoCapacity(spec.defaultMaxKg)}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppColors.textSecondary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOnlineHarnessControlCard() {
    final activeAccent = !_isOnline
        ? AppColors.textSecondary
        : (_isSiagaMode ? AppColors.goOrange : AppColors.goGreen);

    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: _isOnline ? activeAccent : AppColors.cardBorder,
          width: _isOnline ? 1.6 : 1,
        ),
        boxShadow: softCardShadow(),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Toggle Besar Online / Offline
          GestureDetector(
            onTap: () => _toggleDriverOnline(!_isOnline),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: !_isOnline
                      ? [const Color(0xFF334155), const Color(0xFF1E293B)]
                      : (_isSiagaMode
                          ? [const Color(0xFFD97706), AppColors.goOrange]
                          : [AppColors.goGreenDark, AppColors.goGreen]),
                ),
                borderRadius: BorderRadius.circular(18),
                boxShadow: _isOnline ? softCardShadow(activeAccent) : null,
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.2),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      !_isOnline
                          ? Icons.power_settings_new_rounded
                          : (_isSiagaMode
                              ? Icons.notifications_paused_rounded
                              : Icons.sensors_rounded),
                      color: Colors.white,
                      size: 26,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          !_isOnline
                              ? 'STATUS: OFFLINE'
                              : (_isSiagaMode
                                  ? 'MODE SIAGA (NOTIF SENYAP)'
                                  : 'STATUS: ONLINE AKTIF'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w900,
                            fontSize: 15,
                          ),
                        ),
                        Text(
                          !_isOnline
                              ? 'Ketuk untuk Go-Online & mulai terima order'
                              : (_isSiagaMode
                                  ? 'Order tetap masuk tanpa suara notifikasi berisik'
                                  : 'Siap menerima order area ${_autoRadiusKm.round()} km • GPS 30 dtk'),
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 11.2,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: _isOnline,
                    activeThumbColor: Colors.white,
                    activeTrackColor: Colors.white.withValues(alpha: 0.35),
                    onChanged: _toggleDriverOnline,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          // Mode Siaga (Notif Senyap) + Blokir Jadwal Bar
          Row(
            children: [
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () {
                    setState(() {
                      _isSiagaMode = !_isSiagaMode;
                      if (_isSiagaMode && !_isOnline) _isOnline = true;
                    });
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          _isSiagaMode
                              ? 'Mode Siaga AKTIF: Order tetap masuk tanpa push notifikasi berisik.'
                              : 'Mode Siaga dimatikan: Notifikasi suara order kembali normal.',
                        ),
                      ),
                    );
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: _isSiagaMode
                          ? AppColors.goOrangeSoft
                          : AppColors.surfaceBg,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: _isSiagaMode
                            ? AppColors.goOrange
                            : AppColors.cardBorder,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.notifications_paused_rounded,
                          size: 16,
                          color: _isSiagaMode
                              ? AppColors.goOrange
                              : AppColors.textSecondary,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _isSiagaMode ? 'Siaga: ON' : 'Mode Siaga',
                            style: TextStyle(
                              fontSize: 11.8,
                              fontWeight: FontWeight.w800,
                              color: _isSiagaMode
                                  ? AppColors.goOrange
                                  : AppColors.textPrimary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: _showBlockedScheduleSheet,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: _blockedSlots.isNotEmpty
                          ? AppColors.dangerSoft
                          : AppColors.surfaceBg,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: _blockedSlots.isNotEmpty
                            ? AppColors.danger.withValues(alpha: 0.45)
                            : AppColors.cardBorder,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.block_rounded,
                          size: 16,
                          color: _blockedSlots.isNotEmpty
                              ? AppColors.danger
                              : AppColors.textSecondary,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _blockedSlots.isNotEmpty
                                ? 'Blokir (${_blockedSlots.length} Jam)'
                                : 'Blokir Jadwal',
                            style: TextStyle(
                              fontSize: 11.8,
                              fontWeight: FontWeight.w800,
                              color: _blockedSlots.isNotEmpty
                                  ? AppColors.danger
                                  : AppColors.textPrimary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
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
                label: Text(item.$2, style: const TextStyle(fontSize: 11.8)),
                selected: _onlineMode == item.$1,
                onSelected: (_) => _selectOnlineMode(item.$1),
              );
            }).toList(),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              const Icon(Icons.radar_rounded, size: 15, color: AppColors.goBlueDark),
              const SizedBox(width: 5),
              Text(
                'Radius ${_autoRadiusKm.round()} km',
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: AppColors.goBlueDark,
                ),
              ),
              Expanded(
                child: Slider(
                  value: _autoRadiusKm.clamp(5, 200),
                  min: 5,
                  max: 200,
                  divisions: 39,
                  activeColor: AppColors.goGreen,
                  onChanged: (v) => setState(() => _autoRadiusKm = v),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDailyPerformanceStrip(double ratingAvg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.darkInk,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          _buildDailyMetric(
            label: 'Selesai',
            value: '$_todayCompletedCount/$_todayTripCount',
            icon: Icons.check_circle_rounded,
            color: AppColors.goGreenGlow,
          ),
          Container(width: 1, height: 30, color: Colors.white12),
          _buildDailyMetric(
            label: 'Pendapatan',
            value: formatRupiah(_todayNetIncome),
            icon: Icons.payments_rounded,
            color: const Color(0xFF38BDF8),
          ),
          Container(width: 1, height: 30, color: Colors.white12),
          _buildDailyMetric(
            label: 'Jam Online',
            value: formatWorkDuration(_activeWorkDuration),
            icon: Icons.timer_rounded,
            color: const Color(0xFFFBBF24),
          ),
          Container(width: 1, height: 30, color: Colors.white12),
          _buildDailyMetric(
            label: 'Rating',
            value: '${ratingAvg.toStringAsFixed(1)} ★',
            icon: Icons.star_rounded,
            color: const Color(0xFFFDE047),
          ),
        ],
      ),
    );
  }

  Widget _buildDailyMetric({
    required String label,
    required String value,
    required IconData icon,
    required Color color,
  }) {
    return Expanded(
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 12.5, color: color),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            value,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12.8,
              fontWeight: FontWeight.w800,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  Widget _buildWalletAndRatingCard(
    double availBalance,
    double heldBalance,
    double ratingAvg,
    int cancelCount,
    bool isNegative,
  ) {
    final hasUnpaid = _unpaidCommissionTotal > 0;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: _partnerStatus == 'suspended'
              ? [const Color(0xFF9F1239), AppColors.danger]
              : [AppColors.darkInk, AppColors.goBlueDark],
        ),
        borderRadius: BorderRadius.circular(26),
        boxShadow: [
          BoxShadow(
            color: AppColors.goBlueDark.withValues(alpha: 0.28),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Row(
                children: [
                  Icon(
                    Icons.receipt_long_rounded,
                    color: Colors.white,
                    size: 16,
                  ),
                  SizedBox(width: 6),
                  Text(
                    'Tagihan Komisi Platform (15%)',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.star_rounded,
                      color: Color(0xFFFDE047),
                      size: 16,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '${ratingAvg.toStringAsFixed(2)} • Batal: $cancelCount',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      formatRupiah(_unpaidCommissionTotal),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 26,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.6,
                      ),
                    ),
                    Text(
                      hasUnpaid
                          ? '$_unpaidInvoiceCount invoice belum dibayar'
                          : 'Tidak ada tunggakan invoice komisi',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: AppColors.goBlueDark,
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                ),
                onPressed: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const DriverCommissionInvoiceScreen(),
                    ),
                  );
                  _loadDashboardData();
                },
                icon: const Icon(Icons.picture_as_pdf_rounded, size: 17),
                label: const Text('Invoice & Ekspor'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Expanded(
                  child: Text(
                    'Pembayaran langsung ke Mitra (Tunai/QRIS/Rekening Mitra)',
                    style: TextStyle(color: Colors.white, fontSize: 11.2),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  'Omzet: ${formatRupiah(_todayNetIncome)}',
                  style: const TextStyle(
                    color: AppColors.goGreenGlow,
                    fontSize: 11.8,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
          if (_expiringDocCount > 0) ...[
            const SizedBox(height: 8),
            Text(
              'Peringatan Izin: $_expiringDocCount dokumen izin (KIR/Izin Trayek/STNK/SIM/Asuransi) kedaluwarsa atau akan habis ≤30 hari.',
              style: const TextStyle(
                color: Color(0xFFFEF08A),
                fontSize: 11.8,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _quickUpdateOrderStatus(
    Map<String, dynamic> b,
    String newStatus,
    String actionTitle,
  ) async {
    final orderId = (b['id'] ?? '').toString();
    if (orderId.isEmpty || _updatingOrderIds.contains(orderId)) return;

    final shortId = orderId.length > 8 ? orderId.substring(0, 8) : orderId;
    if (newStatus == 'completed') {
      final expectedOtp = generateDeliveryOtp(orderId);
      final otpCtrl = TextEditingController();
      bool cashOk = false;
      String? err;
      final ok = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: const Text('Verifikasi OTP Delivery'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Masukkan 4 digit Kode OTP Delivery dari pelanggan/PIC untuk menyelesaikan Order #$shortId.',
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: otpCtrl,
                  keyboardType: TextInputType.number,
                  maxLength: 4,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 8,
                  ),
                  decoration: InputDecoration(
                    labelText: '4 Digit OTP Delivery',
                    errorText: err,
                  ),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: cashOk,
                  onChanged: (v) => setDialogState(() => cashOk = v ?? false),
                  title: Text(
                    'Pembayaran langsung ke Mitra (${formatRupiah(b['total_price'])}) via Tunai/QRIS/Rekening Mitra sudah diterima.',
                    style: const TextStyle(fontSize: 12.5),
                  ),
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
                  if (otpCtrl.text.trim() != expectedOtp) {
                    setDialogState(
                      () => err = 'OTP Delivery tidak cocok! Cek di Customer App.',
                    );
                    return;
                  }
                  if (!cashOk) {
                    setDialogState(
                      () => err = 'Centang konfirmasi pembayaran tunai.',
                    );
                    return;
                  }
                  Navigator.pop(ctx, true);
                },
                child: const Text('Verifikasi & Selesaikan'),
              ),
            ],
          ),
        ),
      );
      if (ok != true || !mounted) return;
    } else {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('$actionTitle?'),
          content: Text(
            'Order #$shortId akan diperbarui statusnya menjadi "${orderStatusLabel(newStatus)}".',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('Ya, $actionTitle'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    setState(() => _updatingOrderIds.add(orderId));
    try {
      final updated = await _supabase
          .from('orders')
          .update({'status': newStatus})
          .eq('id', orderId)
          .select('id, status');
      if ((updated as List).isEmpty) {
        throw 'Perubahan status tidak tersimpan di database (0 baris ter-update — cek RLS policy UPDATE tabel orders untuk driver).';
      }
      if (newStatus == 'completed') {
        try {
          await _supabase.rpc(
            'mark_order_direct_paid',
            params: {
              'p_order_id': orderId,
              'p_payment_method': (b['payment_method'] ?? 'Tunai').toString(),
            },
          );
        } catch (_) {}
        final tripId = (b['trip_id'] ?? '').toString();
        await _completeTripIfAllOrdersDone(tripId);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Order #$shortId berhasil diubah menjadi ${orderStatusLabel(newStatus)}.',
          ),
          backgroundColor: AppColors.goGreenDark,
          action: newStatus == 'completed'
              ? SnackBarAction(
                  label: 'Tab Selesai',
                  textColor: AppColors.goGreenGlow,
                  onPressed: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const MyBookingsScreen(initialTab: 1),
                      ),
                    );
                    _loadDashboardData();
                  },
                )
              : null,
        ),
      );
      await _loadDashboardData();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal memperbarui order: $e'),
          backgroundColor: AppColors.danger,
          duration: const Duration(seconds: 6),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _updatingOrderIds.remove(orderId));
      } else {
        _updatingOrderIds.remove(orderId);
      }
    }
  }

  Future<void> _completeTripIfAllOrdersDone(String tripId) async {
    final uid = _supabase.auth.currentUser?.id;
    if (tripId.isEmpty || uid == null) return;
    try {
      final rows = await _supabase
          .from('orders')
          .select('id, status')
          .eq('trip_id', tripId);
      final list = (rows as List<dynamic>)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      final hasActive = list.any((o) {
        final s = (o['status'] ?? 'pending').toString().trim().toLowerCase();
        return s != 'completed' &&
            s != 'finished' &&
            s != 'done' &&
            s != 'selesai' &&
            s != 'cancelled' &&
            s != 'canceled' &&
            s != 'dibatalkan';
      });
      if (!hasActive && list.isNotEmpty) {
        await _supabase
            .from('trips')
            .update({'status': 'completed'})
            .eq('id', tripId)
            .eq('driver_id', uid);
      }
    } catch (_) {}
  }

  void _openRouteOptimizerMap({String? filterTripId, String? tripTitle}) {
    final orders = _activeBookings
        .map((e) => Map<String, dynamic>.from(e as Map))
        .where((o) =>
            filterTripId == null ||
            (o['trip_id']?.toString() ?? '') == filterTripId)
        .toList();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DriverRouteMapScreen(
          activeOrders: orders,
          tripTitle: tripTitle,
        ),
      ),
    );
  }

  Future<void> _openPickupInMaps(dynamic rawPickupAddress) async {
    final url = extractPickupMapsUrl(rawPickupAddress);
    if (url == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Alamat/titik jemput tidak tersedia.')),
      );
      return;
    }
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Tidak dapat membuka Google Maps: $url')),
      );
    }
  }

  Widget _buildBookingChatCard(Map<String, dynamic> b) {
    final bookingId = (b['id'] ?? '').toString();
    final status = (b['status'] ?? 'pending').toString().toLowerCase();
    final isPending =
        status == 'pending' || status == 'waiting' || status == 'menunggu';
    final isUpdating = _updatingOrderIds.contains(bookingId);
    final customerName = (b['customer_name'] ?? 'Pelanggan').toString();
    final customerPhone = b['customer_phone']?.toString();
    final shortId = bookingId.length > 8 ? bookingId.substring(0, 8) : bookingId;
    final cityRoute = b['origin_city'] != null && b['dest_city'] != null
        ? '${b['origin_city']} → ${b['dest_city']}'
        : null;
    final pickup = cleanPickupAddress(b['pickup_address']);
    final hasPin = hasExplicitMapsPoint(b['pickup_address']);
    final dropoff = cleanAddress(b['dropoff_address']);
    final statusLabel = orderStatusLabel(status);
    final badgeColor = orderStatusColor(status);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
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
          Row(
            children: [
              CircleAvatar(
                radius: 16,
                backgroundColor: AppColors.goGreenSoft,
                child: Text(
                  customerName.isNotEmpty
                      ? customerName[0].toUpperCase()
                      : 'P',
                  style: const TextStyle(
                    color: AppColors.goGreenDark,
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                  ),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  '$customerName • #$shortId',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: badgeColor,
                  ),
                ),
              ),
            ],
          ),
          if (cityRoute != null) ...[
            const SizedBox(height: 8),
            Text(
              cityRoute,
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 13.5,
                color: AppColors.goGreenDark,
              ),
            ),
          ],
          const SizedBox(height: 4),
          Text(
            '$pickup → $dropoff',
            style: const TextStyle(
              fontSize: 12.5,
              color: AppColors.textSecondary,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          if ((b['item_description'] ?? '').toString().trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: AppColors.goOrangeSoft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                (b['item_description'] ?? '').toString().trim(),
                style: const TextStyle(
                  fontSize: 11.8,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ValueListenableBuilder<Map<String, int>>(
                valueListenable: ChatNotifier.instance.unreadByBooking,
                builder: (context, unreadMap, _) {
                  final unread = unreadMap[bookingId] ?? 0;
                  return FilledButton.tonalIcon(
                    onPressed: bookingId.isEmpty
                        ? null
                        : () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => OrderChatScreen(
                                  bookingId: bookingId,
                                  peerName: customerName,
                                  peerPhone: customerPhone,
                                  isOrderActive: true,
                                ),
                              ),
                            );
                          },
                    icon: Badge(
                      isLabelVisible: unread > 0,
                      backgroundColor: AppColors.danger,
                      label: Text('$unread'),
                      child: const Icon(Icons.chat_bubble_rounded, size: 17),
                    ),
                    label: Text(unread > 0 ? 'Chat ($unread)' : 'Chat'),
                  );
                },
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => DriverLiveTrackingScreen(order: b),
                    ),
                  );
                  _loadDashboardData();
                },
                icon: const Icon(Icons.radar_rounded, size: 17),
                label: const Text('Live & Milestone'),
              ),
              OutlinedButton.icon(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => EpodCaptureScreen(
                        order: b,
                        stage: status == 'loading' ? 'loading' : 'delivery',
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.draw_rounded, size: 17),
                label: const Text('e-POD'),
              ),
              OutlinedButton.icon(
                onPressed: () => _openPickupInMaps(b['pickup_address']),
                icon: const Icon(Icons.map_rounded, size: 17),
                label: Text(hasPin ? 'G-Maps' : 'Cari Maps'),
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  final pt = extractLatLngFromAddress(b['pickup_address']);
                  final uri = pt != null
                      ? Uri.parse(
                          'https://waze.com/ul?ll=${pt.latitude},${pt.longitude}&navigate=yes',
                        )
                      : Uri.parse(
                          'https://waze.com/ul?q=${Uri.encodeComponent(pickup)}&navigate=yes',
                        );
                  await launchUrl(uri, mode: LaunchMode.externalApplication);
                },
                icon: const Icon(Icons.navigation_rounded, size: 17),
                label: const Text('Waze'),
              ),
              if (isPending)
                FilledButton.icon(
                  onPressed: isUpdating
                      ? null
                      : () => _quickUpdateOrderStatus(
                            b,
                            'confirmed',
                            'Terima Pesanan',
                          ),
                  icon: const Icon(Icons.check_rounded, size: 18),
                  label: const Text('Terima'),
                )
              else
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.goGreenDark,
                  ),
                  onPressed: isUpdating
                      ? null
                      : () => _quickUpdateOrderStatus(
                            b,
                            'completed',
                            'Selesaikan Pesanan',
                          ),
                  icon: const Icon(Icons.done_all_rounded, size: 18),
                  label: const Text('Selesaikan'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  void _showStnkPhotoPreview(String plateNumber, String rawPathOrUrl) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Foto STNK • $plateNumber'),
        content: FutureBuilder<String?>(
          future: resolvePrivateStorageUrl(
            _supabase,
            rawPathOrUrl,
            defaultBucket: 'stnk_documents',
          ),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const SizedBox(
                height: 160,
                child: Center(child: CircularProgressIndicator()),
              );
            }
            final signedUrl = snapshot.data;
            if (signedUrl == null || signedUrl.isEmpty) {
              return const Padding(
                padding: EdgeInsets.all(20),
                child: Text('Gagal membuat tautan aman (Signed URL) untuk STNK.'),
              );
            }
            return ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.network(
                signedUrl,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const Padding(
                  padding: EdgeInsets.all(20),
                  child: Text('Gagal memuat foto STNK.'),
                ),
              ),
            );
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Tutup'),
          ),
        ],
      ),
    );
  }

  Widget _buildVehicleCard(Map<String, dynamic> v) {
    final type = (v['vehicle_type'] ?? 'mpv').toString();
    final isCargo = _isCargoVehicle(type);
    final isDump = isDumpTruckType(type);
    final catColor = vehicleCategoryColor(type);
    final catLabel = vehicleCategoryLabel(type);
    final verStatus = (v['verification_status'] ?? 'pending').toString();
    final isVerified = verStatus.toLowerCase() == 'verified' ||
        verStatus.toLowerCase() == 'approved';
    final stnkPhotoUrl = (v['stnk_photo_url'] ?? '').toString().trim();

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.cardBorder),
        boxShadow: softCardShadow(),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: catColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(
              isDump
                  ? Icons.fire_truck_rounded
                  : (isCargo
                      ? Icons.local_shipping_rounded
                      : Icons.directions_car_filled_rounded),
              color: catColor,
              size: 24,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: catColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        catLabel,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: catColor,
                        ),
                      ),
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: isVerified
                            ? AppColors.goGreenSoft
                            : AppColors.goOrangeSoft,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        verStatus,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: isVerified
                              ? AppColors.goGreenDark
                              : AppColors.goOrange,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                Text(
                  '${v['vehicle_name']} • ${v['plate_number']}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  isDump
                      ? 'Kapasitas ${formatCargoCapacity(v['max_cargo_kg'])} (${estimateDumpCubic(v['max_cargo_kg'])})'
                      : (isCargo
                          ? 'Muatan Maks: ${formatCargoCapacity(v['max_cargo_kg'])}'
                          : '${v['max_passengers']} Kursi • Bagasi ${formatCargoCapacity(v['max_cargo_kg'])}'),
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Builder(
                  builder: (_) {
                    final spec = vehicleLoadSpecFor(
                      type,
                      customKg: v['max_cargo_kg'],
                    );
                    return Text(
                      'Volume ${spec.maxVolumeM3} m³ • Maks Dimensi ${spec.maxDimensionsCm}',
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.goBlueDark,
                        fontWeight: FontWeight.w700,
                      ),
                    );
                  },
                ),
                Text(
                  'STNK: ${v['stnk_number'] ?? '-'}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                Builder(
                  builder: (_) {
                    final docs = DriverSafetyState.instance.docsForVehicle(v);
                    final isTronton = type.toLowerCase() == 'flatbed_truck';
                    final hasKir = docs['kir_number'].toString().isNotEmpty;
                    final hasKtp = docs['ktp_number'].toString().isNotEmpty;
                    return Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: Wrap(
                        spacing: 5,
                        runSpacing: 4,
                        children: [
                          _miniCompliancePill(
                            hasKtp ? 'KTP ✓' : 'KTP',
                            hasKtp ? AppColors.goGreenDark : AppColors.textSecondary,
                          ),
                          _miniCompliancePill(
                            isTronton ? 'SIM B2 ✓' : 'SIM ✓',
                            AppColors.goGreenDark,
                          ),
                          _miniCompliancePill(
                            hasKir
                                ? 'KIR ✓'
                                : (isTronton ? 'WAJIB KIR!' : 'KIR -'),
                            hasKir
                                ? AppColors.goGreenDark
                                : (isTronton
                                    ? AppColors.danger
                                    : AppColors.textSecondary),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          if (stnkPhotoUrl.isNotEmpty)
            IconButton(
              icon: const Icon(
                Icons.document_scanner_outlined,
                color: AppColors.goBlueDark,
              ),
              tooltip: 'Lihat Foto STNK',
              onPressed: () => _showStnkPhotoPreview(
                (v['plate_number'] ?? '-').toString(),
                stnkPhotoUrl,
              ),
            ),
        ],
      ),
    );
  }

  Widget _miniCompliancePill(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 9.8,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );
  }

  Future<void> _showEditTripScheduleDialog(Map<String, dynamic> trip) async {
    final tripId = (trip['id'] ?? '').toString();
    final uid = _supabase.auth.currentUser?.id;
    if (tripId.isEmpty || uid == null) return;

    DateTime selectedTime =
        DateTime.tryParse(trip['departure_time']?.toString() ?? '')?.toLocal() ??
            DateTime.now().add(const Duration(hours: 2));
    bool isSaving = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return AlertDialog(
            title: const Text('Ubah Tanggal & Jam Jemput'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '${trip['origin_city'] ?? '-'} → ${trip['dest_city'] ?? '-'}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                Text(
                  'Sesuaikan tanggal & jam keberangkatan pikap/truk sesuai kesepakatan dengan pelanggan.',
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                ),
                const SizedBox(height: 14),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      vertical: 12,
                      horizontal: 12,
                    ),
                    alignment: Alignment.centerLeft,
                  ),
                  onPressed: isSaving
                      ? null
                      : () async {
                          final now = DateTime.now();
                          final date = await showDatePicker(
                            context: ctx,
                            initialDate: selectedTime,
                            firstDate: DateTime(now.year, now.month, now.day),
                            lastDate: now.add(const Duration(days: 90)),
                          );
                          if (date == null) return;
                          setDialogState(() {
                            selectedTime = DateTime(
                              date.year,
                              date.month,
                              date.day,
                              selectedTime.hour,
                              selectedTime.minute,
                            );
                          });
                        },
                  icon: const Icon(Icons.calendar_today, size: 18),
                  label: Text(
                    'Tanggal: ${selectedTime.day.toString().padLeft(2, '0')}/'
                    '${selectedTime.month.toString().padLeft(2, '0')}/'
                    '${selectedTime.year}',
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      vertical: 12,
                      horizontal: 12,
                    ),
                    alignment: Alignment.centerLeft,
                  ),
                  onPressed: isSaving
                      ? null
                      : () async {
                          final time = await showTimePicker(
                            context: ctx,
                            initialTime: TimeOfDay.fromDateTime(selectedTime),
                          );
                          if (time == null) return;
                          setDialogState(() {
                            selectedTime = DateTime(
                              selectedTime.year,
                              selectedTime.month,
                              selectedTime.day,
                              time.hour,
                              time.minute,
                            );
                          });
                        },
                  icon: const Icon(Icons.access_time, size: 18),
                  label: Text(
                    'Jam: ${selectedTime.hour.toString().padLeft(2, '0')}:'
                    '${selectedTime.minute.toString().padLeft(2, '0')} WIB',
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: isSaving ? null : () => Navigator.pop(ctx),
                child: const Text('Batal'),
              ),
              FilledButton(
                onPressed: isSaving
                    ? null
                    : () async {
                        setDialogState(() => isSaving = true);
                        try {
                          await _supabase
                              .from('trips')
                              .update({
                                'departure_time':
                                    selectedTime.toUtc().toIso8601String(),
                              })
                              .eq('id', tripId)
                              .eq('driver_id', uid);
                          if (!ctx.mounted) return;
                          Navigator.pop(ctx);
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Tanggal & jam jadwal berhasil diperbarui.',
                              ),
                            ),
                          );
                          _loadDashboardData();
                        } catch (e) {
                          setDialogState(() => isSaving = false);
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Gagal mengubah jadwal: $e'),
                            ),
                          );
                        }
                      },
                child: Text(isSaving ? 'Menyimpan...' : 'Simpan Jadwal'),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildTripCard(Map<String, dynamic> trip) {
    final vehicle = trip['vehicles'] is Map ? trip['vehicles'] as Map : null;
    final type = (vehicle?['vehicle_type'] ?? 'mpv').toString();
    final isCargo = _isCargoVehicle(type);
    final status = (trip['status'] ?? 'scheduled').toString();

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.cardBorder),
        boxShadow: softCardShadow(),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${trip['origin_city']} → ${trip['dest_city']}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                        ),
                      ),
                    ),
                    if (status == 'full')
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.dangerSoft,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text(
                          'PENUH • TUTUP OTOMATIS',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: AppColors.danger,
                          ),
                        ),
                      )
                    else if (isCargo)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.goOrangeSoft,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text(
                          'Jadwal Fleksibel',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: AppColors.goOrange,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 5),
                Text(
                  '${vehicle?['vehicle_name'] ?? 'Armada'} (${vehicle?['plate_number'] ?? '-'}) • Kuota ${trip['terisi'] ?? 0}/${trip['kapasitas'] ?? trip['available_seats'] ?? 1} • $status',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
                if (trip['departure_time'] != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    isCargo
                        ? 'Kesepakatan Jemput: ${formatDepartureTime(trip['departure_time'])}'
                        : 'Berangkat: ${formatDepartureTime(trip['departure_time'])}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.goBlueDark,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 5),
                Text(
                  isDumpTruckType(type)
                      ? 'Kapasitas: ${formatCargoCapacity(trip['available_cargo_kg'])} (${estimateDumpCubic(trip['available_cargo_kg'])}) • ${formatRupiah(trip['charter_price'])}/Rit'
                      : (isCargo
                          ? 'Muatan: ${formatCargoCapacity(trip['available_cargo_kg'])} • Sewa: ${formatRupiah(trip['charter_price'])}/Trip'
                          : 'Sisa: ${trip['available_seats']} Kursi, ${formatCargoCapacity(trip['available_cargo_kg'])} • ${formatRupiah(trip['price_per_seat'])}/Kursi'),
                  style: const TextStyle(
                    fontSize: 12.8,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
            if (status == 'scheduled')
              IconButton(
                icon: const Icon(
                  Icons.alt_route_rounded,
                  color: AppColors.goGreenDark,
                ),
                tooltip: 'Peta & Rute Optimal Jadwal Ini',
                onPressed: () => _openRouteOptimizerMap(
                  filterTripId: trip['id'].toString(),
                  tripTitle: '${trip['origin_city']} → ${trip['dest_city']}',
                ),
              ),
            if (status == 'scheduled' && isCargo)
              IconButton(
                icon: const Icon(
                  Icons.edit_calendar_rounded,
                  color: AppColors.goBlueDark,
                ),
                tooltip: 'Edit Tanggal & Jam',
                onPressed: () => _showEditTripScheduleDialog(trip),
              ),
          if (status == 'scheduled')
            IconButton(
              icon: const Icon(
                Icons.delete_outline_rounded,
                color: AppColors.danger,
              ),
              tooltip: 'Hapus / Batalkan Jadwal',
              onPressed: () => _removeOrCancelTrip(trip['id'].toString()),
            ),
        ],
      ),
    );
  }
}