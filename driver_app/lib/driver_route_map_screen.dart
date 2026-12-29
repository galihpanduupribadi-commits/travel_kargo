import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher/url_launcher.dart';
import 'app_theme.dart';
import 'format_utils.dart';
import 'order_chat_screen.dart';
import 'route_optimizer.dart';

const LatLng _kDefaultDriverCenter = LatLng(-2.2136, 113.9108);
const String _kCartoVoyagerTiles =
    'https://basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}@2x.png';

class DriverRouteMapScreen extends StatefulWidget {
  final List<Map<String, dynamic>> activeOrders;
  final String? tripTitle;

  const DriverRouteMapScreen({
    super.key,
    required this.activeOrders,
    this.tripTitle,
  });

  @override
  State<DriverRouteMapScreen> createState() => _DriverRouteMapScreenState();
}

class _DriverRouteMapScreenState extends State<DriverRouteMapScreen> {
  final MapController _mapCtrl = MapController();

  RouteOptimizationMode _mode = RouteOptimizationMode.pickupAllFirst;
  bool _showBaselineComparison = false;
  bool _demoMode = false;
  bool _locatingDriver = false;
  LatLng? _driverPos;
  String? _selectedStopId;

  late List<RouteStop> _rawPinnedStops;
  late List<Map<String, dynamic>> _unpinnedOrders;
  late RouteOptimizationResult _result;

  @override
  void initState() {
    super.initState();
    _rebuildStopsAndOptimize();
    _tryFetchDriverGps(silent: true);
  }

  List<RouteStop> _buildDemoStops() {
    // Simulasi realistis 4 penumpang travel dengan urutan order masuk yang zig-zag
    // agar terlihat jelas cara algoritma menyusun rute paling efektif.
    return const [
      RouteStop(
        id: 'demo1_p',
        orderId: 'demo1',
        shortOrderId: 'TRV-01',
        customerName: 'Budi Santoso',
        type: StopType.pickup,
        address: 'Jl. Tjilik Riwut Km 4 (Utara)',
        point: LatLng(-2.1920, 113.8965),
        serviceLabel: 'Kursi Travel',
        seatsBooked: 2,
      ),
      RouteStop(
        id: 'demo2_p',
        orderId: 'demo2',
        shortOrderId: 'TRV-02',
        customerName: 'Siti Rahma',
        type: StopType.pickup,
        address: 'Jl. RTA Milono Km 3 (Selatan)',
        point: LatLng(-2.2385, 113.9240),
        serviceLabel: 'Kursi Travel',
        seatsBooked: 1,
      ),
      RouteStop(
        id: 'demo3_p',
        orderId: 'demo3',
        shortOrderId: 'TRV-03',
        customerName: 'Andi Wijaya',
        type: StopType.pickup,
        address: 'Jl. Yos Sudarso Pusat Kota',
        point: LatLng(-2.2080, 113.9145),
        serviceLabel: 'Kursi Travel',
        seatsBooked: 1,
      ),
      RouteStop(
        id: 'demo4_p',
        orderId: 'demo4',
        shortOrderId: 'TRV-04',
        customerName: 'Dewi Lestari',
        type: StopType.pickup,
        address: 'Jl. G. Obos Induk',
        point: LatLng(-2.2265, 113.9080),
        serviceLabel: 'Kursi Travel',
        seatsBooked: 2,
      ),
      RouteStop(
        id: 'demo1_d',
        orderId: 'demo1',
        shortOrderId: 'TRV-01',
        customerName: 'Budi Santoso',
        type: StopType.dropoff,
        address: 'Jl. Mahir Mahar Lingkar Luar (Arah Timur)',
        point: LatLng(-2.2560, 113.9520),
        serviceLabel: 'Kursi Travel',
        seatsBooked: 2,
      ),
      RouteStop(
        id: 'demo2_d',
        orderId: 'demo2',
        shortOrderId: 'TRV-02',
        customerName: 'Siti Rahma',
        type: StopType.dropoff,
        address: 'Terminal Kalampangan',
        point: LatLng(-2.2750, 113.9880),
        serviceLabel: 'Kursi Travel',
        seatsBooked: 1,
      ),
      RouteStop(
        id: 'demo3_d',
        orderId: 'demo3',
        shortOrderId: 'TRV-03',
        customerName: 'Andi Wijaya',
        type: StopType.dropoff,
        address: 'Bundaran Sabaru',
        point: LatLng(-2.2640, 113.9680),
        serviceLabel: 'Kursi Travel',
        seatsBooked: 1,
      ),
      RouteStop(
        id: 'demo4_d',
        orderId: 'demo4',
        shortOrderId: 'TRV-04',
        customerName: 'Dewi Lestari',
        type: StopType.dropoff,
        address: 'Simpang Kereng Bangkirai',
        point: LatLng(-2.2690, 113.9400),
        serviceLabel: 'Kursi Travel',
        seatsBooked: 2,
      ),
    ];
  }

