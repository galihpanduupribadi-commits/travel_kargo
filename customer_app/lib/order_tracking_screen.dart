import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher/url_launcher.dart';
import 'app_theme.dart';
import 'format_utils.dart';
import 'map_picker_screen.dart';

/// Layar Live GPS Tracking, 6 Milestone Status, ETA Adaptif (Truk/Macet/Bongkar),
/// OTP Pickup/Delivery, Share Link Tanpa Login, dan Kirim Notifikasi WhatsApp.
class OrderTrackingScreen extends StatefulWidget {
  final String orderId;
  final String initialStatus;
  final String routeTitle;
  final String pickupAddress;
  final String dropoffAddress;
  final String driverName;
  final String? driverPhone;
  final String vehicleType;
  final LatLng? pickupPoint;
  final LatLng? dropoffPoint;
  final bool isPublicGuestView;
  final String? guestDeliveryOtp;

  const OrderTrackingScreen({
    super.key,
    required this.orderId,
    required this.initialStatus,
    required this.routeTitle,
    required this.pickupAddress,
    required this.dropoffAddress,
    required this.driverName,
    this.driverPhone,
    this.vehicleType = 'mpv',
    this.pickupPoint,
    this.dropoffPoint,
    this.isPublicGuestView = false,
    this.guestDeliveryOtp,
  });

  /// Factory untuk membuka layar pelacakan publik dari URL `?track=...` TANPA LOGIN.
  factory OrderTrackingScreen.fromQueryParams(Map<String, String> q) {
    final id = q['track'] ?? 'ORDER';
    return OrderTrackingScreen(
      orderId: id,
      initialStatus: q['st'] ?? 'ongoing',
      routeTitle: q['rt'] ?? 'Pelacakan Pengiriman',
      pickupAddress: q['pk'] ?? 'Lokasi Muat',
      dropoffAddress: q['dp'] ?? 'Lokasi Tujuan',
      driverName: q['dr'] ?? 'Mitra Pengemudi',
      vehicleType: q['vt'] ?? 'flatbed_truck',
      pickupPoint: extractLatLngFromAddress(q['pl']),
      dropoffPoint: extractLatLngFromAddress(q['dl']),
      isPublicGuestView: true,
      guestDeliveryOtp: q['otp'],
    );
  }

  @override
  State<OrderTrackingScreen> createState() => _OrderTrackingScreenState();
}

class _OrderTrackingScreenState extends State<OrderTrackingScreen> {
  final _supabase = Supabase.instance.client;
  final _mapCtrl = MapController();

  late String _status;
  LatLng? _driverLivePoint;
  double? _driverSpeedKmh;
  DateTime? _lastLiveUpdate;
  double _trafficMultiplier = 1.0; // 1.0 lancar, 1.2 padat, 1.45 macet
  int? _customLoadingMin;
  Map<String, dynamic>? _liveEpod;

  RealtimeChannel? _broadcastChannel;
  RealtimeChannel? _dbChannel;

  String get _shortId => widget.orderId.length > 8
      ? widget.orderId.substring(0, 8).toUpperCase()
      : widget.orderId;

  @override
  void initState() {
    super.initState();
    _status = widget.initialStatus;
    _subscribeLiveTracking();
  }

