import 'package:latlong2/latlong.dart';
import 'format_utils.dart';

enum StopType { pickup, dropoff }

enum RouteOptimizationMode {
  /// Ideal untuk Travel Penumpang Antarkota:
  /// Jemput seluruh penumpang dulu di kota asal secara terurut (mengarah ke kota tujuan),
  /// lalu antar seluruh penumpang di kota tujuan secara terurut.
  pickupAllFirst,

  /// Ideal untuk rute multi-stop dalam satu koridor / kota / kargo:
  /// Campur jemput & antar paling dekat dengan syarat ketat:
  /// titik jemput penumpang X wajib dikunjungi sebelum titik antar penumpang X.
  mixedShortest,
}

class RouteStop {
  final String id;
  final String orderId;
  final String shortOrderId;
  final String customerName;
  final String? customerPhone;
  final StopType type;
  final String address;
  final LatLng point;
  final String serviceLabel;
  final int seatsBooked;
  final double cargoKg;
  final String itemDescription;
  final String orderStatus;
  final double legDistanceKm;
  final int cumulativeEtaMin;

  const RouteStop({
    required this.id,
    required this.orderId,
    required this.shortOrderId,
    required this.customerName,
    this.customerPhone,
    required this.type,
    required this.address,
    required this.point,
    required this.serviceLabel,
    this.seatsBooked = 0,
    this.cargoKg = 0,
    this.itemDescription = '',
    this.orderStatus = 'confirmed',
    this.legDistanceKm = 0,
    this.cumulativeEtaMin = 0,
  });

  RouteStop copyWith({
    double? legDistanceKm,
    int? cumulativeEtaMin,
  }) {
    return RouteStop(
      id: id,
      orderId: orderId,
      shortOrderId: shortOrderId,
      customerName: customerName,
      customerPhone: customerPhone,
      type: type,
      address: address,
      point: point,
      serviceLabel: serviceLabel,
      seatsBooked: seatsBooked,
      cargoKg: cargoKg,
      itemDescription: itemDescription,
      orderStatus: orderStatus,
      legDistanceKm: legDistanceKm ?? this.legDistanceKm,
      cumulativeEtaMin: cumulativeEtaMin ?? this.cumulativeEtaMin,
    );
  }
}

class RouteOptimizationResult {
  final LatLng? startPoint;
  final List<RouteStop> baselineStops;
  final List<RouteStop> optimizedStops;
  final double baselineDistanceKm;
  final double optimizedDistanceKm;
  final double savedDistanceKm;
  final double savingsPercent;
  final int estimatedTotalMinutes;
  final double estimatedFuelSavedLiters;
  final int effectivenessScore;
  final String summaryInsight;
  final String googleMapsMultiStopUrl;

  const RouteOptimizationResult({
    this.startPoint,
    required this.baselineStops,
    required this.optimizedStops,
    required this.baselineDistanceKm,
    required this.optimizedDistanceKm,
    required this.savedDistanceKm,
    required this.savingsPercent,
    required this.estimatedTotalMinutes,
    required this.estimatedFuelSavedLiters,
    required this.effectivenessScore,
    required this.summaryInsight,
    required this.googleMapsMultiStopUrl,
  });
}

