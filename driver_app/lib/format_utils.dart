import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

String formatRupiah(dynamic value) {
  final numVal = value is num ? value : num.tryParse(value?.toString() ?? '');
  if (numVal == null) return 'Rp -';
  final intStr = numVal.round().toString();
  final isNeg = intStr.startsWith('-');
  final digits = isNeg ? intStr.substring(1) : intStr;
  final buf = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    final posFromEnd = digits.length - i;
    buf.write(digits[i]);
    if (posFromEnd > 1 && posFromEnd % 3 == 1) buf.write('.');
  }
  return isNeg ? '-Rp ${buf.toString()}' : 'Rp ${buf.toString()}';
}

String formatDepartureTime(dynamic isoString) {
  final dt = DateTime.tryParse(isoString?.toString() ?? '')?.toLocal();
  if (dt == null) return '-';
  final dd = dt.day.toString().padLeft(2, '0');
  final mo = dt.month.toString().padLeft(2, '0');
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  return '$dd/$mo/${dt.year} • $hh:$mm';
}

String serviceTypeLabel(dynamic serviceType) {
  switch (serviceType?.toString()) {
    case 'charter':
      return 'Charter Mobil';
    case 'parcel':
      return 'Titip Paket';
    case 'full_cargo':
      return 'Truk / Pikap Penuh';
    case 'seat':
    default:
      return 'Kursi Travel';
  }
}

String orderStatusLabel(String status) {
  switch (status.trim().toLowerCase()) {
    case 'pending':
    case 'waiting':
    case 'menunggu':
      return 'Booking Dibuat';
    case 'confirmed':
      return 'Driver Menuju Lokasi';
    case 'loading':
      return 'Proses Bongkar Muat';
    case 'ongoing':
    case 'in_progress':
      return 'Dalam Perjalanan';
    case 'arrived':
      return 'Tiba di Tujuan';
    case 'completed':
    case 'finished':
    case 'done':
    case 'selesai':
      return 'Selesai';
    case 'cancelled':
    case 'canceled':
    case 'dibatalkan':
      return 'Dibatalkan';
    default:
      return status;
  }
}

Color orderStatusColor(String status) {
  switch (status.trim().toLowerCase()) {
    case 'pending':
    case 'waiting':
    case 'menunggu':
      return const Color(0xFFF97316);
    case 'confirmed':
      return const Color(0xFF00AED6);
    case 'loading':
      return const Color(0xFF6D28D9);
    case 'ongoing':
    case 'in_progress':
      return const Color(0xFF0284C7);
    case 'arrived':
      return const Color(0xFF0D9488);
    case 'completed':
    case 'finished':
    case 'done':
    case 'selesai':
      return const Color(0xFF00AA13);
    case 'cancelled':
    case 'canceled':
    case 'dibatalkan':
      return const Color(0xFFE11D48);
    default:
      return Colors.grey.shade700;
  }
}

int orderMilestoneIndex(String status) {
  switch (status.trim().toLowerCase()) {
    case 'pending':
    case 'waiting':
    case 'menunggu':
      return 0;
    case 'confirmed':
      return 1;
    case 'loading':
      return 2;
    case 'ongoing':
    case 'in_progress':
      return 3;
    case 'arrived':
      return 4;
    case 'completed':
    case 'finished':
    case 'done':
    case 'selesai':
      return 5;
    default:
      return -1;
  }
}

const List<String> kOrderMilestoneTitles = [
  'Booking',
  'Driver Menuju Lokasi',
  'Bongkar Muat',
  'Dalam Perjalanan',
  'Tiba di Tujuan',
  'Selesai',
];

String generatePickupOtp(String orderId) {
  int h = 1337;
  for (final code in 'PKP-$orderId'.codeUnits) {
    h = ((h * 31) + code) & 0x7fffffff;
  }
  return (1000 + (h % 9000)).toString();
}