  void _rebuildStopsAndOptimize() {
    if (_demoMode) {
      _rawPinnedStops = _buildDemoStops();
      _unpinnedOrders = const [];
    } else {
      final stops = <RouteStop>[];
      final unpinned = <Map<String, dynamic>>[];

      for (final o in widget.activeOrders) {
        final orderId = (o['id'] ?? '').toString();
        final shortId = orderId.length > 8 ? orderId.substring(0, 8) : orderId;
        final customerName = (o['customer_name'] ?? 'Pelanggan').toString();
        final customerPhone = o['customer_phone']?.toString();
        final seats = (o['seats_booked'] as num? ?? 0).toInt();
        final cargo = (o['cargo_weight_kg'] as num? ?? 0).toDouble();
        final desc = (o['item_description'] ?? '').toString().trim();
        final status = (o['status'] ?? 'confirmed').toString();
        final sLabel = serviceTypeLabel(o['service_type']);

        final pickupStops = parseMultiStopAddresses(o['pickup_address']);
        final pinnedPickups =
            pickupStops.where((e) => e.value != null).toList();
        final dropoffStops = parseMultiStopAddresses(o['dropoff_address']);
        final pinnedDropoffs =
            dropoffStops.where((e) => e.value != null).toList();

        if (pinnedPickups.isEmpty && pinnedDropoffs.isEmpty) {
          unpinned.add(o);
          continue;
        }
        for (int pIdx = 0; pIdx < pinnedPickups.length; pIdx++) {
          final entry = pinnedPickups[pIdx];
          stops.add(
            RouteStop(
              id: '${orderId}_p_$pIdx',
              orderId: orderId,
              shortOrderId: shortId,
              customerName: pinnedPickups.length > 1
                  ? '$customerName (Jemput ${pIdx + 1})'
                  : customerName,
              customerPhone: customerPhone,
              type: StopType.pickup,
              address: entry.key,
              point: entry.value!,
              serviceLabel: sLabel,
              seatsBooked: seats,
              cargoKg: cargo,
              itemDescription: desc,
              orderStatus: status,
            ),
          );
        }
        for (int dIdx = 0; dIdx < pinnedDropoffs.length; dIdx++) {
          final entry = pinnedDropoffs[dIdx];
          stops.add(
            RouteStop(
              id: '${orderId}_d_$dIdx',
              orderId: orderId,
              shortOrderId: shortId,
              customerName: pinnedDropoffs.length > 1
                  ? '$customerName (Stop ${dIdx + 1})'
                  : customerName,
              customerPhone: customerPhone,
              type: StopType.dropoff,
              address: entry.key,
              point: entry.value!,
              serviceLabel: sLabel,
              seatsBooked: seats,
              cargoKg: cargo,
              itemDescription: desc,
              orderStatus: status,
            ),
          );
        }
      }

      _rawPinnedStops = stops;
      _unpinnedOrders = unpinned;
    }

    _result = RouteOptimizer.optimize(
      rawStops: _rawPinnedStops,
      driverStart: _demoMode ? const LatLng(-2.2145, 113.9110) : _driverPos,
      mode: _mode,
    );
  }

