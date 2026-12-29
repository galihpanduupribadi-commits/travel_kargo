import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher/url_launcher.dart';
import 'app_theme.dart';
import 'cabin_seat_picker.dart';
import 'corporate_b2b_screen.dart';
import 'format_utils.dart';
import 'map_picker_screen.dart';
import 'service_return_screen.dart';

class _StopEntry {
  final TextEditingController addressCtrl = TextEditingController();
  final TextEditingController mapsCtrl = TextEditingController();

  void dispose() {
    addressCtrl.dispose();
    mapsCtrl.dispose();
  }
}

class BookingSheet extends StatefulWidget {
  final Map trip;
  final String serviceType;
  final bool initialInstantMode;
  final bool preferPoolService;
  final VoidCallback onSuccess;

  const BookingSheet({
    super.key,
    required this.trip,
    required this.serviceType,
    this.initialInstantMode = false,
    this.preferPoolService = false,
    required this.onSuccess,
  });

  @override
  State<BookingSheet> createState() => _BookingSheetState();
}

class _BookingSheetState extends State<BookingSheet> {
  final _supabase = Supabase.instance.client;
  final _itemDescCtrl = TextEditingController();

  // Multi-Pickup & Multi-Dropoff stops (titik jemput & antar fleksibel)
  final List<_StopEntry> _pickupStops = <_StopEntry>[_StopEntry()];
  final List<_StopEntry> _dropoffStops = <_StopEntry>[_StopEntry()];

  // Booking mode: Instant vs Terjadwal
  late bool _isInstantBooking;
  late DateTime _scheduledDateTime;

  // ===== TRAVEL PENUMPANG STATE =====
  late CabinLayoutType _cabinLayout;
  final Set<String> _selectedSeats = <String>{};
  final Set<String> _occupiedSeats = <String>{};
  bool _loadingSeats = false;

  // Layanan Travel: Door-to-Door (Jemput di Rumah) vs Pool-to-Pool (Pool Resmi)
  late bool _isDoorToDoor;
  String _originPool = 'Pool Pusat Kota';
  String _destPool = 'Pool Pusat Kota';

  // Pulang-Pergi (Return Trip)
  bool _isReturnTrip = false;
  late DateTime _returnDateTime;

  // Group Travel Privat (100% anggota grup yang sama)
  bool _isPrivateGroupTravel = false;
  final _groupNameCtrl = TextEditingController(text: 'Rombongan Keluarga / Tim');
  late final String _groupCode;

  // Bagasi Penumpang (jumlah koper + bawaan khusus cargo included)
  int _luggageCount = 1;
  final Set<String> _baggageExtras = <String>{};
  final Set<String> _travelNotes = <String>{};

  // ===== BARANG / CARGO STATE =====
  double _weightKg = 5;
  String _parcelCategory = 'Kardus / Sembako';
  final _lenCtrl = TextEditingController(text: '80');
  final _widCtrl = TextEditingController(text: '60');
  final _hgtCtrl = TextEditingController(text: '50');
  final _koliCtrl = TextEditingController(text: '2');
  // Standar volumetrik: 250 kg/m³ (darat), 167 kg/m³ (ekspres), 333 kg/m³ (padat)
  int _volumetricFactor = 250;
  // Jasa bongkar-muat: 0=sendiri/tipping, 1=bantu angkat, 2=full service+packaging, 3=alat berat
  int _loadingServiceLevel = 0;

  // Proteksi barang (asuransi add-on + fragile/item flags)
  bool _enableInsurance = false;
  int _insuranceTier = 0; // 0=Standar(15rb), 1=Sepatu/Elektronik(35rb), 2=Proyek(75rb)
  final Set<String> _protectionFlags = <String>{};

  // Kargo Khusus (Umum / Material Proyek / Barang Dapur Restoran / Hewan Pet)
  String _specialCargoType = 'Logistik Umum';

  // Foto barang saat booking (validasi dimensi/berat)
  Uint8List? _cargoPhotoBytes;
  String? _cargoPhotoName;

  // ===== PEMBAYARAN LANGSUNG KE MITRA (Non-Escrow: Tunai / QRIS Mitra / Rekening Mitra) =====
  String _paymentMethod = 'Tunai'; // Tunai, QRIS Mitra, Transfer Rekening Mitra, COD, Billing Korporat
  bool _enableSplitPayment = false;
  int _splitPartyCount = 2;
  final _splitParty1Ctrl = TextEditingController(text: 'Pengirim / PT A');
  final _splitParty2Ctrl = TextEditingController(text: 'Penerima / Proyek B');
  late final TextEditingController _poNumberCtrl;
  bool _applyLoyaltySubsidy = CorporateB2BState.instance.loyaltySubsidyEnabled;
  bool _enableDp30 = false;
  int _driverTip = 0;

  // Dump Truck state
  String _dumpMaterial = 'Pasir';
  int _dumpRitase = 1;
  final String _dumpUnloadMethod = 'Tipping Hidrolik';
  String _dumpRoadAccess = 'Jalan Aspal';

  // Tronton / Pick Up / Truk Sedang state
  String _cargoTypeLabel = 'Material Bangunan / Besi';
  double _cargoEstTon = 2;
  final Set<String> _cargoExtras = <String>{};

  bool _isSubmitting = false;
  int? _locatingPickupIdx;

  static const List<String> _officialPools = [
    'Pool Pusat Kota',
    'Pool Terminal Induk',
    'Pool Bandara',
    'Pool Pelabuhan / Dermaga',
  ];

  String get _vehicleType {
    final veh =
        widget.trip['vehicles'] is Map ? widget.trip['vehicles'] as Map : null;
    return (veh?['vehicle_type'] ?? 'mpv').toString().toLowerCase();
  }

  String get _vehicleName {
    final veh =
        widget.trip['vehicles'] is Map ? widget.trip['vehicles'] as Map : null;
    return (veh?['vehicle_name'] ?? 'Armada Travel').toString();
  }

  bool get _isTravelMode =>
      widget.serviceType == 'seat' || widget.serviceType == 'charter';

  bool get _isSeatMode => widget.serviceType == 'seat';

  bool get _isDumpTruck =>
      widget.serviceType == 'full_cargo' && isDumpTruckType(_vehicleType);

  bool get _isFullCargoNonDump =>
      widget.serviceType == 'full_cargo' && !_isDumpTruck;

  bool get _isCargoOrParcel =>
      widget.serviceType == 'full_cargo' || widget.serviceType == 'parcel';

  bool get _isCargoTrip =>
      widget.serviceType == 'full_cargo' || isCargoVehicleType(_vehicleType);

  CargoVariantSpec get _variantSpec => cargoVariantForType(_vehicleType);

  int get _maxSeats => (widget.trip['available_seats'] as num? ?? 1).toInt();

  int get _effectiveSeats =>
      _isSeatMode ? (_selectedSeats.isEmpty ? 1 : _selectedSeats.length) : _maxSeats;

  /// Promo Group: booking 4–7 kursi otomatis dapat diskon 10%!
  bool get _hasGroupPromo =>
      _isSeatMode && _selectedSeats.length >= 4 && _selectedSeats.length <= 7;

  double get _maxCargoKg =>
      (widget.trip['available_cargo_kg'] as num? ?? _variantSpec.maxWeightKg)
          .toDouble();

  double get _maxTons => (_maxCargoKg / 1000.0).clamp(1.0, 50.0);

  double get _computedVolumeM3 {
    final p = double.tryParse(_lenCtrl.text.replaceAll(',', '.')) ?? 0;
    final l = double.tryParse(_widCtrl.text.replaceAll(',', '.')) ?? 0;
    final t = double.tryParse(_hgtCtrl.text.replaceAll(',', '.')) ?? 0;
    final koli = (int.tryParse(_koliCtrl.text) ?? 1).clamp(1, 999);
    if (p <= 0 || l <= 0 || t <= 0) return 0;
    return (p * l * t * koli) / 1000000.0;
  }

  int get _koliCount => (int.tryParse(_koliCtrl.text) ?? 1).clamp(1, 999);

  double get _actualCargoKg => _isFullCargoNonDump
      ? (_cargoEstTon * 1000)
      : (widget.serviceType == 'parcel' ? _weightKg : _maxCargoKg);

  double get _volumetricWeightKg => _computedVolumeM3 * _volumetricFactor;

  /// Berat tertagih (Chargeable Weight) = max(Berat Aktual, Berat Volumetrik)
  double get _chargeableWeightKg => _actualCargoKg >= _volumetricWeightKg
      ? _actualCargoKg
      : _volumetricWeightKg;

  bool get _isVolumetricHeavier =>
      _isCargoOrParcel && !_isDumpTruck && _volumetricWeightKg > _actualCargoKg;

  num get _insuranceFee {
    if (!_isCargoOrParcel || !_enableInsurance) return 0;
    if (_insuranceTier == 1) return 35000;
    if (_insuranceTier == 2) return 75000;
    return 15000;
  }

  double? get _estimatedRouteDistanceKm {
    final pickPts = _pickupStops
        .map((s) => extractLatLngFromAddress(s.mapsCtrl.text))
        .whereType<LatLng>()
        .toList();
    final dropPts = _dropoffStops
        .map((s) => extractLatLngFromAddress(s.mapsCtrl.text))
        .whereType<LatLng>()
        .toList();
    if (pickPts.isEmpty || dropPts.isEmpty) return null;
    final all = [...pickPts, ...dropPts];
    double total = 0;
    for (int i = 0; i < all.length - 1; i++) {
      total += estimateRoadDistanceKm(all[i], all[i + 1]);
    }
    return total;
  }

