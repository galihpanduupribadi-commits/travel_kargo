import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher/url_launcher.dart';
import 'app_theme.dart';
import 'format_utils.dart';

/// Default center (Palangka Raya / Kalimantan Tengah, Indonesia) jika GPS belum aktif.
const LatLng kDefaultIndonesiaCenter = LatLng(-2.2136, 113.9108);

const String kCartoVoyagerTiles =
    'https://basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}@2x.png';

/// Pemilih titik peta interaktif ala Gojek (geser peta / ketuk untuk memindahkan pin).
class MapPickerScreen extends StatefulWidget {
  final String title;
  final bool isDropoff;
  final LatLng? initialPoint;

  const MapPickerScreen({
    super.key,
    required this.title,
    this.isDropoff = false,
    this.initialPoint,
  });

  @override
  State<MapPickerScreen> createState() => _MapPickerScreenState();
}

class _MapPickerScreenState extends State<MapPickerScreen> {
  final MapController _mapCtrl = MapController();
  late LatLng _selectedPoint;
  bool _locating = false;

  @override
  void initState() {
    super.initState();
    _selectedPoint = widget.initialPoint ?? kDefaultIndonesiaCenter;
    if (widget.initialPoint == null) {
      _tryLocateSilently();
    }
  }

  Future<void> _tryLocateSilently() async {
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) return;
      final perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
        ),
      );
      if (!mounted) return;
      final pt = LatLng(pos.latitude, pos.longitude);
      setState(() => _selectedPoint = pt);
      _mapCtrl.move(pt, 15.5);
    } catch (_) {}
  }

  Future<void> _locateMe() async {
    setState(() => _locating = true);
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) throw 'Layanan lokasi (GPS) belum aktif.';
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        throw 'Izin lokasi ditolak. Anda tetap bisa geser/ketuk peta secara manual.';
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      );
      if (!mounted) return;
      final pt = LatLng(pos.latitude, pos.longitude);
      setState(() => _selectedPoint = pt);
      _mapCtrl.move(pt, 16);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('$e'),
          backgroundColor: AppColors.danger,
        ),
      );
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pinColor = widget.isDropoff ? AppColors.goOrange : AppColors.goGreen;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          IconButton(
            tooltip: 'Lokasi GPS Saya',
            onPressed: _locating ? null : _locateMe,
            icon: _locating
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.my_location_rounded),
          ),
        ],
      ),
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapCtrl,
            options: MapOptions(
              initialCenter: _selectedPoint,
              initialZoom: 14.5,
              onTap: (_, point) {
                setState(() => _selectedPoint = point);
                _mapCtrl.move(point, _mapCtrl.camera.zoom);
              },
              onPositionChanged: (camera, hasGesture) {
                if (hasGesture) {
                  setState(() => _selectedPoint = camera.center);
                }
              },
            ),
            children: [
              TileLayer(
                urlTemplate: kCartoVoyagerTiles,
                userAgentPackageName: 'com.travelkargo.customer_app',
              ),
              CircleLayer(
                circles: [
                  CircleMarker(
                    point: _selectedPoint,
                    radius: 18,
                    color: pinColor.withValues(alpha: 0.16),
                    borderColor: pinColor.withValues(alpha: 0.5),
                    borderStrokeWidth: 1.5,
                  ),
                ],
              ),
            ],
          ),

          // Center Gojek-Style Pin Overlay
          IgnorePointer(
            child: Center(
              child: Transform.translate(
                offset: const Offset(0, -18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.darkInk,
                        borderRadius: BorderRadius.circular(999),
                        boxShadow: softCardShadow(),
                      ),
                      child: Text(
                        widget.isDropoff ? 'Titik Tujuan' : 'Titik Jemput',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Icon(
                      Icons.location_on_rounded,
                      size: 44,
                      color: pinColor,
                    ),
                  ],
                ),
              ),
            ),
          ),

          // Floating GPS Button
          Positioned(
            right: 16,
            bottom: 180,
            child: FloatingActionButton.small(
              heroTag: 'gps_fab',
              backgroundColor: Colors.white,
              foregroundColor: pinColor,
              onPressed: _locating ? null : _locateMe,
              child: const Icon(Icons.gps_fixed_rounded),
            ),
          ),

          // Bottom Confirmation Card
          Positioned(
            left: 16,
            right: 16,
            bottom: 16,
            child: SafeArea(
              top: false,
              child: AppViewport(
                shrinkHeight: true,
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: AppColors.cardBorder),
                    boxShadow: softCardShadow(),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(9),
                            decoration: BoxDecoration(
                              color: pinColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(
                              widget.isDropoff
                                  ? Icons.flag_rounded
                                  : Icons.my_location_rounded,
                              color: pinColor,
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.isDropoff
                                      ? 'Koordinat Tujuan / Bongkar'
                                      : 'Koordinat Penjemputan / Muat',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13.5,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${_selectedPoint.latitude.toStringAsFixed(6)}, '
                                  '${_selectedPoint.longitude.toStringAsFixed(6)}',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppColors.textSecondary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Geser atau ketuk peta untuk menaruh pin persis di lokasi Anda agar sopir bisa mengoptimalkan rute penjemputan.',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: pinColor,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                        ),
                        onPressed: () => Navigator.pop(context, _selectedPoint),
                        icon: const Icon(Icons.check_circle_rounded, size: 19),
                        label: Text(
                          widget.isDropoff
                              ? 'Gunakan Titik Tujuan Ini'
                              : 'Gunakan Titik Jemput Ini',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Layar pratinjau peta rute penjemputan & pengantaran di Customer App.
class OrderRouteMapScreen extends StatelessWidget {
  final String orderShortId;
  final String pickupAddress;
  final String dropoffAddress;
  final LatLng? pickupPoint;
  final LatLng? dropoffPoint;
  final String driverName;

  const OrderRouteMapScreen({
    super.key,
    required this.orderShortId,
    required this.pickupAddress,
    required this.dropoffAddress,
    required this.pickupPoint,
    required this.dropoffPoint,
    required this.driverName,
  });

  Future<void> _openExternalDirections() async {
    String url;
    if (pickupPoint != null && dropoffPoint != null) {
      url =
          'https://www.google.com/maps/dir/?api=1&origin=${pickupPoint!.latitude},${pickupPoint!.longitude}&destination=${dropoffPoint!.latitude},${dropoffPoint!.longitude}&travelmode=driving';
    } else if (pickupPoint != null) {
      url =
          'https://www.google.com/maps/search/?api=1&query=${pickupPoint!.latitude},${pickupPoint!.longitude}';
    } else {
      url = buildGoogleMapsUrl(pickupAddress);
    }
    final uri = Uri.tryParse(url);
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final points = <LatLng>[
      ?pickupPoint,
      ?dropoffPoint,
    ];
    final center = points.isEmpty
        ? kDefaultIndonesiaCenter
        : (points.length == 2
            ? LatLng(
                (points[0].latitude + points[1].latitude) / 2,
                (points[0].longitude + points[1].longitude) / 2,
              )
            : points.first);
    final distKm = (pickupPoint != null && dropoffPoint != null)
        ? estimateRoadDistanceKm(pickupPoint!, dropoffPoint!)
        : null;
    final etaMin = distKm != null
        ? ((distKm / (distKm > 15 ? 52.0 : 32.0)) * 60).round()
        : null;

    return Scaffold(
      appBar: AppBar(
        title: Text('Peta Rute #$orderShortId'),
      ),
      body: Stack(
        children: [
          FlutterMap(
            options: MapOptions(
              initialCenter: center,
              initialZoom: points.length == 2 ? 12.0 : 15.0,
              initialCameraFit: points.length == 2
                  ? CameraFit.bounds(
                      bounds: LatLngBounds.fromPoints(points),
                      padding: const EdgeInsets.fromLTRB(50, 70, 50, 230),
                    )
                  : null,
            ),
            children: [
              TileLayer(
                urlTemplate: kCartoVoyagerTiles,
                userAgentPackageName: 'com.travelkargo.customer_app',
              ),
              if (points.length == 2)
                PolylineLayer(
                  polylines: [
                    Polyline(
                      points: points,
                      color: AppColors.goGreen,
                      strokeWidth: 4.5,
                    ),
                  ],
                ),
              MarkerLayer(
                markers: [
                  if (pickupPoint != null)
                    Marker(
                      point: pickupPoint!,
                      width: 110,
                      height: 54,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.goGreen,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: const Text(
                              'Jemput',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          const Icon(
                            Icons.location_on_rounded,
                            color: AppColors.goGreen,
                            size: 30,
                          ),
                        ],
                      ),
                    ),
                  if (dropoffPoint != null)
                    Marker(
                      point: dropoffPoint!,
                      width: 110,
                      height: 54,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.goOrange,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: const Text(
                              'Tujuan',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          const Icon(
                            Icons.location_on_rounded,
                            color: AppColors.goOrange,
                            size: 30,
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: 16,
            child: SafeArea(
              top: false,
              child: AppViewport(
                shrinkHeight: true,
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: AppColors.cardBorder),
                    boxShadow: softCardShadow(),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Sopir: $driverName',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 14.5,
                              ),
                            ),
                          ),
                          if (distKm != null && etaMin != null)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.goGreenSoft,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                '${formatDistanceKm(distKm)} • ${formatEtaMinutes(etaMin)}',
                                style: const TextStyle(
                                  color: AppColors.goGreenDark,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 11.5,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          const Icon(
                            Icons.circle,
                            size: 10,
                            color: AppColors.goGreen,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              pickupAddress,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          const Icon(
                            Icons.circle,
                            size: 10,
                            color: AppColors.goOrange,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              dropoffAddress,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _openExternalDirections,
                        icon: const Icon(Icons.directions_rounded, size: 19),
                        label: const Text('Buka Arah di Google Maps'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