String generateDeliveryOtp(String orderId) {
  int h = 7331;
  for (final code in 'DLV-$orderId'.codeUnits) {
    h = ((h * 37) + code) & 0x7fffffff;
  }
  return (1000 + (h % 9000)).toString();
}

String maskPhoneNumber(String? rawPhone) {
  final digits = (rawPhone ?? '').replaceAll(RegExp(r'[^0-9+]'), '');
  if (digits.length < 7) return 'Nomor Terproteksi';
  final prefix = digits.substring(0, 4);
  final suffix = digits.substring(digits.length - 4);
  return '$prefix-••••-$suffix';
}

String normalizeWhatsAppPhone(String? rawPhone) {
  var digits = (rawPhone ?? '').replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.startsWith('0')) {
    digits = '62${digits.substring(1)}';
  }
  return digits;
}

class AdjustedEtaResult {
  final double speedKmh;
  final int travelMinutes;
  final int trafficDelayMinutes;
  final int loadingMinutes;
  final int totalMinutes;
  final String vehicleSpeedNote;

  const AdjustedEtaResult({
    required this.speedKmh,
    required this.travelMinutes,
    required this.trafficDelayMinutes,
    required this.loadingMinutes,
    required this.totalMinutes,
    required this.vehicleSpeedNote,
  });
}

AdjustedEtaResult calculateAdjustedEta({
  required double distanceKm,
  required String vehicleType,
  required double trafficMultiplier,
  int? customLoadingMinutes,
}) {
  final t = vehicleType.trim().toLowerCase();
  double baseSpeed;
  int defaultLoad;
  String speedNote;

  switch (t) {
    case 'flatbed_truck':
      baseSpeed = 28.0;
      defaultLoad = 60;
      speedNote = 'Tronton (±28 km/jam)';
      break;
    case 'dump_truck':
      baseSpeed = 32.0;
      defaultLoad = 25;
      speedNote = 'Dump Truck (±32 km/jam)';
      break;
    case 'box_truck':
      baseSpeed = 38.0;
      defaultLoad = 35;
      speedNote = 'Truk Sedang (±38 km/jam)';
      break;
    case 'pickup':
      baseSpeed = 45.0;
      defaultLoad = 20;
      speedNote = 'Pick Up (±45 km/jam)';
      break;
    default:
      baseSpeed = distanceKm > 15 ? 52.0 : 34.0;
      defaultLoad = 5;
      speedNote = 'Travel (${baseSpeed.round()} km/jam)';
      break;
  }

  final rawTravel = distanceKm <= 0 ? 0 : ((distanceKm / baseSpeed) * 60).round();
  final delay = (rawTravel * (trafficMultiplier - 1.0)).round();
  final loadMin = customLoadingMinutes ?? defaultLoad;

  return AdjustedEtaResult(
    speedKmh: baseSpeed,
    travelMinutes: rawTravel,
    trafficDelayMinutes: delay,
    loadingMinutes: loadMin,
    totalMinutes: rawTravel + delay + loadMin,
    vehicleSpeedNote: speedNote,
  );
}

String buildPublicTrackingLink({
  required String orderId,
  required String status,
  required String route,
  required String pickup,
  required String dropoff,
  required String driverName,
  required String etaLabel,
  LatLng? pickupPoint,
  LatLng? dropoffPoint,
  bool includeDeliveryOtp = true,
}) {
  final params = <String, String>{
    'track': orderId,
    'st': status,
    'rt': route,
    'pk': pickup,
    'dp': dropoff,
    'dr': driverName,
    'eta': etaLabel,
    if (pickupPoint != null)
      'pl': '${pickupPoint.latitude.toStringAsFixed(5)},${pickupPoint.longitude.toStringAsFixed(5)}',
    if (dropoffPoint != null)
      'dl': '${dropoffPoint.latitude.toStringAsFixed(5)},${dropoffPoint.longitude.toStringAsFixed(5)}',
    if (includeDeliveryOtp) 'otp': generateDeliveryOtp(orderId),
  };

  return Uri.parse('http://localhost:8081')
      .replace(queryParameters: params)
      .toString();
}