  int get _extraStopCount {
    if (_isTravelMode && !_isDoorToDoor) return 0;
    final extraPick = (_pickupStops.length - 1).clamp(0, 5);
    final extraDrop = (_dropoffStops.length - 1).clamp(0, 5);
    return extraPick + extraDrop;
  }

  num get _baseOneWayPrice {
    switch (widget.serviceType) {
      case 'charter':
        return widget.trip['charter_price'] ?? 0;
      case 'parcel':
        return ((widget.trip['price_per_kg'] ?? 0) * _chargeableWeightKg).round();
      case 'full_cargo':
        final base = (widget.trip['charter_price'] as num? ?? 0);
        return _isDumpTruck ? base * _dumpRitase : base;
      case 'seat':
      default:
        return (widget.trip['price_per_seat'] ?? 0) * _effectiveSeats;
    }
  }

  num get _subtotalBeforeDiscounts =>
      (_isTravelMode && _isReturnTrip) ? _baseOneWayPrice * 2 : _baseOneWayPrice;

  /// Diskon Pulang-Pergi (PP) 12%
  num get _returnTripDiscount =>
      (_isTravelMode && _isReturnTrip)
          ? (_subtotalBeforeDiscounts * 0.12).round()
          : 0;

  /// Diskon Promo Group 4-7 kursi (10%)
  num get _groupPromoDiscount =>
      _hasGroupPromo ? (_subtotalBeforeDiscounts * 0.10).round() : 0;

  /// Hemat Pool-to-Pool (-Rp 15.000 per kursi atau -Rp 40.000 untuk charter)
  num get _poolDiscount {
    if (!_isTravelMode || _isDoorToDoor) return 0;
    final oneWayDisc = _isSeatMode ? (_effectiveSeats * 15000) : 40000;
    return _isReturnTrip ? oneWayDisc * 2 : oneWayDisc;
  }

  num get _multiStopFee => _extraStopCount * 15000;

  num get _loadingServiceFee {
    if (!_isCargoOrParcel) return 0;
    switch (_loadingServiceLevel) {
      case 1:
        return 75000;
      case 2:
        return 175000;
      case 3:
        return 250000;
      default:
        return 0;
    }
  }

  num get _distanceOrTonnageAdjustment {
    final distKm = _estimatedRouteDistanceKm;
    num adj = 0;
    if (distKm != null && distKm > 50 && _isCargoOrParcel) {
      adj += ((distKm - 50) * (_variantSpec.ratePerKm * 0.25)).round();
    }
    if (_isFullCargoNonDump &&
        _computedVolumeM3 > _variantSpec.maxVolumeM3 * 0.75) {
      adj += 50000;
    }
    return adj;
  }

  num get _loyaltySubsidyDiscount {
    if (!_applyLoyaltySubsidy) return 0;
    final corp = CorporateB2BState.instance;
    final base = _subtotalBeforeDiscounts -
        _returnTripDiscount -
        _groupPromoDiscount -
        _poolDiscount +
        _multiStopFee +
        _loadingServiceFee +
        _distanceOrTonnageAdjustment;
    if (base <= 0) return 0;
    final raw = (base * corp.loyaltySubsidyRate).round();
    return raw > corp.loyaltySubsidyCap ? corp.loyaltySubsidyCap : raw;
  }

  num get _totalPrice {
    final raw = _subtotalBeforeDiscounts -
        _returnTripDiscount -
        _groupPromoDiscount -
        _poolDiscount -
        _loyaltySubsidyDiscount +
        _multiStopFee +
        _loadingServiceFee +
        _insuranceFee +
        _distanceOrTonnageAdjustment +
        _driverTip;
    return raw < 0 ? 0 : raw;
  }

  bool get _canUseDp30 =>
      widget.serviceType == 'full_cargo' || widget.serviceType == 'charter';

  num get _dp30Amount => (_totalPrice * 0.30).round();
  num get _remaining70Amount => _totalPrice - _dp30Amount;

  @override
  void initState() {
    super.initState();
    _groupCode =
        'GRP-${DateTime.now().millisecondsSinceEpoch.toString().substring(9)}';
    _poNumberCtrl = TextEditingController(
      text: CorporateB2BState.instance.nextPoNumber(),
    );
    _isInstantBooking = widget.initialInstantMode;
    _isDoorToDoor = !widget.preferPoolService;
    _scheduledDateTime =
        DateTime.tryParse(widget.trip['departure_time']?.toString() ?? '')
                ?.toLocal() ??
            DateTime.now().add(const Duration(hours: 2));
    _returnDateTime = _scheduledDateTime.add(const Duration(days: 2));

    _cabinLayout = CabinSeatPicker.detectLayout(
      vehicleType: _vehicleType,
      vehicleName: _vehicleName,
    );

    final upper = _maxCargoKg > 1.0 ? _maxCargoKg : 1.0;
    _weightKg = _weightKg.clamp(1.0, upper).toDouble();
    _cargoEstTon = (_maxTons * 0.5).clamp(1.0, _maxTons).roundToDouble();

    if (_isSeatMode) {
      _loadOccupiedSeats();
    }
  }

  Future<void> _loadOccupiedSeats() async {
    final tripId = widget.trip['id']?.toString() ?? '';
    if (tripId.isEmpty) return;
    setState(() => _loadingSeats = true);
    try {
      final rows = await _supabase
          .from('orders')
          .select('status, seats_booked, item_description')
          .eq('trip_id', tripId);

      final occupied = <String>{};
      int unlabelledSeats = 0;
      final seatRegex = RegExp(r'Kursi:\s*([A-Z0-9,\s]+)');

      for (final raw in (rows as List<dynamic>)) {
        final o = Map<String, dynamic>.from(raw as Map);
        final st = (o['status'] ?? 'pending').toString().trim().toLowerCase();
        if (st == 'cancelled' || st == 'canceled' || st == 'rejected') continue;
        final desc = (o['item_description'] ?? '').toString();
        final match = seatRegex.firstMatch(desc);
        if (match != null) {
          final codes = match
              .group(1)!
              .split(',')
              .map((e) => e.trim().toUpperCase())
              .where((e) => e.isNotEmpty);
          occupied.addAll(codes);
        } else {
          unlabelledSeats += (o['seats_booked'] as num? ?? 0).toInt();
        }
      }

      final allCodes = CabinSeatPicker.allSeatCodes(_cabinLayout);
      for (final code in allCodes) {
        if (unlabelledSeats <= 0) break;
        if (!occupied.contains(code)) {
          occupied.add(code);
          unlabelledSeats--;
        }
      }

      if (!mounted) return;
      setState(() {
        _occupiedSeats
          ..clear()
          ..addAll(occupied);
        // Auto-pilih 1 kursi tersedia pertama supaya user langsung siap pesan
        if (_selectedSeats.isEmpty) {
          final firstFree = allCodes.firstWhere(
            (c) => !_occupiedSeats.contains(c),
            orElse: () => '',
          );
          if (firstFree.isNotEmpty) _selectedSeats.add(firstFree);
        }
        _loadingSeats = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        if (_selectedSeats.isEmpty) {
          _selectedSeats.add('1A');
        }
        _loadingSeats = false;
      });
    }
  }