/// Mesin algoritma optimasi jalur penjemputan & pengantaran:
/// Menggunakan Corridor-Aware Nearest Neighbor + Precedence-Constrained 2-Opt Local Search.
class RouteOptimizer {
  static RouteOptimizationResult optimize({
    required List<RouteStop> rawStops,
    LatLng? driverStart,
    RouteOptimizationMode mode = RouteOptimizationMode.pickupAllFirst,
  }) {
    if (rawStops.isEmpty) {
      return const RouteOptimizationResult(
        baselineStops: [],
        optimizedStops: [],
        baselineDistanceKm: 0,
        optimizedDistanceKm: 0,
        savedDistanceKm: 0,
        savingsPercent: 0,
        estimatedTotalMinutes: 0,
        estimatedFuelSavedLiters: 0,
        effectivenessScore: 100,
        summaryInsight: 'Belum ada titik koordinat GPS untuk dioptimasi.',
        googleMapsMultiStopUrl: '',
      );
    }

    final pickups =
        rawStops.where((s) => s.type == StopType.pickup).toList(growable: true);
    final dropoffs =
        rawStops.where((s) => s.type == StopType.dropoff).toList(growable: true);

    // Baseline = urutan kedatangan order tanpa optimasi (semua pickup lalu semua dropoff)
    final baselineOrder = <RouteStop>[...pickups, ...dropoffs];
    final effectiveStart = driverStart ?? baselineOrder.first.point;
    final baselineDist = _computeTotalDistance(effectiveStart, baselineOrder);

    List<RouteStop> optimized;
    if (mode == RouteOptimizationMode.pickupAllFirst) {
      optimized = _optimizePickupThenDropoff(
        pickups: pickups,
        dropoffs: dropoffs,
        start: driverStart,
      );
    } else {
      optimized = _optimizeMixedWithPrecedence(
        allStops: rawStops,
        start: driverStart,
      );
    }

    final optStart = driverStart ?? optimized.first.point;
    final enriched = _enrichLegsAndEta(optStart, optimized);
    final optDist = _computeTotalDistance(optStart, enriched);
    final savedKm = (baselineDist - optDist).clamp(0.0, double.infinity);
    final savingsPct =
        baselineDist > 0.01 ? (savedKm / baselineDist) * 100.0 : 0.0;
    final totalEtaMin = enriched.isEmpty ? 0 : enriched.last.cumulativeEtaMin;

    // Asumsi konsumsi BBM rata-rata travel 1 liter per 10 km
    final fuelSaved = savedKm / 10.0;

    // Skor efektivitas (0 - 100):
    // Mengukur efisiensi jarak optimal dibanding baseline + minimnya zigzag/backtracking
    final effectivenessScore = _computeEffectivenessScore(
      optStart: optStart,
      optimized: enriched,
      baselineDist: baselineDist,
      optDist: optDist,
    );

    final insight = _buildInsight(
      stopCount: enriched.length,
      pickupCount: pickups.length,
      dropoffCount: dropoffs.length,
      savedKm: savedKm,
      savingsPct: savingsPct,
      mode: mode,
    );

    final mapsUrl = _buildGoogleMapsMultiStopUrl(driverStart, enriched);

    return RouteOptimizationResult(
      startPoint: driverStart,
      baselineStops: _enrichLegsAndEta(effectiveStart, baselineOrder),
      optimizedStops: enriched,
      baselineDistanceKm: baselineDist,
      optimizedDistanceKm: optDist,
      savedDistanceKm: savedKm,
      savingsPercent: savingsPct,
      estimatedTotalMinutes: totalEtaMin,
      estimatedFuelSavedLiters: fuelSaved,
      effectivenessScore: effectivenessScore,
      summaryInsight: insight,
      googleMapsMultiStopUrl: mapsUrl,
    );
  }