String buildWhatsAppStatusUrl({
  String? phone,
  required String orderShortId,
  required String statusLabel,
  required String route,
  required String etaLabel,
  required String trackingLink,
  String? deliveryOtp,
}) {
  final msg = StringBuffer()
    ..writeln('*Update Pengiriman Travel & Kargo*')
    ..writeln('Order: #$orderShortId')
    ..writeln('Rute: $route')
    ..writeln('Status: *$statusLabel*')
    ..writeln('Estimasi Tiba (ETA): $etaLabel');
  if (deliveryOtp != null && deliveryOtp.isNotEmpty) {
    msg.writeln('Kode OTP Serah Terima: *$deliveryOtp*');
  }
  msg
    ..writeln('')
    ..writeln('Pantau posisi armada langsung (tanpa login):')
    ..writeln(trackingLink);

  final waPhone = normalizeWhatsAppPhone(phone);
  final encoded = Uri.encodeComponent(msg.toString());
  return waPhone.isNotEmpty
      ? 'https://wa.me/$waPhone?text=$encoded'
      : 'https://wa.me/?text=$encoded';
}

final RegExp _mapsTagRegex = RegExp(r'\s*\[Maps:\s*(https?://[^\]]+)\]\s*$');
final RegExp _coordRegex = RegExp(r'^\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*$');

String buildGoogleMapsUrl(String input) {
  final trimmed = input.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
    return trimmed;
  }
  final coordMatch = _coordRegex.firstMatch(trimmed);
  if (coordMatch != null) {
    return 'https://www.google.com/maps/search/?api=1&query=${coordMatch.group(1)},${coordMatch.group(2)}';
  }
  return 'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(trimmed)}';
}

bool hasExplicitMapsPoint(dynamic rawPickupAddress) {
  final text = rawPickupAddress?.toString() ?? '';
  return _mapsTagRegex.hasMatch(text) || text.contains('http://') || text.contains('https://');
}

String? extractPickupMapsUrl(dynamic rawPickupAddress) {
  final text = (rawPickupAddress?.toString() ?? '').trim();
  if (text.isEmpty || text == '-') return null;
  final tagMatch = _mapsTagRegex.firstMatch(text);
  if (tagMatch != null) return tagMatch.group(1);
  final urlMatch = RegExp(r'https?://\S+').firstMatch(text);
  if (urlMatch != null) return urlMatch.group(0);
  return 'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(text)}';
}

String cleanPickupAddress(dynamic rawPickupAddress) =>
    cleanAddress(rawPickupAddress);

String cleanAddress(dynamic rawAddress) {
  final text = (rawAddress?.toString() ?? '').trim();
  if (text.isEmpty) return '-';
  final parts = text.split(' ; ').map((p) {
    final cleaned = p.replaceAll(_mapsTagRegex, '').trim();
    return cleaned.isEmpty ? p.trim() : cleaned;
  }).where((p) => p.isNotEmpty).toList();
  return parts.isEmpty ? '-' : parts.join(' → ');
}

List<MapEntry<String, LatLng?>> parseMultiStopAddresses(dynamic rawAddress) {
  final text = (rawAddress?.toString() ?? '').trim();
  if (text.isEmpty) return const [];
  return text.split(' ; ').map((part) {
    final clean = part.replaceAll(_mapsTagRegex, '').trim();
    final pt = extractLatLngFromAddress(part);
    return MapEntry(clean.isEmpty ? part.trim() : clean, pt);
  }).where((e) => e.key.isNotEmpty).toList();
}