  void _toggleSeat(String code) {
    setState(() {
      if (_selectedSeats.contains(code)) {
        if (_selectedSeats.length > 1) {
          _selectedSeats.remove(code);
        }
      } else {
        if (_selectedSeats.length >= _maxSeats) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Maksimal $_maxSeats kursi tersedia pada jadwal ini.'),
            ),
          );
          return;
        }
        _selectedSeats.add(code);
      }
    });
  }

  @override
  void dispose() {
    _itemDescCtrl.dispose();
    _lenCtrl.dispose();
    _widCtrl.dispose();
    _hgtCtrl.dispose();
    _koliCtrl.dispose();
    _splitParty1Ctrl.dispose();
    _splitParty2Ctrl.dispose();
    _poNumberCtrl.dispose();
    _groupNameCtrl.dispose();
    for (final s in _pickupStops) {
      s.dispose();
    }
    for (final s in _dropoffStops) {
      s.dispose();
    }
    super.dispose();
  }

  Future<void> _pickScheduleDateTime({bool isReturn = false}) async {
    final now = DateTime.now();
    final initial = isReturn ? _returnDateTime : _scheduledDateTime;
    final date = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(now) ? now : initial,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 120)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (time == null || !mounted) return;
    setState(() {
      final dt = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      );
      if (isReturn) {
        _returnDateTime = dt;
      } else {
        _scheduledDateTime = dt;
      }
    });
  }

  Future<void> _pickCurrentGpsLocation(int pickupIdx) async {
    setState(() => _locatingPickupIdx = pickupIdx);
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        throw 'Layanan lokasi (GPS) belum aktif di perangkat/browser Anda.';
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        throw 'Izin lokasi ditolak. Aktifkan izin lokasi atau pilih titik di peta.';
      }

      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      );
      final lat = pos.latitude.toStringAsFixed(6);
      final lng = pos.longitude.toStringAsFixed(6);
      final url = 'https://www.google.com/maps/search/?api=1&query=$lat,$lng';
      if (!mounted) return;
      setState(() => _pickupStops[pickupIdx].mapsCtrl.text = url);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Titik GPS berhasil diambil ($lat, $lng).'),
          backgroundColor: AppColors.goGreenDark,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal mengambil lokasi GPS: $e'),
          backgroundColor: AppColors.danger,
        ),
      );
    } finally {
      if (mounted) setState(() => _locatingPickupIdx = null);
    }
  }

  Future<void> _openInteractiveMapPicker({
    required bool isDropoff,
    int stopIndex = 0,
  }) async {
    final ctrl = isDropoff
        ? _dropoffStops[stopIndex].mapsCtrl
        : _pickupStops[stopIndex].mapsCtrl;
    final existing = extractLatLngFromAddress(ctrl.text);
    final picked = await Navigator.of(context).push<LatLng>(
      MaterialPageRoute(
        builder: (_) => MapPickerScreen(
          title: isDropoff
              ? 'Pilih Titik Tujuan ${stopIndex + 1}'
              : 'Pilih Titik Jemput ${stopIndex + 1}',
          isDropoff: isDropoff,
          initialPoint: existing,
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final lat = picked.latitude.toStringAsFixed(6);
    final lng = picked.longitude.toStringAsFixed(6);
    setState(() {
      ctrl.text = 'https://www.google.com/maps/search/?api=1&query=$lat,$lng';
    });
  }

  Future<void> _previewMapsPin(String raw) async {
    final url = buildGoogleMapsUrl(raw);
    if (url.isEmpty) return;
    final uri = Uri.tryParse(url);
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  String get _serviceLabel {
    if (_isDumpTruck) return 'Truk Besar / Dump Truck';
    if (_isFullCargoNonDump) return _variantSpec.title;
    switch (widget.serviceType) {
      case 'charter':
        return 'Charter Mobil Penuh';
      case 'parcel':
        return 'Titip Paket / Koli';
      case 'seat':
      default:
        return 'Travel Penumpang';
    }
  }

  Future<void> _pickCargoPhoto() async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1400,
        imageQuality: 78,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (bytes.lengthInBytes > 5 * 1024 * 1024) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Ukuran foto barang maksimal 5 MB.')),
        );
        return;
      }
      if (!mounted) return;
      setState(() {
        _cargoPhotoBytes = bytes;
        _cargoPhotoName = picked.name;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memilih foto barang: $e')),
      );
    }
  }

  Future<String?> _tryUploadCargoPhoto(String userId) async {
    if (_cargoPhotoBytes == null) return null;
    final rawName = (_cargoPhotoName ?? 'barang.jpg').toLowerCase();
    final ext = rawName.endsWith('.png')
        ? 'png'
        : (rawName.endsWith('.webp') ? 'webp' : 'jpg');
    final mime = ext == 'png'
        ? 'image/png'
        : (ext == 'webp' ? 'image/webp' : 'image/jpeg');
    final path =
        '$userId/cargo_${DateTime.now().millisecondsSinceEpoch}.$ext';

    for (final bucket in const ['cargo_photos', 'stnk_documents']) {
      try {
        await _supabase.storage.from(bucket).uploadBinary(
              path,
              _cargoPhotoBytes!,
              fileOptions: FileOptions(contentType: mime, upsert: false),
            );
        return _supabase.storage.from(bucket).getPublicUrl(path);
      } catch (_) {}
    }
    return null;
  }

  String _loadingLabel() {
    switch (_loadingServiceLevel) {
      case 1:
        return 'Bantu Angkat (+Rp 75rb)';
      case 2:
        return 'Full Service + Packaging (+Rp 175rb)';
      case 3:
        return 'Alat/Forklift (+Rp 250rb)';
      default:
        return _isDumpTruck ? _dumpUnloadMethod : 'Bongkar-Muat Sendiri';
    }
  }

  String _insuranceTierLabel() {
    if (_insuranceTier == 1) return 'Asuransi Elektronik/Sepatu (+Rp 35rb)';
    if (_insuranceTier == 2) return 'Asuransi Kargo Proyek (+Rp 75rb)';
    return 'Asuransi Standar (+Rp 15rb)';
  }

  String _composeStructuredDescription({String? uploadedPhotoUrl}) {
    final extraNote = _itemDescCtrl.text.trim();
    final bookingTag = _isInstantBooking
        ? 'INSTANT'
        : 'TERJADWAL (${formatDepartureTime(_scheduledDateTime.toIso8601String())})';
    final vol = _computedVolumeM3;
    final dimText = vol > 0
        ? '${_lenCtrl.text}×${_widCtrl.text}×${_hgtCtrl.text}cm (${vol.toStringAsFixed(2)} m³, $_koliCount koli, Vol:${_volumetricWeightKg.round()}kg @$_volumetricFactor)'
        : '$_koliCount koli';
    final flagsText = _protectionFlags.isNotEmpty
        ? 'Flag: ${_protectionFlags.join(', ')}'
        : null;
    final insuranceText = _enableInsurance ? _insuranceTierLabel() : null;
    final photoText = uploadedPhotoUrl != null
        ? 'Foto: $uploadedPhotoUrl'
        : (_cargoPhotoBytes != null
            ? 'Foto Terlampir (${_cargoPhotoName ?? 'barang.jpg'})'
            : null);

    final paymentParts = <String>[
      'Bayar: $_paymentMethod',
      if (_paymentMethod == 'Billing Korporat')
        'PO: ${_poNumberCtrl.text.trim().isEmpty ? CorporateB2BState.instance.nextPoNumber() : _poNumberCtrl.text.trim()} (${CorporateB2BState.instance.companyName})',
      if (_loyaltySubsidyDiscount > 0)
        'Subsidi Ongkir (${CorporateB2BState.instance.loyaltyTier}): -${formatRupiah(_loyaltySubsidyDiscount)}',
      if (_canUseDp30 && _enableDp30)
        'DP 30% (${formatRupiah(_dp30Amount)}, Sisa 70%: ${formatRupiah(_remaining70Amount)})',
      if (_enableSplitPayment)
        'Split: $_splitPartyCount pihak (${formatRupiah((_totalPrice / _splitPartyCount).round())}/pihak - ${_splitParty1Ctrl.text.trim()} & ${_splitParty2Ctrl.text.trim()})',
      if (_driverTip > 0) 'Tip Driver: ${formatRupiah(_driverTip)}',
    ];

    if (_isDumpTruck) {
      final parts = <String>[
        '[$bookingTag | Dump Truck | $_specialCargoType]',
        'Material: $_dumpMaterial',
        '$_dumpRitase Rit',
        'Bongkar: ${_loadingLabel()}',
        'Akses: $_dumpRoadAccess',
        ...paymentParts,
        ?insuranceText,
        ?flagsText,
        if (_pickupStops.length > 1 || _dropoffStops.length > 1)
          'Multi-Stop (${_pickupStops.length} muat, ${_dropoffStops.length} bongkar)',
        ?photoText,
        if (extraNote.isNotEmpty) 'Catatan: $extraNote',
      ];
      return parts.join(' | ');
    }
    if (_isFullCargoNonDump) {
      final parts = <String>[
        '[$bookingTag | ${_variantSpec.title} | $_specialCargoType]',
        'Muatan: $_cargoTypeLabel',
        'Aktual ${_cargoEstTon.toStringAsFixed(_cargoEstTon == _cargoEstTon.roundToDouble() ? 0 : 1)} Ton / Tertagih ${formatCargoCapacity(_chargeableWeightKg)}',
        'Dimensi: $dimText',
        'Jasa: ${_loadingLabel()}',
        ...paymentParts,
        ?insuranceText,
        ?flagsText,
        if (_cargoExtras.isNotEmpty) 'Perlengkapan: ${_cargoExtras.join(', ')}',
        if (_pickupStops.length > 1 || _dropoffStops.length > 1)
          'Multi-Stop (${_pickupStops.length} muat, ${_dropoffStops.length} bongkar)',
        ?photoText,
        if (extraNote.isNotEmpty) 'Catatan: $extraNote',
      ];
      return parts.join(' | ');
    }
    if (widget.serviceType == 'parcel') {
      final parts = <String>[
        '[$bookingTag | Paket | $_specialCargoType]',
        _parcelCategory,
        'Aktual ${_weightKg.round()}kg / Vol ${_volumetricWeightKg.round()}kg (Tertagih ${_chargeableWeightKg.round()}kg)',
        'Dimensi: $dimText',
        'Jasa: ${_loadingLabel()}',
        ...paymentParts,
        ?insuranceText,
        ?flagsText,
        ?photoText,
        if (_pickupStops.length > 1 || _dropoffStops.length > 1)
          'Multi-Stop (${_pickupStops.length} muat, ${_dropoffStops.length} bongkar)',
        if (extraNote.isNotEmpty) extraNote,
      ];
      return parts.join(' | ');
    }

    // Travel Penumpang (seat / charter)
    final sortedSeats = _selectedSeats.toList()..sort();
    final layoutLabel =
        _cabinLayout == CabinLayoutType.hiace ? 'HiAce' : 'MPV 2-3-3';
    final baggageList = <String>[
      '$_luggageCount Koper',
      ..._baggageExtras,
    ];
    final parts = <String>[
      '[$bookingTag | ${_isDoorToDoor ? 'Door-to-Door' : 'Pool-to-Pool'}${_isPrivateGroupTravel ? ' | GROUP TRAVEL PRIVAT ($_groupCode: ${_groupNameCtrl.text.trim()})' : ''}]',
      if (_isSeatMode && sortedSeats.isNotEmpty)
        'Kursi: ${sortedSeats.join(', ')} ($layoutLabel)',
      if (_isReturnTrip)
        'PP Pulang: ${formatDepartureTime(_returnDateTime.toIso8601String())} (-12%)',
      if (_hasGroupPromo) 'Promo Group (-10%)',
      'Bagasi: ${baggageList.join(', ')}',
      ...paymentParts,
      if (_isDoorToDoor &&
          (_pickupStops.length > 1 || _dropoffStops.length > 1))
        'Multi-Stop (${_pickupStops.length} jemput, ${_dropoffStops.length} antar)',
      if (_travelNotes.isNotEmpty) _travelNotes.join(', '),
      if (extraNote.isNotEmpty) 'Catatan: $extraNote',
    ];
    return parts.join(' | ');
  }

  Future<void> _submitBooking() async {
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) return;

    if (_isSeatMode && _selectedSeats.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pilih minimal 1 kursi pada denah kabin.')),
      );
      return;
    }

    String finalPickup;
    String finalDropoff;

    if (_isTravelMode && !_isDoorToDoor) {
      finalPickup = '$_originPool (${widget.trip['origin_city'] ?? ''})';
      finalDropoff = '$_destPool (${widget.trip['dest_city'] ?? ''})';
    } else {
      final filledPickups = _pickupStops
          .where((s) => s.addressCtrl.text.trim().isNotEmpty)
          .toList();
      final filledDropoffs = _dropoffStops
          .where((s) => s.addressCtrl.text.trim().isNotEmpty)
          .toList();

      if (filledPickups.isEmpty || filledDropoffs.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Alamat jemput/muat dan minimal 1 alamat tujuan wajib diisi.',
            ),
          ),
        );
        return;
      }

      finalPickup = filledPickups.map((s) {
        final addr = s.addressCtrl.text.trim();
        final m = s.mapsCtrl.text.trim();
        return m.isNotEmpty ? '$addr [Maps: ${buildGoogleMapsUrl(m)}]' : addr;
      }).join(' ; ');

      finalDropoff = filledDropoffs.map((s) {
        final addr = s.addressCtrl.text.trim();
        final m = s.mapsCtrl.text.trim();
        return m.isNotEmpty ? '$addr [Maps: ${buildGoogleMapsUrl(m)}]' : addr;
      }).join(' ; ');
    }

    setState(() => _isSubmitting = true);

    try {
      final int seatsToBook = widget.serviceType == 'charter'
          ? _maxSeats
          : (_isSeatMode ? _effectiveSeats : 0);

      final num cargoToBook = widget.serviceType == 'full_cargo'
          ? (_isFullCargoNonDump
              ? _chargeableWeightKg.clamp(1, _maxCargoKg)
              : (widget.trip['available_cargo_kg'] ?? 100))
          : (widget.serviceType == 'parcel'
              ? _chargeableWeightKg.clamp(1, _maxCargoKg)
              : 0);

      final uploadedPhotoUrl = await _tryUploadCargoPhoto(userId);

      final dynamic rpcResult = await _supabase.rpc('create_partner_booking', params: {
        'p_trip_id': widget.trip['id'],
        'p_customer_id': userId,
        'p_service_type': widget.serviceType,
        'p_seats_booked': seatsToBook,
        'p_cargo_weight_kg': cargoToBook,
        'p_pickup_address': finalPickup,
        'p_dropoff_address': finalDropoff,
        'p_item_description': _composeStructuredDescription(
          uploadedPhotoUrl: uploadedPhotoUrl,
        ),
        'p_total_price': _totalPrice,
        'p_payment_method': _paymentMethod,
      });

      // Beri tahu mitra melalui FCM ketika pesanan masuk / kuota penuh (tutup otomatis)
      try {
        final resMap = rpcResult is Map ? Map<String, dynamic>.from(rpcResult) : const <String, dynamic>{};
        final mitraId = (resMap['mitra_id'] ?? widget.trip['mitra_id'] ?? widget.trip['driver_id'] ?? '').toString();
        final tripFull = resMap['trip_now_full'] == true;
        if (mitraId.isNotEmpty) {
          await _supabase.functions.invoke(
            'send-push',
            body: {
              'recipient_user_id': mitraId,
              'title': tripFull
                  ? 'Kuota Keberangkatan Penuh (Tutup Otomatis)!'
                  : 'Pesanan Baru Masuk ke Keberangkatan Anda',
              'body': tripFull
                  ? 'Kuota rute ${widget.trip['origin_city'] ?? ''} → ${widget.trip['dest_city'] ?? ''} telah penuh (${resMap['terisi'] ?? ''}/${resMap['kapasitas'] ?? ''}). Keberangkatan otomatis ditutup dan siap dijalankan.'
                  : 'Ada pesanan baru (${_serviceLabel}) untuk rute ${widget.trip['origin_city'] ?? ''} → ${widget.trip['dest_city'] ?? ''}. Pembayaran langsung ke Anda ($_paymentMethod).',
              'data': {
                'type': tripFull ? 'trip_quota_full' : 'new_partner_order',
                'trip_id': (widget.trip['id'] ?? '').toString(),
              },
            },
          );
        }
      } catch (_) {}

      if (_paymentMethod == 'Billing Korporat') {
        CorporateB2BState.instance.recordCorporateSpend(_totalPrice);
      }

      if (!mounted) return;
      Navigator.pop(context);
      widget.onSuccess();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Pesanan berhasil diteruskan ke Mitra! Pembayaran dilakukan langsung ke Mitra.',
          ),
          backgroundColor: AppColors.goGreenDark,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final errStr = e.toString();
      final lower = errStr.toLowerCase();
      final friendlyMsg = (lower.contains('penuh') || lower.contains('kuota') || lower.contains('ditutup'))
          ? 'Kuota keberangkatan mitra ini sudah penuh dan ditutup otomatis. Silakan pilih keberangkatan mitra lain.'
          : (lower.contains('verifikasi') || lower.contains('suspend') || lower.contains('kedaluwarsa'))
              ? 'Mitra ini sementara tidak tersedia karena dokumen izin sedang diperbarui/tidak aktif. Silakan pilih mitra terverifikasi lain.'
              : 'Gagal memesan: $errStr';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(friendlyMsg),
          backgroundColor: AppColors.danger,
          duration: const Duration(seconds: 5),
        ),
      );
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final volM3 = _computedVolumeM3;
    final overVolume = _isCargoOrParcel && volM3 > _variantSpec.maxVolumeM3;
    final distKm = _estimatedRouteDistanceKm;

    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 12,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 42,
                height: 4.5,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: AppColors.cardBorder,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),

            Text(
              'Pesan $_serviceLabel',
              style: const TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                const Icon(Icons.route_rounded, size: 16, color: AppColors.goGreen),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${widget.trip['origin_city']} → ${widget.trip['dest_city']}',
                    style: const TextStyle(
                      color: AppColors.goGreenDark,
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // ===== BOOKING INSTANT vs TERJADWAL =====
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: AppColors.inputFill,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setState(() => _isInstantBooking = true),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: BoxDecoration(
                          color: _isInstantBooking
                              ? AppColors.goGreen
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.bolt_rounded,
                              size: 16,
                              color: _isInstantBooking
                                  ? Colors.white
                                  : AppColors.textSecondary,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Instant (Segera)',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 12.5,
                                color: _isInstantBooking
                                    ? Colors.white
                                    : AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setState(() => _isInstantBooking = false),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: BoxDecoration(
                          color: !_isInstantBooking
                              ? AppColors.goBlueDark
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.event_available_rounded,
                              size: 15,
                              color: !_isInstantBooking
                                  ? Colors.white
                                  : AppColors.textSecondary,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Terjadwal',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 12.5,
                                color: !_isInstantBooking
                                    ? Colors.white
                                    : AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            if (!_isInstantBooking)
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                ),
                onPressed: () => _pickScheduleDateTime(),
                icon: const Icon(Icons.calendar_month_rounded, size: 18),
                label: Text(
                  'Berangkat: ${formatDepartureTime(_scheduledDateTime.toIso8601String())}',
                ),
              ),
            const SizedBox(height: 14),

            // =================================================================
            // ===== FITUR TRAVEL PENUMPANG JARAK JAUH =========================
            // =================================================================
            if (_isTravelMode) ...[
              // 1. Sekali Jalan vs Pulang-Pergi (Return Trip Hemat 12%)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _isReturnTrip
                      ? AppColors.goGreenSoft
                      : AppColors.surfaceBg,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: _isReturnTrip
                        ? AppColors.goGreen
                        : AppColors.cardBorder,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.swap_horiz_rounded,
                          color: AppColors.goGreenDark,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Pulang-Pergi (Return Trip)',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13,
                                ),
                              ),
                              Text(
                                'Pesan langsung PP lebih hemat 12%!',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: AppColors.goGreenDark,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Switch(
                          activeThumbColor: AppColors.goGreen,
                          value: _isReturnTrip,
                          onChanged: (v) => setState(() => _isReturnTrip = v),
                        ),
                      ],
                    ),
                    if (_isReturnTrip) ...[
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          backgroundColor: Colors.white,
                          alignment: Alignment.centerLeft,
                        ),
                        onPressed: () => _pickScheduleDateTime(isReturn: true),
                        icon: const Icon(Icons.event_repeat_rounded, size: 18),
                        label: Text(
                          'Jadwal Pulang: ${formatDepartureTime(_returnDateTime.toIso8601String())}',
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 10),

              // 1b. Group Travel Privat (hanya anggota grup yang sama)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _isPrivateGroupTravel
                      ? AppColors.goPurpleSoft
                      : AppColors.surfaceBg,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: _isPrivateGroupTravel
                        ? AppColors.goPurple
                        : AppColors.cardBorder,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.groups_rounded,
                          color: AppColors.goPurple,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Group Travel Privat (Satu Grup)',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13,
                                ),
                              ),
                              Text(
                                'Kabin hanya diisi anggota grup Anda, tanpa penumpang umum.',
                                style: TextStyle(
                                  fontSize: 11.2,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Switch(
                          activeThumbColor: AppColors.goPurple,
                          value: _isPrivateGroupTravel,
                          onChanged: (v) =>
                              setState(() => _isPrivateGroupTravel = v),
                        ),
                      ],
                    ),
                    if (_isPrivateGroupTravel) ...[
                      const SizedBox(height: 8),
                      TextField(
                        controller: _groupNameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Nama Grup / Rombongan',
                          isDense: true,
                          prefixIcon: Icon(Icons.group_work_outlined, size: 18),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Kode Gabung Grup: $_groupCode',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 12.2,
                                color: AppColors.goPurple,
                              ),
                            ),
                          ),
                          TextButton.icon(
                            onPressed: () {
                              Clipboard.setData(ClipboardData(text: _groupCode));
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Kode Grup $_groupCode disalin! Bagikan ke anggota grup Anda.',
                                  ),
                                ),
                              );
                            },
                            icon: const Icon(Icons.copy_rounded, size: 15),
                            label: const Text('Salin Kode'),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 2. Denah Kursi Kabin Otomatis (MPV 2-3-3 atau HiAce)
              if (_isSeatMode) ...[
                if (_loadingSeats)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else
                  CabinSeatPicker(
                    layout: _cabinLayout,
                    vehicleLabel: _vehicleName,
                    selectedSeats: _selectedSeats,
                    occupiedSeats: _occupiedSeats,
                    maxSelectable: _maxSeats,
                    onToggleSeat: _toggleSeat,
                  ),
                const SizedBox(height: 10),

                // Promo Group 4–7 Kursi Banner
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: _hasGroupPromo
                        ? AppColors.goGreenSoft
                        : AppColors.goOrangeSoft,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: (_hasGroupPromo
                              ? AppColors.goGreen
                              : AppColors.goOrange)
                          .withValues(alpha: 0.4),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        _hasGroupPromo
                            ? Icons.celebration_rounded
                            : Icons.local_offer_rounded,
                        size: 18,
                        color: _hasGroupPromo
                            ? AppColors.goGreenDark
                            : AppColors.goOrange,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _hasGroupPromo
                              ? 'Promo Group Aktif! Diskon 10% otomatis diterapkan untuk ${_selectedSeats.length} kursi.'
                              : (_maxSeats >= 4
                                  ? 'Promo Group: pilih ${4 - _selectedSeats.length > 0 ? 4 - _selectedSeats.length : 0} kursi lagi (total 4–7 kursi) untuk diskon 10%!'
                                  : 'Promo Group berlaku untuk pemesanan 4–7 kursi sekaligus (diskon 10%).'),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: _hasGroupPromo
                                ? AppColors.goGreenDark
                                : AppColors.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],

              // 3. Bagasi Penumpang (Jumlah Koper + Gamis / Barang Asrama Included)
              Container(
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: AppColors.surfaceBg,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: AppColors.cardBorder),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Bagasi Penumpang (Cargo Included)',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13,
                              ),
                            ),
                            Text(
                              'Gratis koper & barang asrama/gamis',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                        Row(
                          children: [
                            IconButton.outlined(
                              visualDensity: VisualDensity.compact,
                              onPressed: _luggageCount > 0
                                  ? () => setState(() => _luggageCount--)
                                  : null,
                              icon: const Icon(Icons.remove_rounded, size: 17),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              child: Text(
                                '$_luggageCount Koper',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            IconButton.filled(
                              visualDensity: VisualDensity.compact,
                              onPressed: _luggageCount < 10
                                  ? () => setState(() => _luggageCount++)
                                  : null,
                              icon: const Icon(Icons.add_rounded, size: 17),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        'Gamis / Baju Gantung',
                        'Barang Asrama (Included)',
                        'Dus Oleh-Oleh',
                        'Stroller / Kursi Roda',
                      ].map((item) {
                        final sel = _baggageExtras.contains(item);
                        return FilterChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            item,
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          selected: sel,
                          onSelected: (v) => setState(() {
                            if (v) {
                              _baggageExtras.add(item);
                            } else {
                              _baggageExtras.remove(item);
                            }
                          }),
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 4. Pilihan Pool Resmi vs Door-to-Door (Jemput di Rumah)
              const Text(
                'Opsi Penjemputan & Pengantaran',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: ChoiceChip(
                      label: const Text('Door-to-Door (Rumah)'),
                      selected: _isDoorToDoor,
                      onSelected: (_) => setState(() => _isDoorToDoor = true),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ChoiceChip(
                      label: const Text('Pool Resmi (-Rp 15rb)'),
                      selected: !_isDoorToDoor,
                      onSelected: (_) => setState(() => _isDoorToDoor = false),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              if (!_isDoorToDoor) ...[
                DropdownButtonFormField<String>(
                  initialValue: _originPool,
                  decoration: InputDecoration(
                    labelText:
                        'Pool Keberangkatan (${widget.trip['origin_city']})',
                    prefixIcon: const Icon(
                      Icons.store_mall_directory_rounded,
                      color: AppColors.goGreen,
                    ),
                  ),
                  items: _officialPools
                      .map((p) => DropdownMenuItem(value: p, child: Text(p)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _originPool = v);
                  },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _destPool,
                  decoration: InputDecoration(
                    labelText: 'Pool Tujuan (${widget.trip['dest_city']})',
                    prefixIcon: const Icon(
                      Icons.flag_circle_rounded,
                      color: AppColors.goOrange,
                    ),
                  ),
                  items: _officialPools
                      .map((p) => DropdownMenuItem(value: p, child: Text(p)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _destPool = v);
                  },
                ),
                const SizedBox(height: 12),
              ],
            ],

            // =================================================================
            // ===== MODE DUMP TRUCK / BARANG / PAKET ==========================
            // =================================================================
            if (_isDumpTruck) ...[
              const Text(
                'Jenis Material & Jumlah Ritase',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  'Pasir',
                  'Batu Split / Koral',
                  'Tanah Urug',
                  'TBS Sawit',
                  'Puing / Galian',
                  'Lainnya',
                ].map((mat) {
                  return ChoiceChip(
                    label: Text(mat),
                    selected: _dumpMaterial == mat,
                    onSelected: (_) => setState(() => _dumpMaterial = mat),
                  );
                }).toList(),
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: AppColors.surfaceBg,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.cardBorder),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Jumlah Ritase (Trip)',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          '${formatCargoCapacity(_maxCargoKg)} (${estimateDumpCubic(_maxCargoKg)}) / rit',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        IconButton.outlined(
                          onPressed: _dumpRitase > 1
                              ? () => setState(() => _dumpRitase--)
                              : null,
                          icon: const Icon(Icons.remove_rounded, size: 18),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Text(
                            '$_dumpRitase Rit',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        IconButton.filled(
                          onPressed: _dumpRitase < 20
                              ? () => setState(() => _dumpRitase++)
                              : null,
                          icon: const Icon(Icons.add_rounded, size: 18),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: ['Jalan Aspal', 'Jalan Tanah / Proyek'].map((r) {
                  return ChoiceChip(
                    label: Text(r),
                    selected: _dumpRoadAccess == r,
                    onSelected: (_) => setState(() => _dumpRoadAccess = r),
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
            ],

            if (_isFullCargoNonDump) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.goPurpleSoft,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.local_shipping_rounded,
                      color: AppColors.goPurple,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Sub-Varian ${_variantSpec.title} • ${_variantSpec.subtitle}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.goPurple,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  'Material Bangunan / Besi',
                  'Alat Berat / Mesin',
                  'Palet / Logistik',
                  'Pindahan / Furnitur',
                  'Hasil Bumi / Kayu',
                ].map((c) {
                  return ChoiceChip(
                    label: Text(c),
                    selected: _cargoTypeLabel == c,
                    onSelected: (_) => setState(() => _cargoTypeLabel = c),
                  );
                }).toList(),
              ),
              const SizedBox(height: 10),
              Builder(
                builder: (_) {
                  final maxTonsSafe = _maxTons < 1.5 ? 1.5 : _maxTons;
                  final tonVal = _cargoEstTon.clamp(0.5, maxTonsSafe).toDouble();
                  final tonDivs =
                      ((maxTonsSafe - 0.5) * 2).round().clamp(1, 100);
                  final tonText = tonVal == tonVal.roundToDouble()
                      ? tonVal.toInt().toString()
                      : tonVal.toStringAsFixed(1).replaceAll('.', ',');
                  final maxText = maxTonsSafe == maxTonsSafe.roundToDouble()
                      ? maxTonsSafe.toInt().toString()
                      : maxTonsSafe.toStringAsFixed(1).replaceAll('.', ',');
                  return Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Perkiraan Tonase Muatan',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                          Text(
                            '$tonText Ton / Maks $maxText Ton',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: AppColors.goPurple,
                            ),
                          ),
                        ],
                      ),
                      Slider(
                        activeColor: AppColors.goPurple,
                        value: tonVal,
                        min: 0.5,
                        max: maxTonsSafe,
                        divisions: tonDivs,
                        label: '$tonText Ton',
                        onChanged: (v) => setState(
                          () => _cargoEstTon = (v * 2).round() / 2.0,
                        ),
                      ),
                    ],
                  );
                },
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  'Terpal Penutup',
                  'Tali / Rantai Ikat',
                  'Forklift / Crane',
                ].map((ex) {
                  final sel = _cargoExtras.contains(ex);
                  return FilterChip(
                    label: Text(ex),
                    selected: sel,
                    onSelected: (v) => setState(() {
                      if (v) {
                        _cargoExtras.add(ex);
                      } else {
                        _cargoExtras.remove(ex);
                      }
                    }),
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
            ],

            if (widget.serviceType == 'parcel') ...[
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  'Kardus / Sembako',
                  'Dokumen',
                  'Barang Pecah Belah',
                  'Sparepart',
                ].map((cat) {
                  return ChoiceChip(
                    label: Text(cat),
                    selected: _parcelCategory == cat,
                    onSelected: (_) => setState(() => _parcelCategory = cat),
                  );
                }).toList(),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Berat Barang (Kg)',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    '${_weightKg.toInt()} Kg / Maks ${_maxCargoKg.toInt()} Kg',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: AppColors.goGreenDark,
                    ),
                  ),
                ],
              ),
              Builder(
                builder: (_) {
                  final maxKgSafe = _maxCargoKg < 2.0 ? 2.0 : _maxCargoKg;
                  final kgVal = _weightKg.clamp(1.0, maxKgSafe).toDouble();
                  final kgDivs = (maxKgSafe.floor() - 1).clamp(1, 500);
                  return Slider(
                    activeColor: AppColors.goGreen,
                    value: kgVal,
                    min: 1.0,
                    max: maxKgSafe,
                    divisions: kgDivs,
                    label: '${kgVal.toInt()} Kg',
                    onChanged: (val) =>
                        setState(() => _weightKg = val.roundToDouble()),
                  );
                },
              ),
            ],

            if (_isCargoOrParcel && !_isDumpTruck) ...[
              Container(
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: AppColors.surfaceBg,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: overVolume ? AppColors.danger : AppColors.cardBorder,
                  ),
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
                              Icons.calculate_rounded,
                              size: 16,
                              color: AppColors.goBlueDark,
                            ),
                            SizedBox(width: 6),
                            Text(
                              'Kalkulator Dimensi (P×L×T → m³)',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: overVolume
                                ? AppColors.dangerSoft
                                : AppColors.goGreenSoft,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '${volM3.toStringAsFixed(2)} m³',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: overVolume
                                  ? AppColors.danger
                                  : AppColors.goGreenDark,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _lenCtrl,
                            keyboardType: TextInputType.number,
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                              labelText: 'P (cm)',
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: TextField(
                            controller: _widCtrl,
                            keyboardType: TextInputType.number,
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                              labelText: 'L (cm)',
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: TextField(
                            controller: _hgtCtrl,
                            keyboardType: TextInputType.number,
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                              labelText: 'T (cm)',
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: TextField(
                            controller: _koliCtrl,
                            keyboardType: TextInputType.number,
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                              labelText: 'Koli',
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (overVolume) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Volume ${volM3.toStringAsFixed(2)} m³ melebihi bak ${_variantSpec.title} (${_variantSpec.maxVolumeM3.toInt()} m³).',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.danger,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    // Standar Volumetrik & Berat Aktual vs Volumetrik
                    const Text(
                      'Standar Volumetrik (Berat Aktual vs Dimensi)',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: const [
                        MapEntry(250, '1 m³ = 250 kg (Darat)'),
                        MapEntry(167, '1 m³ = 167 kg (Ekspres)'),
                        MapEntry(333, '1 m³ = 333 kg (Padat)'),
                      ].map((opt) {
                        return ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            opt.value,
                            style: const TextStyle(fontSize: 11),
                          ),
                          selected: _volumetricFactor == opt.key,
                          onSelected: (_) =>
                              setState(() => _volumetricFactor = opt.key),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: _isVolumetricHeavier
                            ? AppColors.goOrangeSoft
                            : AppColors.goGreenSoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        'Aktual: ${formatCargoCapacity(_actualCargoKg)}  •  '
                        'Volumetrik: ${formatCargoCapacity(_volumetricWeightKg)}  →  '
                        'Tertagih: ${formatCargoCapacity(_chargeableWeightKg)}'
                        '${_isVolumetricHeavier ? ' (Volumetrik)' : ' (Aktual)'}',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: _isVolumetricHeavier
                              ? AppColors.goOrange
                              : AppColors.goGreenDark,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],

            if (_isCargoOrParcel) ...[
              // Kargo Khusus Selector
              const Text(
                'Kategori Kargo Khusus',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: const [
                  'Logistik Umum',
                  'Material Proyek (Batu/Pasir/Semen)',
                  'Barang Dapur / Stok Restoran',
                  'Hewan (Pet Cargo)',
                ].map((cat) {
                  return ChoiceChip(
                    label: Text(cat, style: const TextStyle(fontSize: 11.5)),
                    selected: _specialCargoType == cat,
                    onSelected: (_) => setState(() => _specialCargoType = cat),
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),

              // Pilihan Jasa Bongkar-Muat
              const Text(
                'Pilihan Jasa Bongkar-Muat',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  ChoiceChip(
                    label: Text(
                      _isDumpTruck
                          ? 'Tipping Hidrolik (Rp 0)'
                          : 'Bongkar-Muat Sendiri (Rp 0)',
                    ),
                    selected: _loadingServiceLevel == 0,
                    onSelected: (_) => setState(() => _loadingServiceLevel = 0),
                  ),
                  ChoiceChip(
                    label: const Text('Bantu Angkat (+Rp 75rb)'),
                    selected: _loadingServiceLevel == 1,
                    onSelected: (_) => setState(() => _loadingServiceLevel = 1),
                  ),
                  ChoiceChip(
                    label: const Text('Full Service + Packaging (+Rp 175rb)'),
                    selected: _loadingServiceLevel == 2,
                    onSelected: (_) => setState(() => _loadingServiceLevel = 2),
                  ),
                  ChoiceChip(
                    label: const Text('Alat Berat / Forklift (+Rp 250rb)'),
                    selected: _loadingServiceLevel == 3,
                    onSelected: (_) => setState(() => _loadingServiceLevel = 3),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Proteksi Barang (Asuransi Add-on + Fragile Flag)
              Container(
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: _enableInsurance
                      ? AppColors.goBlueSoft
                      : AppColors.surfaceBg,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: _enableInsurance
                        ? AppColors.goBlue
                        : AppColors.cardBorder,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.shield_outlined,
                          size: 19,
                          color: AppColors.goBlueDark,
                        ),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Proteksi Barang & Asuransi',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13,
                                ),
                              ),
                              Text(
                                'Perlindungan kerusakan, fragile, sepatu & elektronik',
                                style: TextStyle(
                                  fontSize: 11.2,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Switch(
                          activeThumbColor: AppColors.goBlue,
                          value: _enableInsurance,
                          onChanged: (v) =>
                              setState(() => _enableInsurance = v),
                        ),
                      ],
                    ),
                    if (_enableInsurance) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: const [
                          MapEntry(0, 'Standar (+Rp 15rb)'),
                          MapEntry(1, 'Sepatu / Elektronik (+Rp 35rb)'),
                          MapEntry(2, 'Kargo Proyek (+Rp 75rb)'),
                        ].map((t) {
                          return ChoiceChip(
                            visualDensity: VisualDensity.compact,
                            label: Text(
                              t.value,
                              style: const TextStyle(fontSize: 11.5),
                            ),
                            selected: _insuranceTier == t.key,
                            onSelected: (_) =>
                                setState(() => _insuranceTier = t.key),
                          );
                        }).toList(),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: const [
                        'FRAGILE',
                        'Elektronik',
                        'Sepatu / Fashion',
                        'Anti Air',
                      ].map((flag) {
                        final sel = _protectionFlags.contains(flag);
                        return FilterChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            flag,
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          selected: sel,
                          onSelected: (v) => setState(() {
                            if (v) {
                              _protectionFlags.add(flag);
                            } else {
                              _protectionFlags.remove(flag);
                            }
                          }),
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // Upload Foto Barang (Validasi Dimensi / Berat)
              Container(
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: _cargoPhotoBytes != null
                      ? AppColors.goGreenSoft
                      : AppColors.surfaceBg,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: _cargoPhotoBytes != null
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
                          _cargoPhotoBytes != null
                              ? Icons.check_circle_rounded
                              : Icons.photo_camera_outlined,
                          size: 18,
                          color: _cargoPhotoBytes != null
                              ? AppColors.goGreenDark
                              : AppColors.goBlueDark,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _cargoPhotoBytes != null
                                ? 'Foto Barang: ${_cargoPhotoName ?? 'terlampir'}'
                                : 'Upload Foto Barang (Validasi Dimensi & Berat)',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 12.5,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    if (_cargoPhotoBytes != null) ...[
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.memory(
                          _cargoPhotoBytes!,
                          height: 120,
                          width: double.infinity,
                          fit: BoxFit.cover,
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _pickCargoPhoto,
                      icon: const Icon(Icons.upload_file_rounded, size: 17),
                      label: Text(
                        _cargoPhotoBytes != null
                            ? 'Ganti Foto Barang'
                            : 'Pilih Foto Barang dari Galeri',
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],

            // Catatan Tambahan
            TextField(
              controller: _itemDescCtrl,
              decoration: InputDecoration(
                labelText: _isCargoTrip
                    ? 'Detail Barang / Catatan Proyek (Opsional)'
                    : 'Catatan Penumpang untuk Sopir (Opsional)',
                prefixIcon: const Icon(Icons.notes_rounded),
              ),
            ),
            const SizedBox(height: 14),

            // =================================================================
            // ===== TITIK JEMPUT & ANTAR FLEKSIBEL (DOOR-TO-DOOR / CARGO) =====
            // =================================================================
            if (!_isTravelMode || _isDoorToDoor) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    _pickupStops.length > 1
                        ? 'Titik Jemput Fleksibel (${_pickupStops.length} Titik)'
                        : (_isCargoTrip
                            ? 'Lokasi Muat / Proyek'
                            : 'Titik Jemput di Rumah'),
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13.5,
                    ),
                  ),
                  if (_pickupStops.length < 5)
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () =>
                          setState(() => _pickupStops.add(_StopEntry())),
                      icon: const Icon(Icons.add_location_alt_rounded, size: 17),
                      label: Text(
                        _isCargoTrip ? '+ Multi-Pickup' : '+ Titik Jemput',
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              // Pilihan Cepat Alamat Favorit (Rumah, Gudang, Toko) untuk Jemput
              _buildFavoriteAddressBar(
                targetCtrl: _pickupStops.first.addressCtrl,
                isPickup: true,
              ),
              const SizedBox(height: 6),
              ...List.generate(_pickupStops.length, (idx) {
                final stop = _pickupStops[idx];
                final hasPin = stop.mapsCtrl.text.trim().isNotEmpty;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceBg,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: AppColors.cardBorder),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: stop.addressCtrl,
                                decoration: InputDecoration(
                                  labelText: _pickupStops.length == 1
                                      ? (_isCargoTrip
                                          ? 'Alamat Lengkap Lokasi Muat'
                                          : 'Alamat Lengkap Rumah / Jemput')
                                      : 'Alamat Titik Jemput ${idx + 1}',
                                  prefixIcon: const Icon(
                                    Icons.my_location_rounded,
                                    color: AppColors.goGreen,
                                  ),
                                  isDense: true,
                                ),
                              ),
                            ),
                            if (_pickupStops.length > 1)
                              IconButton(
                                onPressed: () {
                                  setState(() {
                                    final removed = _pickupStops.removeAt(idx);
                                    removed.dispose();
                                  });
                                },
                                icon: const Icon(
                                  Icons.close_rounded,
                                  color: AppColors.danger,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton.tonalIcon(
                                style: FilledButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                ),
                                onPressed: () => _openInteractiveMapPicker(
                                  isDropoff: false,
                                  stopIndex: idx,
                                ),
                                icon: Icon(
                                  hasPin
                                      ? Icons.check_circle_rounded
                                      : Icons.map_rounded,
                                  size: 16,
                                ),
                                label: Text(
                                  hasPin ? 'Pin Terpasang' : 'Pilih di Peta',
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                ),
                                onPressed: _locatingPickupIdx == idx
                                    ? null
                                    : () => _pickCurrentGpsLocation(idx),
                                icon: _locatingPickupIdx == idx
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.gps_fixed_rounded,
                                        size: 16,
                                      ),
                                label: const Text(
                                  'GPS Saya',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                            ),
                            if (hasPin)
                              IconButton(
                                tooltip: 'Cek di Google Maps',
                                onPressed: () =>
                                    _previewMapsPin(stop.mapsCtrl.text),
                                icon: const Icon(
                                  Icons.open_in_new_rounded,
                                  size: 17,
                                  color: AppColors.goBlueDark,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }),

              const SizedBox(height: 6),

              // Multi-Stop Tujuan / Pengantaran
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    _dropoffStops.length > 1
                        ? 'Rute Tujuan Multi-Stop (${_dropoffStops.length} Titik)'
                        : (_isCargoTrip
                            ? 'Lokasi Bongkar / Tujuan'
                            : 'Alamat Tujuan / Turun'),
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13.5,
                    ),
                  ),
                  if (_dropoffStops.length < 5)
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () =>
                          setState(() => _dropoffStops.add(_StopEntry())),
                      icon: const Icon(Icons.add_location_alt_rounded, size: 17),
                      label: const Text('+ Multi-Stop'),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              // Pilihan Cepat Alamat Favorit (Rumah, Gudang, Toko) untuk Tujuan
              _buildFavoriteAddressBar(
                targetCtrl: _dropoffStops.first.addressCtrl,
                isPickup: false,
              ),
              const SizedBox(height: 6),
              ...List.generate(_dropoffStops.length, (idx) {
                final stop = _dropoffStops[idx];
                final hasPin = stop.mapsCtrl.text.trim().isNotEmpty;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          children: [
                            TextField(
                              controller: stop.addressCtrl,
                              decoration: InputDecoration(
                                labelText: _dropoffStops.length == 1
                                    ? (_isCargoTrip
                                        ? 'Alamat Lengkap Bongkar / Tujuan'
                                        : 'Alamat Lengkap Pengantaran')
                                    : 'Alamat Titik Tujuan ${idx + 1}',
                                prefixIcon: Icon(
                                  Icons.location_on_rounded,
                                  color: idx == 0
                                      ? AppColors.goOrange
                                      : AppColors.goPurple,
                                ),
                                isDense: true,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  foregroundColor: hasPin
                                      ? AppColors.goGreenDark
                                      : AppColors.goOrange,
                                  side: BorderSide(
                                    color: (hasPin
                                            ? AppColors.goGreen
                                            : AppColors.goOrange)
                                        .withValues(alpha: 0.45),
                                  ),
                                ),
                                onPressed: () => _openInteractiveMapPicker(
                                  isDropoff: true,
                                  stopIndex: idx,
                                ),
                                icon: Icon(
                                  hasPin
                                      ? Icons.check_circle_rounded
                                      : Icons.add_location_alt_rounded,
                                  size: 16,
                                ),
                                label: Text(
                                  hasPin
                                      ? 'Pin Peta Tujuan ${idx + 1} Terpasang (Ubah)'
                                      : 'Pilih Titik Tujuan ${idx + 1} di Peta',
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_dropoffStops.length > 1) ...[
                        const SizedBox(width: 4),
                        IconButton(
                          tooltip: 'Hapus Titik',
                          onPressed: () {
                            setState(() {
                              final removed = _dropoffStops.removeAt(idx);
                              removed.dispose();
                            });
                          },
                          icon: const Icon(
                            Icons.close_rounded,
                            color: AppColors.danger,
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              }),
            ],

            const SizedBox(height: 12),

            // ===== METODE PEMBAYARAN, DP 30%, SPLIT PAYMENT & TIP DRIVER =====
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.surfaceBg,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: AppColors.cardBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(
                        Icons.payments_rounded,
                        size: 17,
                        color: AppColors.goGreenDark,
                      ),
                      SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Pembayaran Langsung ke Mitra',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Pembayaran dilakukan langsung ke Mitra/Sopir (Tunai, QRIS atas nama Mitra, atau Rekening Mitra). PT Laju Teknologi Transportasi hanya bertindak sebagai fasilitator teknologi, tidak memegang dana, dan hanya mencatat status "dibayar".',
                    style: TextStyle(
                      fontSize: 11.3,
                      color: AppColors.textSecondary,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      'Tunai',
                      'QRIS Mitra',
                      'Transfer Rekening Mitra',
                      'COD',
                      if (CorporateB2BState.instance.isCorporateAccount)
                        'Billing Korporat',
                    ].map((m) {
                      return ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          m == 'COD' ? 'COD (Bayar di Penerima)' : m,
                          style: const TextStyle(fontSize: 12),
                        ),
                        selected: _paymentMethod == m,
                        onSelected: (_) => setState(() => _paymentMethod = m),
                      );
                    }).toList(),
                  ),
                  if (CorporateB2BState.instance.isCorporateAccount &&
                      _paymentMethod == 'Billing Korporat') ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: AppColors.goBlueSoft,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${CorporateB2BState.instance.companyName} • ${CorporateB2BState.instance.billingCycle}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 12,
                              color: AppColors.goBlueDark,
                            ),
                          ),
                          Text(
                            'Sisa Limit Kredit: ${formatRupiah(CorporateB2BState.instance.remainingCredit)}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _poNumberCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Nomor PO (Purchase Order)',
                              isDense: true,
                              prefixIcon: Icon(Icons.assignment_outlined, size: 18),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ] else if (_paymentMethod == 'QRIS Mitra' ||
                      _paymentMethod == 'Transfer Rekening Mitra') ...[
                    const SizedBox(height: 6),
                    Text(
                      _paymentMethod == 'QRIS Mitra'
                          ? 'Scan kode QRIS atas nama Mitra saat bertemu/serah terima. Aplikasi hanya mencatat status "dibayar".'
                          : 'Transfer langsung ke rekening atas nama Mitra penyedia jasa. Aplikasi tidak menerima transfer tarif perjalanan.',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.goBlueDark,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.goBlueSoft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Text(
                      'Disclaimer Fasilitator: Jasa angkutan diselenggarakan oleh Mitra independen dengan izin terverifikasi. Tanggung jawab keselamatan perjalanan, kecelakaan, serta kerusakan/kehilangan barang berada pada Mitra penyedia jasa sesuai Syarat & Ketentuan.',
                      style: TextStyle(
                        fontSize: 11,
                        color: AppColors.goBlueDark,
                        height: 1.35,
                      ),
                    ),
                  ),

                  // Subsidi Ongkir Pelanggan Setia
                  const Divider(height: 16),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    activeThumbColor: AppColors.goOrange,
                    title: Text(
                      'Subsidi Ongkir (${CorporateB2BState.instance.loyaltyTier})',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 12.8,
                      ),
                    ),
                    subtitle: Text(
                      'Potongan ${(CorporateB2BState.instance.loyaltySubsidyRate * 100).round()}% maks ${formatRupiah(CorporateB2BState.instance.loyaltySubsidyCap)} untuk pelanggan setia',
                      style: const TextStyle(fontSize: 11.2),
                    ),
                    value: _applyLoyaltySubsidy,
                    onChanged: (v) => setState(() => _applyLoyaltySubsidy = v),
                  ),

                  // DP 30% untuk Tronton / Kargo Penuh / Charter
                  if (_canUseDp30) ...[
                    const Divider(height: 18),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      activeThumbColor: AppColors.goPurple,
                      title: const Text(
                        'Skema DP 30% (Tronton / Unit Penuh)',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 12.8,
                        ),
                      ),
                      subtitle: Text(
                        _enableDp30
                            ? 'Bayar DP ${formatRupiah(_dp30Amount)} sekarang, sisa ${formatRupiah(_remaining70Amount)} di jalan/bongkar'
                            : 'Bayar 30% saat booking, pelunasan 70% saat muat/tiba',
                        style: const TextStyle(fontSize: 11.2),
                      ),
                      value: _enableDp30,
                      onChanged: (v) => setState(() => _enableDp30 = v),
                    ),
                  ],

                  // Split Payment B2B
                  const Divider(height: 16),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    activeThumbColor: AppColors.goBlue,
                    title: const Text(
                      'Split Payment (Bagi Biaya B2B)',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 12.8,
                      ),
                    ),
                    subtitle: const Text(
                      'Bagi tagihan ke beberapa pihak (Pengirim / Penerima / Cabang)',
                      style: TextStyle(fontSize: 11.2),
                    ),
                    value: _enableSplitPayment,
                    onChanged: (v) => setState(() => _enableSplitPayment = v),
                  ),
                  if (_enableSplitPayment) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      children: [2, 3, 4].map((n) {
                        return ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          label: Text('$n Pihak'),
                          selected: _splitPartyCount == n,
                          onSelected: (_) =>
                              setState(() => _splitPartyCount = n),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _splitParty1Ctrl,
                            decoration: const InputDecoration(
                              labelText: 'Pihak 1',
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _splitParty2Ctrl,
                            decoration: const InputDecoration(
                              labelText: 'Pihak 2',
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Estimasi per pihak: ${formatRupiah((_totalPrice / _splitPartyCount).round())} × $_splitPartyCount pihak',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: AppColors.goBlueDark,
                      ),
                    ),
                  ],

                  // Tip Driver Opsional
                  const Divider(height: 18),
                  const Text(
                    'Tip untuk Mitra Sopir (Opsional — 100% milik Sopir)',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.2),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: const [0, 10000, 20000, 50000].map((tip) {
                      return ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          tip == 0 ? 'Tanpa Tip' : '+${formatRupiah(tip)}',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        selected: _driverTip == tip,
                        onSelected: (_) => setState(() => _driverTip = tip),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 12),

            // ===== TRANSPARANSI HARGA: BREAKDOWN BIAYA SEBELUM BAYAR (NO HIDDEN FEES) =====
            Container(
              padding: const EdgeInsets.all(15),
              decoration: BoxDecoration(
                color: AppColors.goGreenSoft,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: AppColors.goGreen.withValues(alpha: 0.35),
                ),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.verified_user_rounded,
                        size: 16,
                        color: AppColors.goGreenDark,
                      ),
                      const SizedBox(width: 6),
                      const Expanded(
                        child: Text(
                          'Transparansi Harga • Tanpa Biaya Tersembunyi',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w900,
                            color: AppColors.goGreenDark,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text(
                          'NO HIDDEN FEES',
                          style: TextStyle(
                            fontSize: 9.2,
                            fontWeight: FontWeight.w900,
                            color: AppColors.goGreenDark,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 14),
                  _priceRow(
                    _isTravelMode && _isReturnTrip
                        ? 'Tarif Dasar PP (2× ${_isSeatMode ? '$_effectiveSeats Kursi' : 'Charter'})'
                        : 'Tarif Dasar $_serviceLabel${_isSeatMode ? ' ($_effectiveSeats Kursi)' : ''}',
                    formatRupiah(_subtotalBeforeDiscounts),
                  ),
                  _priceRow(
                    'BBM Armada & Biaya Operasional Rute',
                    'Termasuk (Rp 0)',
                    valueColor: AppColors.goGreenDark,
                  ),
                  _priceRow(
                    'Biaya Layanan Aplikasi (Hidden Fee)',
                    'Rp 0 (Transparan)',
                    valueColor: AppColors.goGreenDark,
                  ),
                  if (_returnTripDiscount > 0)
                    _priceRow(
                      'Diskon Pulang-Pergi (PP -12%)',
                      '-${formatRupiah(_returnTripDiscount)}',
                      valueColor: AppColors.goGreenDark,
                    ),
                  if (_groupPromoDiscount > 0)
                    _priceRow(
                      'Promo Group 4–7 Kursi (-10%)',
                      '-${formatRupiah(_groupPromoDiscount)}',
                      valueColor: AppColors.goGreenDark,
                    ),
                  if (_poolDiscount > 0)
                    _priceRow(
                      'Hemat Pool-to-Pool Resmi',
                      '-${formatRupiah(_poolDiscount)}',
                      valueColor: AppColors.goGreenDark,
                    ),
                  if (_loyaltySubsidyDiscount > 0)
                    _priceRow(
                      'Subsidi Ongkir (${CorporateB2BState.instance.loyaltyTier})',
                      '-${formatRupiah(_loyaltySubsidyDiscount)}',
                      valueColor: AppColors.goOrange,
                    ),
                  if (distKm != null)
                    _priceRow(
                      'Jarak Rute Peta',
                      formatDistanceKm(distKm),
                    ),
                  if (_multiStopFee > 0)
                    _priceRow(
                      'Tambahan Multi-Stop (+$_extraStopCount titik)',
                      formatRupiah(_multiStopFee),
                    ),
                  if (_loadingServiceFee > 0)
                    _priceRow(
                      'Jasa Bongkar-Muat (${_loadingLabel()})',
                      formatRupiah(_loadingServiceFee),
                    ),
                  if (_insuranceFee > 0)
                    _priceRow(
                      _insuranceTierLabel(),
                      formatRupiah(_insuranceFee),
                    ),
                  if (_distanceOrTonnageAdjustment > 0)
                    _priceRow(
                      'Penyesuaian Jarak / Volume',
                      formatRupiah(_distanceOrTonnageAdjustment),
                    ),
                  if (_driverTip > 0)
                    _priceRow(
                      'Tip Mitra Sopir (0% komisi)',
                      formatRupiah(_driverTip),
                      valueColor: AppColors.goGreenDark,
                    ),
                  const Divider(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _canUseDp30 && _enableDp30
                                ? 'DP 30% Sekarang'
                                : 'Estimasi Total Real-Time',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          Text(
                            _canUseDp30 && _enableDp30
                                ? 'Total ${formatRupiah(_totalPrice)} • Sisa ${formatRupiah(_remaining70Amount)}'
                                : 'Metode: $_paymentMethod',
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.goGreenDark,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      Text(
                        formatRupiah(
                          _canUseDp30 && _enableDp30 ? _dp30Amount : _totalPrice,
                        ),
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: AppColors.goGreenDeep,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            FilledButton(
              onPressed: _isSubmitting ? null : _submitBooking,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 16),
              ),
              child: _isSubmitting
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: Colors.white,
                      ),
                    )
                  : Text(
                      _isInstantBooking
                          ? 'Pesan Instant Sekarang'
                          : 'Konfirmasi Booking Terjadwal',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFavoriteAddressBar({
    required TextEditingController targetCtrl,
    required bool isPickup,
  }) {
    final favs = CustomerServiceState.instance.favoriteAddresses;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          ...favs.map((f) {
            final cat = (f['category'] ?? 'Rumah').toString();
            final label = (f['label'] ?? cat).toString();
            final addr = (f['address'] ?? '').toString();
            return Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ActionChip(
                visualDensity: VisualDensity.compact,
                avatar: Icon(
                  cat == 'Gudang'
                      ? Icons.warehouse_rounded
                      : (cat == 'Toko'
                          ? Icons.storefront_rounded
                          : Icons.home_rounded),
                  size: 14,
                  color: AppColors.goGreenDark,
                ),
                label: Text(
                  '$cat: $label',
                  style: const TextStyle(fontSize: 11),
                ),
                onPressed: () {
                  setState(() => targetCtrl.text = addr);
                },
              ),
            );
          }),
          ActionChip(
            visualDensity: VisualDensity.compact,
            avatar: const Icon(
              Icons.bookmark_add_outlined,
              size: 14,
              color: AppColors.goBlueDark,
            ),
            label: const Text(
              '+ Simpan Favorit',
              style: TextStyle(fontSize: 11, color: AppColors.goBlueDark),
            ),
            onPressed: () {
              final cur = targetCtrl.text.trim();
              if (cur.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Ketik alamat terlebih dahulu untuk disimpan.'),
                  ),
                );
                return;
              }
              setState(() {
                CustomerServiceState.instance.addFavoriteAddress(
                  category: _isCargoTrip ? 'Gudang' : 'Rumah',
                  label: isPickup ? 'Jemput Favorit' : 'Tujuan Favorit',
                  address: cur,
                );
              });
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Alamat berhasil disimpan ke Alamat Favorit!'),
                  backgroundColor: AppColors.goGreenDark,
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _priceRow(String label, String value, {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: valueColor ?? AppColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