  static List<RouteStop> _optimizePickupThenDropoff({
    required List<RouteStop> pickups,
    required List<RouteStop> dropoffs,
    LatLng? start,
  }) {
    final dropoffCentroid = _centroid(dropoffs);

    // 1. Optimasi urutan penjemputan (mengarah ke koridor tujuan)
    List<RouteStop> orderedPickups = [];
    if (pickups.isNotEmpty) {
      final remaining = List<RouteStop>.from(pickups);
      LatLng current;

      if (start != null) {
        current = start;
      } else if (dropoffCentroid != null && remaining.length > 1) {
        // Mulai dari penumpang paling jauh dari kota tujuan agar rute mengalir searah
        remaining.sort(
          (a, b) => estimateRoadDistanceKm(b.point, dropoffCentroid)
              .compareTo(estimateRoadDistanceKm(a.point, dropoffCentroid)),
        );
        final first = remaining.removeAt(0);
        orderedPickups.add(first);
        current = first.point;
      } else {
        final first = remaining.removeAt(0);
        orderedPickups.add(first);
        current = first.point;
      }

      while (remaining.isNotEmpty) {
        int bestIdx = 0;
        double bestCost = double.infinity;
        for (int i = 0; i < remaining.length; i++) {
          final cand = remaining[i];
          final stepDist = estimateRoadDistanceKm(current, cand.point);
          final corridorBonus = dropoffCentroid != null
              ? 0.12 * estimateRoadDistanceKm(cand.point, dropoffCentroid)
              : 0.0;
          final cost = stepDist - corridorBonus;
          if (cost < bestCost) {
            bestCost = cost;
            bestIdx = i;
          }
        }
        final next = remaining.removeAt(bestIdx);
        orderedPickups.add(next);
        current = next.point;
      }

      orderedPickups = _twoOptRefine(
        orderedPickups,
        anchorStart: start,
        anchorEnd: dropoffCentroid,
      );
    }

    // 2. Optimasi urutan pengantaran dari titik jemput terakhir
    List<RouteStop> orderedDropoffs = [];
    if (dropoffs.isNotEmpty) {
      final remaining = List<RouteStop>.from(dropoffs);
      LatLng current = orderedPickups.isNotEmpty
          ? orderedPickups.last.point
          : (start ?? remaining.first.point);

      while (remaining.isNotEmpty) {
        int bestIdx = 0;
        double bestDist = double.infinity;
        for (int i = 0; i < remaining.length; i++) {
          final d = estimateRoadDistanceKm(current, remaining[i].point);
          if (d < bestDist) {
            bestDist = d;
            bestIdx = i;
          }
        }
        final next = remaining.removeAt(bestIdx);
        orderedDropoffs.add(next);
        current = next.point;
      }

      orderedDropoffs = _twoOptRefine(
        orderedDropoffs,
        anchorStart:
            orderedPickups.isNotEmpty ? orderedPickups.last.point : start,
      );
    }

    return [...orderedPickups, ...orderedDropoffs];
  }

  static List<RouteStop> _optimizeMixedWithPrecedence({
    required List<RouteStop> allStops,
    LatLng? start,
  }) {
    final remaining = List<RouteStop>.from(allStops);
    final pickupOrderIds = allStops
        .where((s) => s.type == StopType.pickup)
        .map((s) => s.orderId)
        .toSet();
    final pickedUp = <String>{};
    final route = <RouteStop>[];

    LatLng current;
    if (start != null) {
      current = start;
    } else {
      // Pilih pickup pertama sebagai titik awal
      final firstIdx = remaining.indexWhere((s) => s.type == StopType.pickup);
      final first = remaining.removeAt(firstIdx >= 0 ? firstIdx : 0);
      route.add(first);
      if (first.type == StopType.pickup) pickedUp.add(first.orderId);
      current = first.point;
    }

    while (remaining.isNotEmpty) {
      int bestIdx = -1;
      double bestDist = double.infinity;
      for (int i = 0; i < remaining.length; i++) {
        final s = remaining[i];
        // Dropoff hanya boleh jika pickup order yang sama sudah diambil (atau memang tak punya pickup)
        if (s.type == StopType.dropoff &&
            pickupOrderIds.contains(s.orderId) &&
            !pickedUp.contains(s.orderId)) {
          continue;
        }
        final d = estimateRoadDistanceKm(current, s.point);
        if (d < bestDist) {
          bestDist = d;
          bestIdx = i;
        }
      }
      if (bestIdx < 0) bestIdx = 0;
      final chosen = remaining.removeAt(bestIdx);
      route.add(chosen);
      if (chosen.type == StopType.pickup) pickedUp.add(chosen.orderId);
      current = chosen.point;
    }

    return _twoOptRefinePrecedence(route, anchorStart: start);
  }