LatLng? extractLatLngFromAddress(dynamic rawAddress) {
  final text = (rawAddress?.toString() ?? '').trim();
  if (text.isEmpty) return null;

  final paramMatch = RegExp(
    r'(?:query=|q=|@)(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)',
  ).firstMatch(text);
  if (paramMatch != null) {
    final lat = double.tryParse(paramMatch.group(1)!);
    final lng = double.tryParse(paramMatch.group(2)!);
    if (lat != null && lng != null && lat.abs() <= 90 && lng.abs() <= 180) {
      return LatLng(lat, lng);
    }
  }

  final rawCoord = _coordRegex.firstMatch(text);
  if (rawCoord != null) {
    final lat = double.tryParse(rawCoord.group(1)!);
    final lng = double.tryParse(rawCoord.group(2)!);
    if (lat != null && lng != null && lat.abs() <= 90 && lng.abs() <= 180) {
      return LatLng(lat, lng);
    }
  }
  return null;
}

double estimateRoadDistanceKm(LatLng a, LatLng b) {
  const r = 6371.0;
  final dLat = (b.latitude - a.latitude) * math.pi / 180.0;
  final dLng = (b.longitude - a.longitude) * math.pi / 180.0;
  final lat1 = a.latitude * math.pi / 180.0;
  final lat2 = b.latitude * math.pi / 180.0;
  final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1) *
          math.cos(lat2) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  final straightKm = 2 * r * math.atan2(math.sqrt(h), math.sqrt(1 - h));
  return straightKm * 1.28;
}

String formatDistanceKm(double km) {
  if (km < 1.0) {
    return '${(km * 1000).round()} m';
  }
  return '${km.toStringAsFixed(1).replaceAll('.', ',')} km';
}

String formatEtaMinutes(int totalMinutes) {
  if (totalMinutes < 1) return '< 1 mnt';
  if (totalMinutes < 60) return '$totalMinutes mnt';
  final h = totalMinutes ~/ 60;
  final m = totalMinutes % 60;
  return m == 0 ? '$h jam' : '$h jam $m mnt';
}

String formatCargoCapacity(dynamic kgValue) {
  final kg = kgValue is num ? kgValue.toDouble() : double.tryParse(kgValue?.toString() ?? '') ?? 0;
  if (kg >= 1000) {
    final tons = kg / 1000.0;
    final tonStr = tons == tons.roundToDouble()
        ? tons.toInt().toString()
        : tons.toStringAsFixed(1).replaceAll('.', ',');
    return '$tonStr Ton';
  }
  return '${kg.toInt()} Kg';
}

String estimateDumpCubic(dynamic kgValue) {
  final kg = kgValue is num ? kgValue.toDouble() : double.tryParse(kgValue?.toString() ?? '') ?? 0;
  if (kg <= 0) return '';
  final cubic = (kg / 1400.0).clamp(1.0, 40.0);
  return '±${cubic.round()} m³';
}

bool isDumpTruckType(dynamic vehicleType) =>
    vehicleType?.toString().toLowerCase() == 'dump_truck';

bool isTrontonOrHeavyType(dynamic vehicleType) {
  final t = vehicleType?.toString().toLowerCase() ?? '';
  return t == 'flatbed_truck' || t == 'box_truck' || t == 'pickup';
}

bool isCargoVehicleType(dynamic vehicleType) =>
    isDumpTruckType(vehicleType) || isTrontonOrHeavyType(vehicleType);

String vehicleCategoryLabel(dynamic vehicleType) {
  switch (vehicleType?.toString().toLowerCase()) {
    case 'dump_truck':
      return 'Dump Truck';
    case 'flatbed_truck':
      return 'Tronton';
    case 'box_truck':
      return 'Truk Box';
    case 'pickup':
      return 'Pikap';
    case 'minibus':
      return 'Minibus Travel';
    case 'mpv':
    default:
      return 'Travel MPV';
  }
}

Color vehicleCategoryColor(dynamic vehicleType) {
  switch (vehicleType?.toString().toLowerCase()) {
    case 'dump_truck':
      return const Color(0xFFF97316);
    case 'flatbed_truck':
      return const Color(0xFF6D28D9);
    case 'box_truck':
    case 'pickup':
      return const Color(0xFF007B9E);
    case 'minibus':
    case 'mpv':
    default:
      return const Color(0xFF00AA13);
  }
}