  Future<void> _tryFetchDriverGps({bool silent = false}) async {
    if (!silent) setState(() => _locatingDriver = true);
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) {
        if (!silent) throw 'GPS perangkat belum aktif.';
        return;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied && !silent) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        if (!silent) throw 'Izin lokasi ditolak di perangkat/browser.';
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      );
      if (!mounted) return;
      setState(() {
        _driverPos = LatLng(pos.latitude, pos.longitude);
        _rebuildStopsAndOptimize();
      });
      _fitAllPoints();
    } catch (e) {
      if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$e'), backgroundColor: AppColors.danger),
        );
      }
    } finally {
      if (mounted && !silent) setState(() => _locatingDriver = false);
    }
  }

  void _fitAllPoints() {
    final pts = <LatLng>[
      if (_result.startPoint != null) _result.startPoint!,
      ..._result.optimizedStops.map((s) => s.point),
    ];
    if (pts.isEmpty) return;
    if (pts.length == 1) {
      _mapCtrl.move(pts.first, 15);
      return;
    }
    try {
      _mapCtrl.fitCamera(
        CameraFit.bounds(
          bounds: LatLngBounds.fromPoints(pts),
          padding: const EdgeInsets.all(48),
        ),
      );
    } catch (_) {}
  }

  Future<void> _launchUrl(String url) async {
    if (url.isEmpty) return;
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tidak dapat membuka Google Maps.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final optStops = _result.optimizedStops;
    final baseStops = _result.baselineStops;

    final optPolylinePoints = <LatLng>[
      if (_result.startPoint != null) _result.startPoint!,
      ...optStops.map((s) => s.point),
    ];
    final basePolylinePoints = <LatLng>[
      if (_result.startPoint != null) _result.startPoint!,
      ...baseStops.map((s) => s.point),
    ];

    final initialCenter = optPolylinePoints.isNotEmpty
        ? optPolylinePoints.first
        : _kDefaultDriverCenter;

    return Scaffold(
      backgroundColor: AppColors.surfaceBg,
      appBar: AppBar(
        backgroundColor: AppColors.darkInk,
        foregroundColor: Colors.white,
        surfaceTintColor: AppColors.darkInk,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.tripTitle ?? 'Peta Penjemputan & Rute',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
            Text(
              _demoMode
                  ? 'Mode Simulasi 4 Penumpang'
                  : '${optStops.length} titik GPS terdeteksi',
              style: const TextStyle(
                color: AppColors.goGreenGlow,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: _demoMode ? 'Kembali ke Data Asli' : 'Simulasi 4 Penumpang',
            onPressed: () {
              setState(() {
                _demoMode = !_demoMode;
                _selectedStopId = null;
                _rebuildStopsAndOptimize();
              });
              WidgetsBinding.instance.addPostFrameCallback((_) => _fitAllPoints());
            },
            icon: Icon(
              _demoMode ? Icons.science_rounded : Icons.science_outlined,
              color: _demoMode ? AppColors.goGreenGlow : Colors.white,
            ),
          ),
          IconButton(
            tooltip: 'Perbarui GPS Sopir',
            onPressed: _locatingDriver ? null : () => _tryFetchDriverGps(),
            icon: _locatingDriver
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.my_location_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          // ===== TOP INTERACTIVE MAP =====
          SizedBox(
            height: MediaQuery.of(context).size.height * 0.42,
            child: Stack(
              children: [
                FlutterMap(
                  mapController: _mapCtrl,
                  options: MapOptions(
                    initialCenter: initialCenter,
                    initialZoom: 13.0,
                    initialCameraFit: optPolylinePoints.length >= 2
                        ? CameraFit.bounds(
                            bounds: LatLngBounds.fromPoints(optPolylinePoints),
                            padding: const EdgeInsets.all(48),
                          )
                        : null,
                  ),
                  children: [
                    TileLayer(
                      urlTemplate: _kCartoVoyagerTiles,
                      userAgentPackageName: 'com.travelkargo.driver_app',
                    ),
                    // Baseline Comparison Polyline (Unoptimized)
                    if (_showBaselineComparison &&
                        basePolylinePoints.length >= 2)
                      PolylineLayer(
                        polylines: [
                          Polyline(
                            points: basePolylinePoints,
                            color: AppColors.danger.withValues(alpha: 0.5),
                            strokeWidth: 3.0,
                          ),
                        ],
                      ),
                    // Optimal Route Polyline
                    if (optPolylinePoints.length >= 2)
                      PolylineLayer(
                        polylines: [
                          Polyline(
                            points: optPolylinePoints,
                            color: AppColors.goGreen,
                            strokeWidth: 5.0,
                            borderColor: Colors.white,
                            borderStrokeWidth: 1.5,
                          ),
                        ],
                      ),
                    // Markers
                    MarkerLayer(
                      markers: [
                        if (_result.startPoint != null)
                          Marker(
                            point: _result.startPoint!,
                            width: 44,
                            height: 44,
                            child: Container(
                              decoration: BoxDecoration(
                                color: AppColors.goBlue.withValues(alpha: 0.22),
                                shape: BoxShape.circle,
                              ),
                              padding: const EdgeInsets.all(8),
                              child: Container(
                                decoration: BoxDecoration(
                                  color: AppColors.goBlue,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white,
                                    width: 2.5,
                                  ),
                                ),
                                child: const Icon(
                                  Icons.directions_car_rounded,
                                  color: Colors.white,
                                  size: 14,
                                ),
                              ),
                            ),
                          ),
                        ...List.generate(optStops.length, (i) {
                          final stop = optStops[i];
                          final isPickup = stop.type == StopType.pickup;
                          final color =
                              isPickup ? AppColors.goGreen : AppColors.goOrange;
                          final selected = _selectedStopId == stop.id;
                          return Marker(
                            point: stop.point,
                            width: selected ? 132 : 96,
                            height: 54,
                            child: GestureDetector(
                              onTap: () {
                                setState(() => _selectedStopId = stop.id);
                                _mapCtrl.move(stop.point, 14.5);
                              },
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: selected ? AppColors.darkInk : color,
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: Colors.white,
                                        width: 1.5,
                                      ),
                                      boxShadow: softCardShadow(),
                                    ),
                                    child: Text(
                                      '${i + 1}. ${isPickup ? 'Jemput' : 'Antar'}',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  Icon(
                                    Icons.location_on_rounded,
                                    size: selected ? 30 : 25,
                                    color: selected ? AppColors.darkInk : color,
                                  ),
                                ],
                              ),
                            ),
                          );
                        }),
                      ],
                    ),
                  ],
                ),

                // Floating Map Controls
                Positioned(
                  top: 10,
                  left: 12,
                  right: 12,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _buildFloatingModeChip(
                          label: 'Jemput Semua Dulu',
                          selected:
                              _mode == RouteOptimizationMode.pickupAllFirst,
                          onTap: () {
                            setState(() {
                              _mode = RouteOptimizationMode.pickupAllFirst;
                              _rebuildStopsAndOptimize();
                            });
                          },
                        ),
                        const SizedBox(width: 8),
                        _buildFloatingModeChip(
                          label: 'Jarak Terdekat (Campuran)',
                          selected:
                              _mode == RouteOptimizationMode.mixedShortest,
                          onTap: () {
                            setState(() {
                              _mode = RouteOptimizationMode.mixedShortest;
                              _rebuildStopsAndOptimize();
                            });
                          },
                        ),
                        const SizedBox(width: 8),
                        _buildFloatingModeChip(
                          label: _showBaselineComparison
                              ? 'Sembunyikan Rute Awal'
                              : 'Bandingkan Rute Awal',
                          selected: _showBaselineComparison,
                          activeColor: AppColors.danger,
                          onTap: () => setState(
                            () => _showBaselineComparison =
                                !_showBaselineComparison,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                Positioned(
                  right: 12,
                  bottom: 12,
                  child: FloatingActionButton.small(
                    heroTag: 'fit_route',
                    backgroundColor: Colors.white,
                    foregroundColor: AppColors.goGreenDark,
                    onPressed: _fitAllPoints,
                    child: const Icon(Icons.fit_screen_rounded),
                  ),
                ),
              ],
            ),
          ),

          // ===== BOTTOM ANALYTICS & OPTIMIZED STOP LIST =====
          Expanded(
            child: AppViewport(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 96),
                children: [
                  if (optStops.isEmpty) ...[
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: AppColors.cardBorder),
                        boxShadow: softCardShadow(),
                      ),
                      child: Column(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: const BoxDecoration(
                              color: AppColors.goGreenSoft,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.alt_route_rounded,
                              size: 32,
                              color: AppColors.goGreen,
                            ),
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'Belum Ada Pesanan Aktif dengan Titik GPS',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                            ),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Saat pelanggan memilih titik jemput/tujuan di peta, algoritma akan otomatis menyusun urutan jemput & antar paling hemat jarak.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 14),
                          FilledButton.icon(
                            onPressed: () {
                              setState(() {
                                _demoMode = true;
                                _rebuildStopsAndOptimize();
                              });
                              WidgetsBinding.instance.addPostFrameCallback(
                                (_) => _fitAllPoints(),
                              );
                            },
                            icon: const Icon(Icons.science_rounded, size: 18),
                            label: const Text(
                              'Coba Simulasi Optimasi 4 Penumpang',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ] else ...[
                    // Efficiency Analytics Card
                    _buildEfficiencyCard(),
                    const SizedBox(height: 16),

                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Urutan Rute Optimal (${optStops.length} Titik)',
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        if (_demoMode)
                          TextButton(
                            onPressed: () {
                              setState(() {
                                _demoMode = false;
                                _rebuildStopsAndOptimize();
                              });
                            },
                            child: const Text('Keluar Simulasi'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),

                    ...List.generate(optStops.length, (i) {
                      return _buildStopCard(i, optStops[i]);
                    }),
                  ],

                  if (_unpinnedOrders.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Text(
                      'Pesanan Tanpa Koordinat GPS (${_unpinnedOrders.length})',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ..._unpinnedOrders.map((o) {
                      final name = (o['customer_name'] ?? 'Pelanggan').toString();
                      final pickup = cleanAddress(o['pickup_address']);
                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: AppColors.cardBorder),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.location_off_outlined,
                              color: AppColors.goOrange,
                              size: 20,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    name,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                  Text(
                                    pickup,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: AppColors.textSecondary,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                            TextButton(
                              onPressed: () =>
                                  _launchUrl(buildGoogleMapsUrl(pickup)),
                              child: const Text('Cari Maps'),
                            ),
                          ],
                        ),
                      );
                    }),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: optStops.isEmpty
          ? null
          : Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: AppColors.cardBorder)),
              ),
              child: SafeArea(
                top: false,
                child: AppViewport(
                  shrinkHeight: true,
                  child: FilledButton.icon(
                    onPressed: () => _launchUrl(_result.googleMapsMultiStopUrl),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 15),
                    ),
                    icon: const Icon(Icons.navigation_rounded, size: 20),
                    label: const Text(
                      'Mulai Navigasi Multi-Stop di Google Maps',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ),
            ),
    );
  }

  Widget _buildFloatingModeChip({
    required String label,
    required bool selected,
    Color activeColor = AppColors.goGreen,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? activeColor : Colors.white,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? activeColor : AppColors.cardBorder,
          ),
          boxShadow: softCardShadow(),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            color: selected ? Colors.white : AppColors.textPrimary,
          ),
        ),
      ),
    );
  }

  Widget _buildEfficiencyCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.darkInk, AppColors.goGreenDeep],
        ),
        borderRadius: BorderRadius.circular(24),
        boxShadow: softCardShadow(),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: AppColors.goGreenGlow.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.auto_graph_rounded,
                      size: 14,
                      color: AppColors.goGreenGlow,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      'Skor Efektivitas: ${_result.effectivenessScore}/100',
                      style: const TextStyle(
                        color: AppColors.goGreenGlow,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              if (_result.savedDistanceKm >= 0.2)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.goGreen,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    'Hemat ${_result.savingsPercent.toStringAsFixed(0)}%',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _buildMetricCol(
                'Jarak Optimal',
                formatDistanceKm(_result.optimizedDistanceKm),
              ),
              _buildMetricCol(
                'Hemat Jarak',
                _result.savedDistanceKm >= 0.1
                    ? formatDistanceKm(_result.savedDistanceKm)
                    : 'Optimal',
              ),
              _buildMetricCol(
                'Est. Waktu',
                formatEtaMinutes(_result.estimatedTotalMinutes),
              ),
              _buildMetricCol(
                'Hemat BBM',
                '${_result.estimatedFuelSavedLiters.toStringAsFixed(1)} L',
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            _result.summaryInsight,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.85),
              fontSize: 12,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMetricCol(String label, String value) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.65),
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStopCard(int index, RouteStop stop) {
    final isPickup = stop.type == StopType.pickup;
    final accent = isPickup ? AppColors.goGreen : AppColors.goOrange;
    final softBg = isPickup ? AppColors.goGreenSoft : AppColors.goOrangeSoft;
    final isSelected = _selectedStopId == stop.id;

    return GestureDetector(
      onTap: () {
        setState(() => _selectedStopId = stop.id);
        _mapCtrl.move(stop.point, 15.0);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSelected ? accent : AppColors.cardBorder,
            width: isSelected ? 1.8 : 1,
          ),
          boxShadow: softCardShadow(),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(12),
              ),
              alignment: Alignment.center,
              child: Text(
                '${index + 1}',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                ),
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
                          horizontal: 8,
                          vertical: 2.5,
                        ),
                        decoration: BoxDecoration(
                          color: softBg,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          isPickup ? 'JEMPUT' : 'ANTAR',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: accent,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          stop.customerName,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 14,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text(
                        '+${formatDistanceKm(stop.legDistanceKm)}',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.goBlueDark,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    stop.address,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Text(
                        'ETA ${formatEtaMinutes(stop.cumulativeEtaMin)}'
                        '${stop.seatsBooked > 0 ? ' • ${stop.seatsBooked} Kursi' : ''}'
                        '${stop.cargoKg > 0 ? ' • ${formatCargoCapacity(stop.cargoKg)}' : ''}',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Buka titik ini di Google Maps',
                        onPressed: () => _launchUrl(
                          'https://www.google.com/maps/search/?api=1&query=${stop.point.latitude},${stop.point.longitude}',
                        ),
                        icon: const Icon(
                          Icons.directions_rounded,
                          size: 19,
                          color: AppColors.goGreenDark,
                        ),
                      ),
                      if (!_demoMode && stop.orderId.isNotEmpty)
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Chat Pelanggan',
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => OrderChatScreen(
                                  bookingId: stop.orderId,
                                  peerName: stop.customerName,
                                  peerPhone: stop.customerPhone,
                                  isOrderActive: true,
                                ),
                              ),
                            );
                          },
                          icon: const Icon(
                            Icons.chat_bubble_outline_rounded,
                            size: 18,
                            color: AppColors.goBlueDark,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