  static List<RouteStop> _twoOptRefine(
    List<RouteStop> stops, {
    LatLng? anchorStart,
    LatLng? anchorEnd,
  }) {
    if (stops.length < 3) return stops;
    var best = List<RouteStop>.from(stops);
    var bestDist = _segmentDistance(best, anchorStart, anchorEnd);
    bool improved = true;
    int guard = 0;

    while (improved && guard < 40) {
      improved = false;
      guard++;
      for (int i = 0; i < best.length - 1; i++) {
        for (int j = i + 1; j < best.length; j++) {
          final candidate = <RouteStop>[
            ...best.sublist(0, i),
            ...best.sublist(i, j + 1).reversed,
            ...best.sublist(j + 1),
          ];
          final candDist = _segmentDistance(candidate, anchorStart, anchorEnd);
          if (candDist + 0.001 < bestDist) {
            best = candidate;
            bestDist = candDist;
            improved = true;
          }
        }
      }
    }
    return best;
  }

  static List<RouteStop> _twoOptRefinePrecedence(
    List<RouteStop> stops, {
    LatLng? anchorStart,
  }) {
    if (stops.length < 3) return stops;
    var best = List<RouteStop>.from(stops);
    var bestDist = _segmentDistance(best, anchorStart, null);
    bool improved = true;
    int guard = 0;

    while (improved && guard < 40) {
      improved = false;
      guard++;
      for (int i = 0; i < best.length - 1; i++) {
        for (int j = i + 1; j < best.length; j++) {
          final candidate = <RouteStop>[
            ...best.sublist(0, i),
            ...best.sublist(i, j + 1).reversed,
            ...best.sublist(j + 1),
          ];
          if (!_satisfiesPrecedence(candidate)) continue;
          final candDist = _segmentDistance(candidate, anchorStart, null);
          if (candDist + 0.001 < bestDist) {
            best = candidate;
            bestDist = candDist;
            improved = true;
          }
        }
      }
    }
    return best;
  }

  static bool _satisfiesPrecedence(List<RouteStop> route) {
    final pickupIndex = <String, int>{};
    for (int i = 0; i < route.length; i++) {
      final s = route[i];
      if (s.type == StopType.pickup) {
        pickupIndex[s.orderId] = i;
      }
    }
    for (int i = 0; i < route.length; i++) {
      final s = route[i];
      if (s.type == StopType.dropoff) {
        final pIdx = pickupIndex[s.orderId];
        if (pIdx != null && pIdx > i) return false;
      }
    }
    return true;
  }

  static double _segmentDistance(
    List<RouteStop> stops,
    LatLng? anchorStart,
    LatLng? anchorEnd,
  ) {
    if (stops.isEmpty) return 0;
    double total = 0;
    if (anchorStart != null) {
      total += estimateRoadDistanceKm(anchorStart, stops.first.point);
    }
    for (int i = 0; i < stops.length - 1; i++) {
      total += estimateRoadDistanceKm(stops[i].point, stops[i + 1].point);
    }
    if (anchorEnd != null) {
      total += estimateRoadDistanceKm(stops.last.point, anchorEnd);
    }
    return total;
  }

  static double _computeTotalDistance(LatLng start, List<RouteStop> stops) {
    if (stops.isEmpty) return 0;
    double total = estimateRoadDistanceKm(start, stops.first.point);
    for (int i = 0; i < stops.length - 1; i++) {
      total += estimateRoadDistanceKm(stops[i].point, stops[i + 1].point);
    }
    return total;
  }