class VehicleLoadSpec {
  final String modeKey; // penumpang | pickup | truk | tronton
  final String modeLabel;
  final double defaultMaxKg;
  final double maxVolumeM3;
  final String maxDimensionsCm;
  final double defaultRadiusKm;

  const VehicleLoadSpec({
    required this.modeKey,
    required this.modeLabel,
    required this.defaultMaxKg,
    required this.maxVolumeM3,
    required this.maxDimensionsCm,
    required this.defaultRadiusKm,
  });
}

VehicleLoadSpec vehicleLoadSpecFor(dynamic vehicleType, {dynamic customKg}) {
  final t = vehicleType?.toString().trim().toLowerCase() ?? 'mpv';
  final parsedKg = customKg is num
      ? customKg.toDouble()
      : double.tryParse(customKg?.toString() ?? '');
  switch (t) {
    case 'flatbed_truck':
    case 'tronton':
      return VehicleLoadSpec(
        modeKey: 'tronton',
        modeLabel: 'Tronton',
        defaultMaxKg: parsedKg != null && parsedKg > 0 ? parsedKg : 25000,
        maxVolumeM3: 45.0,
        maxDimensionsCm: '950 × 245 × 240 cm',
        defaultRadiusKm: 150,
      );
    case 'dump_truck':
      return VehicleLoadSpec(
        modeKey: 'truk',
        modeLabel: 'Truk',
        defaultMaxKg: parsedKg != null && parsedKg > 0 ? parsedKg : 12000,
        maxVolumeM3: 22.0,
        maxDimensionsCm: '450 × 220 × 140 cm',
        defaultRadiusKm: 60,
      );
    case 'box_truck':
    case 'truk':
      return VehicleLoadSpec(
        modeKey: 'truk',
        modeLabel: 'Truk',
        defaultMaxKg: parsedKg != null && parsedKg > 0 ? parsedKg : 5000,
        maxVolumeM3: 14.0,
        maxDimensionsCm: '420 × 195 × 185 cm',
        defaultRadiusKm: 50,
      );
    case 'pickup':
      return VehicleLoadSpec(
        modeKey: 'pickup',
        modeLabel: 'Pick Up',
        defaultMaxKg: parsedKg != null && parsedKg > 0 ? parsedKg : 1500,
        maxVolumeM3: 4.0,
        maxDimensionsCm: '240 × 160 × 120 cm',
        defaultRadiusKm: 25,
      );
    case 'minibus':
      return VehicleLoadSpec(
        modeKey: 'penumpang',
        modeLabel: 'Penumpang',
        defaultMaxKg: parsedKg != null && parsedKg > 0 ? parsedKg : 500,
        maxVolumeM3: 2.5,
        maxDimensionsCm: '160 × 120 × 110 cm',
        defaultRadiusKm: 20,
      );
    case 'mpv':
    case 'penumpang':
    default:
      return VehicleLoadSpec(
        modeKey: 'penumpang',
        modeLabel: 'Penumpang',
        defaultMaxKg: parsedKg != null && parsedKg > 0 ? parsedKg : 250,
        maxVolumeM3: 1.2,
        maxDimensionsCm: '120 × 90 × 80 cm',
        defaultRadiusKm: 15,
      );
  }
}

double defaultRadiusForOnlineMode(String modeKey) {
  switch (modeKey) {
    case 'tronton':
      return 150;
    case 'truk':
      return 50;
    case 'pickup':
      return 25;
    case 'penumpang':
    default:
      return 15;
  }
}

String formatWorkDuration(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  final s = d.inSeconds.remainder(60);
  if (h > 0) return '${h}j ${m.toString().padLeft(2, '0')}m';
  return '${m}m ${s.toString().padLeft(2, '0')}d';
}
