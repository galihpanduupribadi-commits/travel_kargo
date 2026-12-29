import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher/url_launcher.dart';
import 'app_theme.dart';
import 'driver_safety_screen.dart';
import 'epod_capture_screen.dart';
import 'format_utils.dart';
import 'voice_alert_helper.dart';

const LatLng _kDefaultCenter = LatLng(-2.2136, 113.9108);
const String _kCartoTiles =
    'https://basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}@2x.png';

/// Layar Kontrol Live GPS Tracking, 6 Milestone Status, Verifikasi OTP Pickup & Delivery,
/// Penyesuaian ETA (Truk/Macet/Bongkar), Share Link PIC, dan Notifikasi WhatsApp Otomatis.
class DriverLiveTrackingScreen extends StatefulWidget {
  final Map<String, dynamic> order;

  const DriverLiveTrackingScreen({super.key, required this.order});

  @override
  State<DriverLiveTrackingScreen> createState() =>
      _DriverLiveTrackingScreenState();
}

class _DriverLiveTrackingScreenState extends State<DriverLiveTrackingScreen> {
  final _supabase = Supabase.instance.client;
  final _mapCtrl = MapController();

  late String _status;
  bool _broadcastingGps = false;
  bool _simulatingMovement = false;
  bool _updatingStatus = false;

  LatLng? _currentPos;
  double _trafficMultiplier = 1.0;
  int? _customLoadingMin;
  double _simProgress = 0.0;

  Timer? _gpsTimer;
  Timer? _simTimer;
  RealtimeChannel? _channel;

  String get _orderId => (widget.order['id'] ?? '').toString();
  String get _shortId =>
      _orderId.length > 8 ? _orderId.substring(0, 8).toUpperCase() : _orderId;
  String get _customerName =>
      (widget.order['customer_name'] ?? 'Pelanggan').toString();
  String? get _customerPhone => widget.order['customer_phone']?.toString();
  String get _vehicleType =>
      (widget.order['vehicle_type'] ?? 'mpv').toString();
  String get _pickupAddr => cleanAddress(widget.order['pickup_address']);
  String get _dropoffAddr => cleanAddress(widget.order['dropoff_address']);
  String get _routeTitle {
    final o = widget.order['origin_city'];
    final d = widget.order['dest_city'];
    if (o != null && d != null) return '$o → $d';
    return '$_pickupAddr → $_dropoffAddr';
  }

  LatLng? get _pickupPoint =>
      extractLatLngFromAddress(widget.order['pickup_address']);
  LatLng? get _dropoffPoint =>
      extractLatLngFromAddress(widget.order['dropoff_address']);

  @override
  void initState() {
    super.initState();
    _status = (widget.order['status'] ?? 'pending').toString().toLowerCase();
    _currentPos = _pickupPoint ?? _kDefaultCenter;
    _channel = _supabase
        .channel('order-live-track-$_orderId')
        .subscribe();
  }

  @override
  void dispose() {
    _gpsTimer?.cancel();
    _simTimer?.cancel();
    if (_channel != null) {
      _supabase.removeChannel(_channel!);
    }
    super.dispose();
  }

  double get _remainingKm {
    final target = _dropoffPoint ?? _pickupPoint;
    final from = _currentPos ?? _pickupPoint;
    if (from == null || target == null) return 24.0;
    return estimateRoadDistanceKm(from, target);
  }

  AdjustedEtaResult get _eta => calculateAdjustedEta(
        distanceKm: _remainingKm,
        vehicleType: _vehicleType,
        trafficMultiplier: _trafficMultiplier,
        customLoadingMinutes: _customLoadingMin,
      );