  static List<RouteStop> _enrichLegsAndEta(LatLng start, List<RouteStop> stops) {
    final result = <RouteStop>[];
    LatLng prev = start;
    double cumMinutes = 0;

    for (final stop in stops) {
      final legKm = estimateRoadDistanceKm(prev, stop.point);
      // Estimasi kecepatan: dalam kota (< 15 km) ~32 km/jam, antarkota ~52 km/jam + 4 menit waktu naik/turun
      final speedKmh = legKm > 15 ? 52.0 : 32.0;
      cumMinutes += (legKm / speedKmh) * 60.0 + 4.0;
      result.add(
        stop.copyWith(
          legDistanceKm: legKm,
          cumulativeEtaMin: cumMinutes.round(),
        ),
      );
      prev = stop.point;
    }
    return result;
  }

  static int _computeEffectivenessScore({
    required LatLng optStart,
    required List<RouteStop> optimized,
    required double baselineDist,
    required double optDist,
  }) {
    if (optimized.length <= 1 || optDist <= 0.1) return 98;

    // 1. Rasio penghematan terhadap urutan awal (max +20 poin di atas skor dasar 78)
    final ratio = baselineDist > 0 ? (optDist / baselineDist).clamp(0.4, 1.0) : 1.0;
    final savingsScore = (1.0 - ratio) * 40.0;

    // 2. Rasio kelurusan / minim putar balik (direct end-to-end vs total optimal)
    final directKm = estimateRoadDistanceKm(optStart, optimized.last.point);
    final smoothness =
        optDist > 0 ? (directKm / optDist).clamp(0.25, 1.0) * 20.0 : 18.0;

    final raw = (76.0 + savingsScore + smoothness * 0.6).round();
    return raw.clamp(72, 99);
  }

  static String _buildInsight({
    required int stopCount,
    required int pickupCount,
    required int dropoffCount,
    required double savedKm,
    required double savingsPct,
    required RouteOptimizationMode mode,
  }) {
    final modeText = mode == RouteOptimizationMode.pickupAllFirst
        ? 'Jemput Semua Dulu (Travel Antarkota)'
        : 'Jarak Terdekat Campuran';
    if (savedKm >= 0.3) {
      return 'Mode $modeText menghemat ${formatDistanceKm(savedKm)} '
          '(${savingsPct.toStringAsFixed(0)}%) untuk $pickupCount jemput & $dropoffCount antar.';
    }
    return 'Mode $modeText: jalur untuk $stopCount titik sudah sangat efisien tanpa putar balik berlebih.';
  }

  static LatLng? _centroid(List<RouteStop> stops) {
    if (stops.isEmpty) return null;
    double lat = 0;
    double lng = 0;
    for (final s in stops) {
      lat += s.point.latitude;
      lng += s.point.longitude;
    }
    return LatLng(lat / stops.length, lng / stops.length);
  }

  static String _buildGoogleMapsMultiStopUrl(
    LatLng? start,
    List<RouteStop> stops,
  ) {
    if (stops.isEmpty) return '';
    final origin = start ?? stops.first.point;
    final dest = stops.last.point;
    final midStops = start != null
        ? stops.sublist(0, stops.length - 1)
        : (stops.length > 2 ? stops.sublist(1, stops.length - 1) : <RouteStop>[]);

    final buf = StringBuffer(
      'https://www.google.com/maps/dir/?api=1'
      '&origin=${origin.latitude.toStringAsFixed(6)},${origin.longitude.toStringAsFixed(6)}'
      '&destination=${dest.latitude.toStringAsFixed(6)},${dest.longitude.toStringAsFixed(6)}'
      '&travelmode=driving',
    );
    if (midStops.isNotEmpty) {
      // Google Maps supports up to 9 waypoints cleanly in URL
      final wp = midStops
          .take(9)
          .map((s) =>
              '${s.point.latitude.toStringAsFixed(6)},${s.point.longitude.toStringAsFixed(6)}')
          .join('|');
      buf.write('&waypoints=${Uri.encodeComponent(wp)}');
    }
    return buf.toString();
  }
}