  void _subscribeLiveTracking() {
    // 1. Live GPS & Status Broadcast dari Driver App (bekerja real-time bahkan untuk link publik tanpa login!)
    _broadcastChannel = _supabase
        .channel('order-live-track-${widget.orderId}')
        .onBroadcast(
          event: 'driver_location',
          callback: (payload) {
            final lat = (payload['lat'] as num?)?.toDouble();
            final lng = (payload['lng'] as num?)?.toDouble();
            final spd = (payload['speed_kmh'] as num?)?.toDouble();
            final nextSt = payload['status']?.toString();
            final tf = (payload['traffic_multiplier'] as num?)?.toDouble();
            final ld = (payload['loading_minutes'] as num?)?.toInt();

            if (!mounted) return;
            setState(() {
              if (lat != null && lng != null) {
                _driverLivePoint = LatLng(lat, lng);
                _lastLiveUpdate = DateTime.now();
              }
              if (spd != null) _driverSpeedKmh = spd;
              if (nextSt != null && nextSt.isNotEmpty) _status = nextSt;
              if (tf != null) _trafficMultiplier = tf;
              if (ld != null) _customLoadingMin = ld;
            });
          },
        )
        .onBroadcast(
          event: 'epod_update',
          callback: (payload) {
            if (!mounted) return;
            setState(() {
              _liveEpod = Map<String, dynamic>.from(payload);
            });
          },
        )
        .subscribe();

    // 2. Listener perubahan status langsung dari tabel orders (jika sudah login)
    if (!widget.isPublicGuestView) {
      _dbChannel = _supabase
          .channel('track-order-status-${widget.orderId}')
          .onPostgresChanges(
            event: PostgresChangeEvent.update,
            schema: 'public',
            table: 'orders',
            callback: (payload) {
              final rec = payload.newRecord;
              if (rec['id']?.toString() == widget.orderId && mounted) {
                final nextSt = rec['status']?.toString();
                if (nextSt != null && nextSt.isNotEmpty) {
                  setState(() => _status = nextSt);
                }
              }
            },
          )
          .subscribe();
    }
  }

  @override
  void dispose() {
    if (_broadcastChannel != null) {
      _supabase.removeChannel(_broadcastChannel!);
    }
    if (_dbChannel != null) {
      _supabase.removeChannel(_dbChannel!);
    }
    super.dispose();
  }

  double get _remainingDistanceKm {
    final target = widget.dropoffPoint ?? widget.pickupPoint;
    final from = _driverLivePoint ?? widget.pickupPoint;
    if (from == null || target == null) return 24.0;
    return estimateRoadDistanceKm(from, target);
  }

  AdjustedEtaResult get _eta => calculateAdjustedEta(
        distanceKm: _remainingDistanceKm,
        vehicleType: widget.vehicleType,
        trafficMultiplier: _trafficMultiplier,
        customLoadingMinutes: _customLoadingMin,
      );

  String _shareableLink() => buildPublicTrackingLink(
        orderId: widget.orderId,
        status: _status,
        route: widget.routeTitle,
        pickup: widget.pickupAddress,
        dropoff: widget.dropoffAddress,
        driverName: widget.driverName,
        etaLabel: formatEtaMinutes(_eta.totalMinutes),
        pickupPoint: widget.pickupPoint,
        dropoffPoint: widget.dropoffPoint,
      );