  Future<void> _broadcastPosition(LatLng pt, {double? speedKmh}) async {
    DriverSafetyState.instance.recordGpsPing(
      pt,
      speedKmh: speedKmh ?? _eta.speedKmh,
      contextLabel: 'Order #$_shortId',
    );
    try {
      await _channel?.sendBroadcastMessage(
        event: 'driver_location',
        payload: {
          'lat': pt.latitude,
          'lng': pt.longitude,
          'speed_kmh': speedKmh ?? _eta.speedKmh,
          'status': _status,
          'traffic_multiplier': _trafficMultiplier,
          'loading_minutes': _eta.loadingMinutes,
          'updated_at': DateTime.now().toIso8601String(),
        },
      );
    } catch (_) {}
  }

  Future<void> _toggleLiveGps(bool enable) async {
    _gpsTimer?.cancel();
    if (!enable) {
      setState(() => _broadcastingGps = false);
      return;
    }
    setState(() {
      _broadcastingGps = true;
      _simulatingMovement = false;
    });
    _simTimer?.cancel();

    Future<void> pushOnce() async {
      try {
        final enabled = await Geolocator.isLocationServiceEnabled();
        if (!enabled) return;
        var perm = await Geolocator.checkPermission();
        if (perm == LocationPermission.denied) {
          perm = await Geolocator.requestPermission();
        }
        if (perm == LocationPermission.denied ||
            perm == LocationPermission.deniedForever) {
          return;
        }
        final pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
          ),
        );
        final pt = LatLng(pos.latitude, pos.longitude);
        if (!mounted) return;
        setState(() => _currentPos = pt);
        _mapCtrl.move(pt, _mapCtrl.camera.zoom);
        await _broadcastPosition(
          pt,
          speedKmh: pos.speed > 0 ? pos.speed * 3.6 : _eta.speedKmh,
        );
      } catch (_) {}
    }

    await pushOnce();
    _gpsTimer = Timer.periodic(const Duration(seconds: 30), (_) => pushOnce());
  }

  void _toggleSimulation(bool enable) {
    _simTimer?.cancel();
    if (!enable) {
      setState(() => _simulatingMovement = false);
      return;
    }
    _gpsTimer?.cancel();
    setState(() {
      _broadcastingGps = false;
      _simulatingMovement = true;
    });

    final start = _pickupPoint ?? const LatLng(-2.2136, 113.9108);
    final end = _dropoffPoint ?? const LatLng(-2.2650, 113.9720);

    _simTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (!mounted) return;
      setState(() {
        _simProgress += 0.08;
        if (_simProgress > 1.0) _simProgress = 0.0;
        final lat = start.latitude + (end.latitude - start.latitude) * _simProgress;
        final lng = start.longitude + (end.longitude - start.longitude) * _simProgress;
        _currentPos = LatLng(lat, lng);
      });
      if (_currentPos != null) {
        _broadcastPosition(_currentPos!, speedKmh: _eta.speedKmh);
      }
    });
  }

  Future<bool> _verifyOtpDialog({
    required String title,
    required String subtitle,
    required String expectedOtp,
    bool requireCashCheck = false,
  }) async {
    final otpCtrl = TextEditingController();
    bool cashChecked = !requireCashCheck;
    String? errText;

    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return AlertDialog(
            title: Text(title),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  subtitle,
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
                    labelText: 'Masukkan 4 Digit OTP',
                    errorText: errText,
                  ),
                ),
                if (requireCashCheck) ...[
                  const SizedBox(height: 6),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: cashChecked,
                    onChanged: (v) =>
                        setDialogState(() => cashChecked = v ?? false),
                    title: Text(
                      'Pembayaran tunai ${formatRupiah(widget.order['total_price'])} sudah diterima & muatan diserahkan.',
                      style: const TextStyle(fontSize: 12.5),
                    ),
                  ),
                ],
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
                      () => errText = 'Kode OTP tidak cocok! Minta 4 digit kode dari pelanggan/PIC.',
                    );
                    return;
                  }
                  if (!cashChecked) {
                    setDialogState(
                      () => errText = 'Centang konfirmasi pembayaran tunai terlebih dahulu.',
                    );
                    return;
                  }
                  Navigator.pop(ctx, true);
                },
                child: const Text('Verifikasi & Lanjut'),
              ),
            ],
          );
        },
      ),
    );
    return ok == true;
  }

  Future<void> _advanceToStatus(String nextStatus) async {
    if (_updatingStatus) return;

    // Wajib OTP Pickup sebelum bongkar/muat & wajib OTP Delivery sebelum selesai
    if (nextStatus == 'loading') {
      final verified = await _verifyOtpDialog(
        title: 'Verifikasi OTP Pickup (Muat)',
        subtitle:
            'Minta 4 digit Kode OTP Pickup dari $_customerName di Customer App sebelum memulai muat barang / naik penumpang.',
        expectedOtp: generatePickupOtp(_orderId),
      );
      if (!verified) return;
    } else if (nextStatus == 'completed') {
      final verified = await _verifyOtpDialog(
        title: 'Verifikasi OTP Delivery (Selesai)',
        subtitle:
            'Minta 4 digit Kode OTP Delivery dari penerima / PIC gudang (tampil di Customer App & link pelacakan) untuk menyelesaikan order.',
        expectedOtp: generateDeliveryOtp(_orderId),
        requireCashCheck: true,
      );
      if (!verified) return;
    }

    setState(() => _updatingStatus = true);
    try {
      final updated = await _supabase
          .from('orders')
          .update({'status': nextStatus})
          .eq('id', _orderId)
          .select('id, status');
      if ((updated as List).isEmpty) {
        throw 'Status tidak berubah di database (cek RLS policy tabel orders).';
      }

      if (nextStatus == 'completed') {
        final tripId = (widget.order['trip_id'] ?? '').toString();
        final uid = _supabase.auth.currentUser?.id;
        if (tripId.isNotEmpty && uid != null) {
          try {
            final rows = await _supabase
                .from('orders')
                .select('id, status')
                .eq('trip_id', tripId);
            final hasActive = (rows as List<dynamic>).any((e) {
              final s =
                  ((e as Map)['status'] ?? '').toString().trim().toLowerCase();
              return s != 'completed' &&
                  s != 'finished' &&
                  s != 'cancelled' &&
                  s != 'canceled';
            });
            if (!hasActive) {
              await _supabase
                  .from('trips')
                  .update({'status': 'completed'})
                  .eq('id', tripId)
                  .eq('driver_id', uid);
            }
          } catch (_) {}
        }
      }

      if (!mounted) return;
      setState(() => _status = nextStatus);
      if (_currentPos != null) {
        await _broadcastPosition(_currentPos!);
      }
      DriverSafetyState.instance.addAuditLog(
        event: 'MILESTONE_UPDATE',
        orderId: _orderId,
        note: 'Order #$_shortId diperbarui ke status: ${orderStatusLabel(nextStatus)}',
        point: _currentPos,
      );
      VoiceAlertHelper.instance.speakIndonesian(
        'Status pesanan diperbarui menjadi ${orderStatusLabel(nextStatus)}.',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Milestone diperbarui: ${orderStatusLabel(nextStatus)}',
          ),
          backgroundColor: AppColors.goGreenDark,
          action: SnackBarAction(
            label: 'Kirim WA',
            textColor: AppColors.goGreenGlow,
            onPressed: _sendWhatsAppNotification,
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal memperbarui milestone: $e'),
          backgroundColor: AppColors.danger,
          duration: const Duration(seconds: 6),
        ),
      );
    } finally {
      if (mounted) setState(() => _updatingStatus = false);
    }
  }

  String _trackingLink() {
    final driverName =
        (_supabase.auth.currentUser?.userMetadata?['full_name'] ??
                'Mitra Sopir')
            .toString();
    return buildPublicTrackingLink(
      orderId: _orderId,
      status: _status,
      route: _routeTitle,
      pickup: _pickupAddr,
      dropoff: _dropoffAddr,
      driverName: driverName,
      etaLabel: formatEtaMinutes(_eta.totalMinutes),
      pickupPoint: _pickupPoint,
      dropoffPoint: _dropoffPoint,
    );
  }

  Future<void> _copyShareLink() async {
    await Clipboard.setData(ClipboardData(text: _trackingLink()));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Link pelacakan publik (tanpa login) disalin!'),
        backgroundColor: AppColors.goGreenDark,
      ),
    );
  }

  Future<void> _shareLiveLocationToFamily() async {
    final link = _trackingLink();
    final msg =
        '*Pantau Keamanan Perjalanan Saya (Live GPS)*\n'
        'Rute: $_routeTitle\n'
        'Status: ${orderStatusLabel(_status)}\n'
        'Estimasi Tiba: ${formatEtaMinutes(_eta.totalMinutes)}\n'
        'Link Live Lokasi Real-Time:\n$link';
    VoiceAlertHelper.instance.speakIndonesian(
      'Membagikan lokasi langsung ke keluarga atau pengirim.',
    );
    final uri = Uri.parse('https://wa.me/?text=${Uri.encodeComponent(msg)}');
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _sendWhatsAppNotification() async {
    final waUrl = buildWhatsAppStatusUrl(
      phone: _customerPhone,
      orderShortId: _shortId,
      statusLabel: orderStatusLabel(_status),
      route: _routeTitle,
      etaLabel: formatEtaMinutes(_eta.totalMinutes),
      trackingLink: _trackingLink(),
      deliveryOtp: generateDeliveryOtp(_orderId),
    );
    final uri = Uri.tryParse(waUrl);
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  (String nextStatus, String label, IconData icon)? _nextMilestoneAction() {
    switch (_status) {
      case 'pending':
      case 'waiting':
      case 'menunggu':
        return ('confirmed', 'Terima & Menuju Lokasi', Icons.directions_car_rounded);
      case 'confirmed':
        return ('loading', 'Mulai Bongkar Muat (OTP Pickup)', Icons.inventory_rounded);
      case 'loading':
        return ('ongoing', 'Berangkat / Dalam Perjalanan', Icons.local_shipping_rounded);
      case 'ongoing':
      case 'in_progress':
        return ('arrived', 'Tandai Tiba di Tujuan', Icons.flag_circle_rounded);
      case 'arrived':
        return ('completed', 'Selesaikan & Serah Terima (OTP Delivery)', Icons.done_all_rounded);
      default:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final stepIdx = orderMilestoneIndex(_status);
    final nextAct = _nextMilestoneAction();
    final eta = _eta;
    final pts = <LatLng>[
      ?_currentPos,
      ?_pickupPoint,
      ?_dropoffPoint,
    ];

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
              'Kontrol Live #$_shortId',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
            Text(
              '$_customerName • ${orderStatusLabel(_status)}',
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
            tooltip: VoiceAlertHelper.instance.enabled
                ? 'Notifikasi Suara ID: AKTIF (Ketuk untuk tes/matikan)'
                : 'Aktifkan Notifikasi Suara Bahasa Indonesia',
            onPressed: () {
              setState(() {
                VoiceAlertHelper.instance.enabled =
                    !VoiceAlertHelper.instance.enabled;
              });
              if (VoiceAlertHelper.instance.enabled) {
                VoiceAlertHelper.instance.speakIndonesian(
                  'Notifikasi suara bahasa Indonesia aktif. Hati-hati di jalan.',
                );
              }
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    VoiceAlertHelper.instance.enabled
                        ? 'Notifikasi Suara Bahasa Indonesia AKTIF'
                        : 'Notifikasi Suara dimatikan',
                  ),
                ),
              );
            },
            icon: Icon(
              VoiceAlertHelper.instance.enabled
                  ? Icons.volume_up_rounded
                  : Icons.volume_off_rounded,
              color: VoiceAlertHelper.instance.enabled
                  ? AppColors.goGreenGlow
                  : Colors.white54,
            ),
          ),
          IconButton(
            tooltip: 'Share Lokasi Real-Time ke Keluarga / Pengirim',
            onPressed: _shareLiveLocationToFamily,
            icon: const Icon(Icons.family_restroom_rounded),
          ),
          TextButton.icon(
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              backgroundColor: AppColors.danger,
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              minimumSize: const Size(0, 32),
            ),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => DriverSafetyScreen(
                    initialTab: 0,
                    vehicles: const [],
                    isGps30sActive: _broadcastingGps,
                  ),
                ),
              );
            },
            icon: const Icon(Icons.emergency_rounded, size: 15),
            label: const Text(
              'SOS',
              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 11.5),
            ),
          ),
          IconButton(
            tooltip: 'Navigasi Waze',
            onPressed: () async {
              final pt = _dropoffPoint ?? _pickupPoint;
              final uri = pt != null
                  ? Uri.parse(
                      'https://waze.com/ul?ll=${pt.latitude},${pt.longitude}&navigate=yes',
                    )
                  : Uri.parse(
                      'https://waze.com/ul?q=${Uri.encodeComponent(_dropoffAddr)}&navigate=yes',
                    );
              await launchUrl(uri, mode: LaunchMode.externalApplication);
            },
            icon: const Icon(Icons.navigation_rounded),
          ),
          IconButton(
            tooltip: 'Foto Bongkar-Muat & e-POD Tanda Tangan',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => EpodCaptureScreen(
                    order: widget.order,
                    stage: _status == 'loading' ? 'loading' : 'delivery',
                  ),
                ),
              );
            },
            icon: const Icon(Icons.draw_rounded),
          ),
          IconButton(
            tooltip: 'Salin Link Track (Tanpa Login)',
            onPressed: _copyShareLink,
            icon: const Icon(Icons.share_rounded),
          ),
          IconButton(
            tooltip: 'Notifikasi WhatsApp',
            onPressed: _sendWhatsAppNotification,
            icon: const Icon(Icons.send_rounded),
          ),
        ],
      ),
      bottomNavigationBar: nextAct == null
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
                    onPressed: _updatingStatus
                        ? null
                        : () => _advanceToStatus(nextAct.$1),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 15),
                    ),
                    icon: _updatingStatus
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Icon(nextAct.$3, size: 20),
                    label: Text(
                      nextAct.$2,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ),
            ),
      body: Column(
        children: [
          SizedBox(
            height: MediaQuery.of(context).size.height * 0.30,
            child: FlutterMap(
              mapController: _mapCtrl,
              options: MapOptions(
                initialCenter: _currentPos ?? _kDefaultCenter,
                initialZoom: 13.0,
              ),
              children: [
                TileLayer(
                  urlTemplate: _kCartoTiles,
                  userAgentPackageName: 'com.travelkargo.driver_app',
                ),
                if (pts.length >= 2)
                  PolylineLayer(
                    polylines: [
                      Polyline(
                        points: pts,
                        color: AppColors.goGreen,
                        strokeWidth: 4.5,
                      ),
                    ],
                  ),
                MarkerLayer(
                  markers: [
                    if (_currentPos != null)
                      Marker(
                        point: _currentPos!,
                        width: 44,
                        height: 44,
                        child: Container(
                          decoration: BoxDecoration(
                            color: AppColors.goBlue,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 2.5),
                          ),
                          child: const Icon(
                            Icons.local_shipping_rounded,
                            color: Colors.white,
                            size: 20,
                          ),
                        ),
                      ),
                    if (_pickupPoint != null)
                      Marker(
                        point: _pickupPoint!,
                        width: 34,
                        height: 34,
                        child: const Icon(
                          Icons.location_on_rounded,
                          color: AppColors.goGreen,
                          size: 32,
                        ),
                      ),
                    if (_dropoffPoint != null)
                      Marker(
                        point: _dropoffPoint!,
                        width: 34,
                        height: 34,
                        child: const Icon(
                          Icons.location_on_rounded,
                          color: AppColors.goOrange,
                          size: 32,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),

          Expanded(
            child: AppViewport(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  // Live GPS Broadcast & Simulasi Card
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: AppColors.cardBorder),
                      boxShadow: softCardShadow(),
                    ),
                    child: Column(
                      children: [
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          activeThumbColor: AppColors.goGreen,
                          title: const Text(
                            'Siarkan Live GPS ke Pelanggan',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 13.5,
                            ),
                          ),
                          subtitle: const Text(
                            'Posisi kendaraan & ETA realtime tampil di peta pelanggan & link PIC',
                            style: TextStyle(fontSize: 11.5),
                          ),
                          value: _broadcastingGps,
                          onChanged: _toggleLiveGps,
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          activeThumbColor: AppColors.goBlue,
                          title: const Text(
                            'Simulasi Gerak Armada (Testing)',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                          value: _simulatingMovement,
                          onChanged: _toggleSimulation,
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 12),

                  // 6 Milestone Progress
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
                          'Progres 6 Milestone',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 14.5,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: List.generate(
                            kOrderMilestoneTitles.length,
                            (i) {
                              final done = stepIdx >= i;
                              return Chip(
                                visualDensity: VisualDensity.compact,
                                backgroundColor: done
                                    ? AppColors.goGreenSoft
                                    : AppColors.inputFill,
                                avatar: Icon(
                                  done
                                      ? Icons.check_circle_rounded
                                      : Icons.radio_button_unchecked,
                                  size: 15,
                                  color: done
                                      ? AppColors.goGreen
                                      : AppColors.textSecondary,
                                ),
                                label: Text(
                                  kOrderMilestoneTitles[i],
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: done
                                        ? FontWeight.w800
                                        : FontWeight.w600,
                                    color: done
                                        ? AppColors.goGreenDark
                                        : AppColors.textSecondary,
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 12),

                  // Penyesuaian ETA (Truk / Macet / Bongkar Muat)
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
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Penyesuaian ETA (Macet & Bongkar)',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13.5,
                              ),
                            ),
                            Text(
                              formatEtaMinutes(eta.totalMinutes),
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                color: AppColors.goGreenDark,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${eta.vehicleSpeedNote} • Sisa ${formatDistanceKm(_remainingKm)} • Bongkar +${eta.loadingMinutes} mnt',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          children: [
                            ChoiceChip(
                              visualDensity: VisualDensity.compact,
                              label: const Text('Lancar'),
                              selected: _trafficMultiplier == 1.0,
                              onSelected: (_) {
                                setState(() => _trafficMultiplier = 1.0);
                                if (_currentPos != null) {
                                  _broadcastPosition(_currentPos!);
                                }
                              },
                            ),
                            ChoiceChip(
                              visualDensity: VisualDensity.compact,
                              label: const Text('Padat (+20%)'),
                              selected: _trafficMultiplier == 1.2,
                              onSelected: (_) {
                                setState(() => _trafficMultiplier = 1.2);
                                if (_currentPos != null) {
                                  _broadcastPosition(_currentPos!);
                                }
                              },
                            ),
                            ChoiceChip(
                              visualDensity: VisualDensity.compact,
                              label: const Text('Macet (+45%)'),
                              selected: _trafficMultiplier == 1.45,
                              onSelected: (_) {
                                setState(() => _trafficMultiplier = 1.45);
                                if (_currentPos != null) {
                                  _broadcastPosition(_currentPos!);
                                }
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 12),

                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _copyShareLink,
                          icon: const Icon(Icons.link_rounded, size: 18),
                          label: const Text('Salin Link PIC'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: _sendWhatsAppNotification,
                          icon: const Icon(Icons.send_rounded, size: 17),
                          label: const Text('Kirim WA Otomatis'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