  Future<void> _copyTrackingLink() async {
    final link = _shareableLink();
    await Clipboard.setData(ClipboardData(text: link));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Link pelacakan (tanpa login) disalin! Bagikan ke penerima / PIC gudang.',
        ),
        backgroundColor: AppColors.goGreenDark,
      ),
    );
  }

  Future<void> _sendWhatsAppUpdate() async {
    final link = _shareableLink();
    final waUrl = buildWhatsAppStatusUrl(
      orderShortId: _shortId,
      statusLabel: orderStatusLabel(_status),
      route: widget.routeTitle,
      etaLabel: formatEtaMinutes(_eta.totalMinutes),
      trackingLink: link,
      deliveryOtp: widget.guestDeliveryOtp ?? generateDeliveryOtp(widget.orderId),
    );
    final uri = Uri.tryParse(waUrl);
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _showPassengerSosSheet() async {
    final pt = _driverLivePoint ?? widget.pickupPoint ?? kDefaultIndonesiaCenter;
    final mapsUrl =
        'https://www.google.com/maps/search/?api=1&query=${pt.latitude.toStringAsFixed(5)},${pt.longitude.toStringAsFixed(5)}';
    String reason = 'Darurat Keamanan / Pengemudi Mencurigakan';
    bool sending = false;

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 26),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Row(
                  children: [
                    Icon(Icons.emergency_rounded,
                        color: AppColors.danger, size: 26),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'PANIC BUTTON / SOS PENUMPANG',
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w900,
                          color: AppColors.danger,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Order #$_shortId (${widget.routeTitle}) • Sopir: ${widget.driverName}',
                  style: const TextStyle(
                    fontSize: 12.2,
                    color: AppColors.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: const [
                    'Darurat Keamanan / Pengemudi Mencurigakan',
                    'Kecelakaan Lalu Lintas',
                    'Darurat Medis / Penumpang Sakit',
                    'Kendaraan Berhenti di Lokasi Sepi',
                  ].map((r) {
                    return ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(r, style: const TextStyle(fontSize: 11.2)),
                      selected: reason == r,
                      onSelected: (_) => setModal(() => reason = r),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.danger,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: sending
                      ? null
                      : () async {
                          setModal(() => sending = true);
                          final sosId =
                              'SOS-P-${DateTime.now().millisecondsSinceEpoch.toString().substring(8)}';
                          final payload = {
                            'id': sosId,
                            'sender_role': 'passenger',
                            'order_id': widget.orderId,
                            'driver_name': widget.driverName,
                            'category': reason,
                            'lat': pt.latitude,
                            'lng': pt.longitude,
                            'maps_url': mapsUrl,
                            'created_at': DateTime.now().toIso8601String(),
                          };
                          try {
                            final ch = _supabase.channel('safety-sos-alerts');
                            final ready = Completer<void>();
                            ch.subscribe((status, [_]) {
                              if (status == RealtimeSubscribeStatus.subscribed &&
                                  !ready.isCompleted) {
                                ready.complete();
                              }
                            });
                            await ready.future.timeout(
                              const Duration(seconds: 2),
                              onTimeout: () {},
                            );
                            await ch.sendBroadcastMessage(
                              event: 'sos_alert',
                              payload: payload,
                            );
                            await _supabase.removeChannel(ch);
                          } catch (_) {}
                          try {
                            await _supabase.from('sos_alerts').insert(payload);
                          } catch (_) {}
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  'SINYAL SOS #$sosId TERKIRIM ke Pusat Keamanan beserta GPS real-time!',
                                ),
                                backgroundColor: AppColors.danger,
                              ),
                            );
                          }
                        },
                  icon: const Icon(Icons.campaign_rounded, size: 20),
                  label: Text(
                    sending
                        ? 'MENGIRIM SINYAL SOS...'
                        : 'AKTIFKAN SOS & KIRIM GPS KE PUSAT',
                    style: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF15803D),
                    side: const BorderSide(color: Color(0xFF22C55E)),
                  ),
                  onPressed: () {
                    final msg =
                        '*DARURAT SOS PENUMPANG*\nOrder: #$_shortId\nRute: ${widget.routeTitle}\nSopir: ${widget.driverName}\nKondisi: $reason\nLokasi GPS: $mapsUrl';
                    launchUrl(
                      Uri.parse(
                        'https://wa.me/6281200008899?text=${Uri.encodeComponent(msg)}',
                      ),
                      mode: LaunchMode.externalApplication,
                    );
                  },
                  icon: const Icon(Icons.chat_rounded, size: 18),
                  label: const Text('Bagikan Lokasi SOS via WhatsApp Darurat'),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => launchUrl(Uri.parse('tel:110')),
                        child: const Text('Polisi 110'),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => launchUrl(Uri.parse('tel:119')),
                        child: const Text('Medis 119'),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => launchUrl(Uri.parse('tel:115')),
                        child: const Text('SAR 115'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final milestoneIdx = orderMilestoneIndex(_status);
    final eta = _eta;
    final pickupOtp = generatePickupOtp(widget.orderId);
    final deliveryOtp =
        widget.guestDeliveryOtp ?? generateDeliveryOtp(widget.orderId);

    final mapPoints = <LatLng>[
      ?_driverLivePoint,
      if (widget.pickupPoint != null) widget.pickupPoint!,
      if (widget.dropoffPoint != null) widget.dropoffPoint!,
    ];
    final center = mapPoints.isNotEmpty
        ? mapPoints.first
        : kDefaultIndonesiaCenter;

    return Scaffold(
      backgroundColor: AppColors.surfaceBg,
      appBar: AppBar(
        backgroundColor: AppColors.darkInk,
        foregroundColor: Colors.white,
        surfaceTintColor: AppColors.darkInk,
        automaticallyImplyLeading: !widget.isPublicGuestView,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.isPublicGuestView
                  ? 'Pelacakan Publik #$_shortId'
                  : 'Lacak Live #$_shortId',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
            Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: _driverLivePoint != null
                        ? AppColors.goGreenGlow
                        : AppColors.goOrange,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  _driverLivePoint != null
                      ? 'GPS Live 30 dtk • ${(_driverSpeedKmh ?? eta.speedKmh).round()} km/jam'
                      : 'GPS Real-Time (Interval 30 detik)...',
                  style: const TextStyle(
                    color: AppColors.goGreenGlow,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton.icon(
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              backgroundColor: AppColors.danger,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: const Size(0, 34),
            ),
            onPressed: _showPassengerSosSheet,
            icon: const Icon(Icons.emergency_rounded, size: 16),
            label: const Text(
              'SOS',
              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 12),
            ),
          ),
          IconButton(
            tooltip: 'Salin Link Pelacakan (Tanpa Login)',
            onPressed: _copyTrackingLink,
            icon: const Icon(Icons.share_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          // ===== LIVE MAP =====
          SizedBox(
            height: MediaQuery.of(context).size.height * 0.34,
            child: Stack(
              children: [
                FlutterMap(
                  mapController: _mapCtrl,
                  options: MapOptions(
                    initialCenter: center,
                    initialZoom: 13.0,
                    initialCameraFit: mapPoints.length >= 2
                        ? CameraFit.bounds(
                            bounds: LatLngBounds.fromPoints(mapPoints),
                            padding: const EdgeInsets.all(42),
                          )
                        : null,
                  ),
                  children: [
                    TileLayer(
                      urlTemplate: kCartoVoyagerTiles,
                      userAgentPackageName: 'com.travelkargo.customer_app',
                    ),
                    if (mapPoints.length >= 2)
                      PolylineLayer(
                        polylines: [
                          Polyline(
                            points: mapPoints,
                            color: AppColors.goGreen,
                            strokeWidth: 4.5,
                          ),
                        ],
                      ),
                    MarkerLayer(
                      markers: [
                        if (widget.pickupPoint != null)
                          Marker(
                            point: widget.pickupPoint!,
                            width: 90,
                            height: 48,
                            child: _pinBadge('Muat', AppColors.goGreen),
                          ),
                        if (widget.dropoffPoint != null)
                          Marker(
                            point: widget.dropoffPoint!,
                            width: 90,
                            height: 48,
                            child: _pinBadge('Tujuan', AppColors.goOrange),
                          ),
                        if (_driverLivePoint != null)
                          Marker(
                            point: _driverLivePoint!,
                            width: 52,
                            height: 52,
                            child: Container(
                              decoration: BoxDecoration(
                                color: AppColors.goBlue.withValues(alpha: 0.24),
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
                                  Icons.local_shipping_rounded,
                                  color: Colors.white,
                                  size: 16,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
                Positioned(
                  left: 12,
                  bottom: 12,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.darkInk.withValues(alpha: 0.9),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      'ETA: ${formatEtaMinutes(eta.totalMinutes)} • ${formatDistanceKm(_remainingDistanceKm)}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // ===== DETAIL MILESTONE, OTP, ETA ADAPTIF & SHARE =====
          Expanded(
            child: AppViewport(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  // 0. Live Status Truk & e-POD (Foto Bukti Bongkar-Muat, Tanda Tangan & Geotag)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: _liveEpod != null
                            ? AppColors.goGreen
                            : AppColors.cardBorder,
                      ),
                      boxShadow: softCardShadow(),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              _liveEpod != null
                                  ? Icons.verified_rounded
                                  : Icons.fact_check_outlined,
                              color: _liveEpod != null
                                  ? AppColors.goGreen
                                  : AppColors.goBlueDark,
                              size: 20,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _liveEpod != null
                                    ? (_liveEpod!['stage_label'] ?? 'e-POD Diterima')
                                        .toString()
                                    : 'Live Status Truk & e-POD (Bongkar-Muat)',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13.5,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: (_liveEpod != null
                                        ? AppColors.goGreen
                                        : AppColors.goBlue)
                                    .withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                _liveEpod != null ? 'VERIFIED e-POD' : 'STANDBY',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: _liveEpod != null
                                      ? AppColors.goGreenDark
                                      : AppColors.goBlueDark,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        if (_liveEpod == null)
                          const Text(
                            'Foto bukti muat/bongkar, tanda tangan digital PIC, dan geotag GPS akan muncul live di sini begitu sopir mengirim e-POD.',
                            style: TextStyle(
                              fontSize: 11.8,
                              color: AppColors.textSecondary,
                            ),
                          )
                        else ...[
                          if ((_liveEpod!['photo_url'] ?? '')
                              .toString()
                              .isNotEmpty) ...[
                            ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: Image.network(
                                _liveEpod!['photo_url'].toString(),
                                height: 140,
                                width: double.infinity,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => const SizedBox.shrink(),
                              ),
                            ),
                            const SizedBox(height: 8),
                          ],
                          Text(
                            'Penerima / PIC: ${_liveEpod!['recipient_name'] ?? '-'} • Tanda Tangan Digital: ${_liveEpod!['signed'] == true ? 'Tercatat ✓' : 'Menunggu'}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 12.2,
                            ),
                          ),
                          Text(
                            'Geotag: ${_liveEpod!['geotag'] ?? '-'} • Foto: ${_liveEpod!['photo_name'] ?? 'epod.jpg'}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppColors.goBlueDark,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),

                  // 1. Kartu OTP Pickup & Delivery
                  Container(
                    padding: const EdgeInsets.all(15),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [AppColors.goGreenDeep, AppColors.goGreenDark],
                      ),
                      borderRadius: BorderRadius.circular(22),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          children: [
                            Icon(
                              Icons.verified_user_rounded,
                              color: AppColors.goGreenGlow,
                              size: 18,
                            ),
                            SizedBox(width: 6),
                            Text(
                              'Kode OTP Serah Terima (Anti-Fiktif)',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w800,
                                fontSize: 13.5,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            if (!widget.isPublicGuestView) ...[
                              Expanded(
                                child: _otpBox(
                                  'OTP PICKUP (MUAT)',
                                  pickupOtp,
                                  'Berikan saat sopir muat/jemput',
                                ),
                              ),
                              const SizedBox(width: 10),
                            ],
                            Expanded(
                              child: _otpBox(
                                'OTP DELIVERY (TERIMA)',
                                deliveryOtp,
                                'Berikan saat barang/penumpang tiba',
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 14),

                  // 2. 6-Milestone Progress Card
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
                              'Milestone Pengiriman',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 15,
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: orderStatusColor(_status)
                                    .withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                orderStatusLabel(_status),
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: orderStatusColor(_status),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        ...List.generate(kOrderMilestoneTitles.length, (i) {
                          final done = milestoneIdx >= i;
                          final isCurrent = milestoneIdx == i;
                          final isLast = i == kOrderMilestoneTitles.length - 1;
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Column(
                                children: [
                                  Container(
                                    width: 22,
                                    height: 22,
                                    decoration: BoxDecoration(
                                      color: done
                                          ? AppColors.goGreen
                                          : AppColors.inputFill,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: isCurrent
                                            ? AppColors.goGreenDeep
                                            : (done
                                                ? AppColors.goGreen
                                                : AppColors.cardBorder),
                                        width: isCurrent ? 2.5 : 1.2,
                                      ),
                                    ),
                                    child: Icon(
                                      done
                                          ? Icons.check_rounded
                                          : Icons.circle_outlined,
                                      size: 13,
                                      color: done
                                          ? Colors.white
                                          : AppColors.textSecondary,
                                    ),
                                  ),
                                  if (!isLast)
                                    Container(
                                      width: 2,
                                      height: 20,
                                      color: milestoneIdx > i
                                          ? AppColors.goGreen
                                          : AppColors.cardBorder,
                                    ),
                                ],
                              ),
                              const SizedBox(width: 10),
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Text(
                                  kOrderMilestoneTitles[i],
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: isCurrent
                                        ? FontWeight.w800
                                        : (done
                                            ? FontWeight.w700
                                            : FontWeight.w500),
                                    color: done
                                        ? AppColors.textPrimary
                                        : AppColors.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          );
                        }),
                      ],
                    ),
                  ),

                  const SizedBox(height: 14),

                  // 3. Estimasi ETA Adaptif (Truk Lambat / Macet / Bongkar Muat)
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
                          'Estimasi ETA Adaptif (Kondisi Jalan & Truk)',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 14.5,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Kecepatan: ${eta.vehicleSpeedNote} • Waktu jalan ${formatEtaMinutes(eta.travelMinutes)}'
                          '${eta.trafficDelayMinutes > 0 ? ' + macet ${eta.trafficDelayMinutes} mnt' : ''}'
                          ' + bongkar muat ${eta.loadingMinutes} mnt',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            ChoiceChip(
                              visualDensity: VisualDensity.compact,
                              label: const Text('Lancar'),
                              selected: _trafficMultiplier == 1.0,
                              onSelected: (_) =>
                                  setState(() => _trafficMultiplier = 1.0),
                            ),
                            ChoiceChip(
                              visualDensity: VisualDensity.compact,
                              label: const Text('Padat (+20%)'),
                              selected: _trafficMultiplier == 1.2,
                              onSelected: (_) =>
                                  setState(() => _trafficMultiplier = 1.2),
                            ),
                            ChoiceChip(
                              visualDensity: VisualDensity.compact,
                              label: const Text('Macet (+45%)'),
                              selected: _trafficMultiplier == 1.45,
                              onSelected: (_) =>
                                  setState(() => _trafficMultiplier = 1.45),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: const [
                            MapEntry(5, 'Bongkar 5 mnt'),
                            MapEntry(25, 'Bongkar 25 mnt'),
                            MapEntry(60, 'Bongkar 60 mnt'),
                          ].map((opt) {
                            return ChoiceChip(
                              visualDensity: VisualDensity.compact,
                              label: Text(
                                opt.value,
                                style: const TextStyle(fontSize: 11.5),
                              ),
                              selected: eta.loadingMinutes == opt.key,
                              onSelected: (_) =>
                                  setState(() => _customLoadingMin = opt.key),
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 14),

                  // 4. Share Link Tanpa Login & WhatsApp Otomatis
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _copyTrackingLink,
                          icon: const Icon(Icons.link_rounded, size: 18),
                          label: const Text('Salin Link PIC'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _sendWhatsAppUpdate,
                          icon: const Icon(Icons.send_rounded, size: 17),
                          label: const Text('Notif WhatsApp'),
                        ),
                      ),
                    ],
                  ),
                  if (_lastLiveUpdate != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      'Update GPS terakhir: ${_lastLiveUpdate!.hour.toString().padLeft(2, '0')}:${_lastLiveUpdate!.minute.toString().padLeft(2, '0')}:${_lastLiveUpdate!.second.toString().padLeft(2, '0')}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _pinBadge(String label, Color color) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        Icon(Icons.location_on_rounded, color: color, size: 26),
      ],
    );
  }

  Widget _otpBox(String label, String code, String hint) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.24)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: AppColors.goGreenGlow,
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            code,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 22,
              fontWeight: FontWeight.w900,
              letterSpacing: 4,
            ),
          ),
          Text(
            hint,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.78),
              fontSize: 10,
            ),
          ),
        ],
      ),
    );
  }
}
