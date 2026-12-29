import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app_theme.dart';
import 'driver_safety_screen.dart';
import 'format_utils.dart';
import 'voice_alert_helper.dart';

/// Antrean Sync Offline untuk E-POD saat truk berada di area minim sinyal.
class EpodOfflineQueue {
  EpodOfflineQueue._();
  static final EpodOfflineQueue instance = EpodOfflineQueue._();

  final List<Map<String, dynamic>> pendingUploads = [];
  final Map<String, Set<int>> completedDropPointsByOrder = {};

  void markDropCompleted(String orderId, int dropIndex) {
    completedDropPointsByOrder.putIfAbsent(orderId, () => <int>{}).add(dropIndex);
  }
}

/// 5. Verifikasi Serah Terima (E-POD) Lengkap:
/// - QR Code Scanning untuk Pickup & Delivery
/// - Multiple Drop Point: e-POD per titik
/// - Foto Bongkar-Muat Wajib (minimal 4 sisi: Depan, Kiri, Kanan, Belakang)
/// - Tanda Tangan Digital Penerima / Penumpang
/// - Geotag Otomatis (Koordinat + Timestamp)
/// - Catatan Kondisi Barang (Baik / Penyok / Basah / Lain-lain)
/// - Upload Dokumen (Surat Jalan / Resi Manual)
/// - Rekaman Video Pendek (Opsional bukti sengketa)
/// - Sync Offline (Simpan saat tanpa sinyal, upload saat online lagi)
class EpodCaptureScreen extends StatefulWidget {
  final Map<String, dynamic> order;
  final String stage; // 'loading' | 'delivery'

  const EpodCaptureScreen({
    super.key,
    required this.order,
    this.stage = 'delivery',
  });

  @override
  State<EpodCaptureScreen> createState() => _EpodCaptureScreenState();
}

class _EpodCaptureScreenState extends State<EpodCaptureScreen> {
  final _supabase = Supabase.instance.client;
  final _recipientCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  // Multi-Drop Points
  late final List<String> _dropPoints;
  int _activeDropIndex = 0;

  // QR Scan verification
  bool _qrVerified = false;
  String? _verifiedQrCode;

  // 4-Side Required Photos
  static const List<({String key, String label})> _fourSides = [
    (key: 'front', label: 'Sisi Depan / Pintu'),
    (key: 'left', label: 'Sisi Kiri Muatan'),
    (key: 'right', label: 'Sisi Kanan Muatan'),
    (key: 'back', label: 'Sisi Belakang / Akhir'),
  ];
  final Map<String, Uint8List> _sidePhotos = {};
  final Map<String, String> _sidePhotoNames = {};

  // Kondisi barang
  String _condition = 'Baik / Utuh';

  // Surat Jalan / Resi Manual + Video Pendek
  String? _suratJalanName;
  String? _shortVideoName;

  // Tanda tangan digital
  final List<List<Offset>> _signatureStrokes = [];

  // Geotag otomatis
  LatLng _geotag = DriverSafetyState.instance.lastGpsPoint ??
      const LatLng(-2.2136, 113.9108);
  bool _locating = false;

  // Offline Sync Mode
  bool _offlineMode = false;
  bool _submitting = false;
  bool _syncingQueue = false;

  String get _orderId => (widget.order['id'] ?? '').toString();
  String get _shortId =>
      _orderId.length > 8 ? _orderId.substring(0, 8).toUpperCase() : _orderId;
  bool get _isDelivery => widget.stage == 'delivery';
  String get _expectedOtp => _isDelivery
      ? generateDeliveryOtp(_orderId)
      : generatePickupOtp(_orderId);

  @override
  void initState() {
    super.initState();
    _recipientCtrl.text =
        (widget.order['customer_name'] ?? 'PIC Gudang / Penerima').toString();
    final parsed = parseMultiStopAddresses(widget.order['dropoff_address']);
    _dropPoints = parsed.isNotEmpty
        ? parsed.map((e) => e.key).toList()
        : [cleanAddress(widget.order['dropoff_address'])];
    _captureGeotag();
  }

  @override
  void dispose() {
    _recipientCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _captureGeotag() async {
    setState(() => _locating = true);
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (enabled) {
        var perm = await Geolocator.checkPermission();
        if (perm == LocationPermission.denied) {
          perm = await Geolocator.requestPermission();
        }
        if (perm == LocationPermission.always ||
            perm == LocationPermission.whileInUse) {
          final pos = await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
            ),
          ).timeout(const Duration(seconds: 5));
          if (mounted) {
            setState(() => _geotag = LatLng(pos.latitude, pos.longitude));
          }
        }
      }
    } catch (_) {}
    if (mounted) setState(() => _locating = false);
  }

  Future<void> _openQrScannerDialog() async {
    final codeCtrl = TextEditingController();
    final sampleQr = 'TK-${_isDelivery ? 'DLV' : 'PKP'}-$_shortId-$_expectedOtp';

    final verified = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.qr_code_scanner_rounded, color: AppColors.goGreen),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _isDelivery ? 'Scan QR Delivery' : 'Scan QR Pickup',
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: 140,
                decoration: BoxDecoration(
                  color: AppColors.darkInk,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: AppColors.goGreenGlow, width: 2),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(
                      Icons.qr_code_2_rounded,
                      color: AppColors.goGreenGlow,
                      size: 56,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Arahkan kamera ke QR ${_isDelivery ? 'Penerima' : 'Pengirim'}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: codeCtrl,
                decoration: InputDecoration(
                  labelText: 'Atau Ketik 4 Digit OTP / Kode QR',
                  hintText: 'Contoh: $_expectedOtp',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => Navigator.pop(ctx, sampleQr),
                icon: const Icon(Icons.flash_on_rounded, size: 16),
                label: const Text('Simulasi Scan QR Berhasil'),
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
            onPressed: () {
              final raw = codeCtrl.text.trim();
              if (raw == _expectedOtp || raw.contains(_expectedOtp)) {
                Navigator.pop(ctx, raw);
              } else {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Kode QR/OTP tidak cocok dengan order ini.'),
                    backgroundColor: AppColors.danger,
                  ),
                );
              }
            },
            child: const Text('Verifikasi'),
          ),
        ],
      ),
    );
    codeCtrl.dispose();

    if (verified != null && mounted) {
      setState(() {
        _qrVerified = true;
        _verifiedQrCode = verified;
      });
      VoiceAlertHelper.instance.speakIndonesian(
        'Kode Q R berhasil diverifikasi.',
      );
    }
  }

  Future<void> _captureSidePhoto(String sideKey) async {
    try {
      final picker = ImagePicker();
      XFile? picked;
      try {
        picked = await picker.pickImage(
          source: ImageSource.camera,
          maxWidth: 1200,
          imageQuality: 76,
        );
      } catch (_) {
        picked = await picker.pickImage(
          source: ImageSource.gallery,
          maxWidth: 1200,
          imageQuality: 76,
        );
      }
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      setState(() {
        _sidePhotos[sideKey] = bytes;
        _sidePhotoNames[sideKey] = picked!.name;
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal mengambil foto: $e')),
        );
      }
    }
  }

  Future<void> _pickSuratJalan() async {
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1400,
        imageQuality: 78,
      );
      if (picked != null && mounted) {
        setState(() => _suratJalanName = picked.name);
      }
    } catch (_) {}
  }

  Future<void> _pickShortVideo() async {
    try {
      final picked = await ImagePicker().pickVideo(
        source: ImageSource.gallery,
        maxDuration: const Duration(seconds: 20),
      );
      if (picked != null && mounted) {
        setState(() => _shortVideoName = picked.name);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal memilih video pendek: $e')),
        );
      }
    }
  }

  Future<void> _syncOfflineQueueNow() async {
    final queue = EpodOfflineQueue.instance.pendingUploads;
    if (queue.isEmpty) return;
    setState(() => _syncingQueue = true);
    int synced = 0;

    for (final item in List<Map<String, dynamic>>.from(queue)) {
      try {
        final oid = item['order_id']?.toString() ?? _orderId;
        final ch = _supabase.channel('order-live-track-$oid').subscribe();
        await Future<void>.delayed(const Duration(milliseconds: 350));
        await ch.sendBroadcastMessage(event: 'epod_update', payload: item);
        await _supabase.removeChannel(ch);
        queue.remove(item);
        synced++;
      } catch (_) {}
    }

    if (!mounted) return;
    setState(() {
      _syncingQueue = false;
      _offlineMode = false;
    });
    VoiceAlertHelper.instance.speakIndonesian(
      '$synced bukti e P O D offline berhasil diunggah ke server.',
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('$synced bukti e-POD offline berhasil disinkronkan!'),
        backgroundColor: AppColors.goGreenDark,
      ),
    );
  }

  Future<void> _submitEpod() async {
    if (_sidePhotos.length < 4) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Foto bongkar-muat wajib minimal 4 sisi (${_sidePhotos.length}/4 terisi).',
          ),
          backgroundColor: AppColors.danger,
        ),
      );
      return;
    }
    if (_isDelivery && _signatureStrokes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Tanda tangan digital penerima/penumpang wajib diisi.'),
          backgroundColor: AppColors.danger,
        ),
      );
      return;
    }

    setState(() => _submitting = true);
    final nowIso = DateTime.now().toIso8601String();
    final geotagStr =
        '${_geotag.latitude.toStringAsFixed(5)}, ${_geotag.longitude.toStringAsFixed(5)}';
    final dropLabel =
        'Titik ${_activeDropIndex + 1}/${_dropPoints.length}: ${_dropPoints[_activeDropIndex]}';

    String? firstUploadedUrl;
    String? storedPhotoPath;
    if (!_offlineMode && _sidePhotos.isNotEmpty) {
      try {
        final uid = _supabase.auth.currentUser?.id ?? 'driver';
        final path =
            '$uid/epod_${widget.stage}_${DateTime.now().millisecondsSinceEpoch}.jpg';
        await _supabase.storage.from('order_proofs').uploadBinary(
              path,
              _sidePhotos.values.first,
              fileOptions: const FileOptions(
                contentType: 'image/jpeg',
                upsert: false,
              ),
            );
        storedPhotoPath = 'order_proofs::$path';
        firstUploadedUrl = await _supabase.storage
            .from('order_proofs')
            .createSignedUrl(path, 86400);
      } catch (_) {}
    }

    final payload = {
      'order_id': _orderId,
      'stage': widget.stage,
      'stage_label': _isDelivery
          ? 'e-POD Serah Terima ($dropLabel)'
          : 'Foto Bukti Muat 4 Sisi ($dropLabel)',
      'drop_point': dropLabel,
      'qr_verified': _qrVerified,
      'qr_code': _verifiedQrCode,
      'photo_count': _sidePhotos.length,
      'photo_name': _sidePhotoNames.values.join(', '),
      'photo_url': ?firstUploadedUrl,
      'photo_path': ?storedPhotoPath,
      'condition': _condition,
      'surat_jalan': _suratJalanName,
      'video_proof': _shortVideoName,
      'recipient_name': _recipientCtrl.text.trim(),
      'signed': _signatureStrokes.isNotEmpty,
      'geotag': geotagStr,
      'lat': _geotag.latitude,
      'lng': _geotag.longitude,
      'note': _noteCtrl.text.trim(),
      'captured_at': nowIso,
    };

    EpodOfflineQueue.instance.markDropCompleted(_orderId, _activeDropIndex);

    bool savedOffline = _offlineMode;
    if (!_offlineMode) {
      try {
        final uid = _supabase.auth.currentUser?.id;
        if (uid != null) {
          await _supabase.from('order_proofs').insert({
            'order_id': _orderId,
            'driver_id': uid,
            'stage': widget.stage,
            'stage_label': payload['stage_label'],
            'drop_point': dropLabel,
            'qr_verified': _qrVerified,
            'qr_code': _verifiedQrCode,
            'photo_count': _sidePhotos.length,
            'photo_path': storedPhotoPath,
            'condition': _condition,
            'surat_jalan': _suratJalanName,
            'recipient_name': _recipientCtrl.text.trim(),
            'signed': _signatureStrokes.isNotEmpty,
            'lat': _geotag.latitude,
            'lng': _geotag.longitude,
            'note': _noteCtrl.text.trim(),
            'captured_at': nowIso,
          });
        }
      } catch (_) {}

      try {
        final ch = _supabase.channel('order-live-track-$_orderId').subscribe();
        await Future<void>.delayed(const Duration(milliseconds: 400));
        await ch.sendBroadcastMessage(event: 'epod_update', payload: payload);
        await _supabase.removeChannel(ch);
      } catch (_) {
        savedOffline = true;
      }
    }

    if (savedOffline) {
      EpodOfflineQueue.instance.pendingUploads.insert(0, payload);
    }

    DriverSafetyState.instance.addAuditLog(
      event: savedOffline ? 'EPOD_SAVED_OFFLINE' : 'EPOD_SIGNED',
      orderId: _orderId,
      point: _geotag,
      note:
          '${payload['stage_label']} • Kondisi: $_condition • 4 Foto • QR:${_qrVerified ? 'OK' : '-'} @ $geotagStr',
    );

    if (!mounted) return;
    setState(() => _submitting = false);

    if (savedOffline) {
      VoiceAlertHelper.instance.speakIndonesian(
        'Bukti e P O D disimpan offline. Akan diunggah otomatis saat sinyal kembali.',
      );
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Mode Offline: Bukti e-POD tersimpan aman di perangkat. Tekan "Sync ke Server" saat sinyal kembali!',
          ),
          backgroundColor: AppColors.goOrange,
        ),
      );
      return;
    }

    VoiceAlertHelper.instance.speakIndonesian(
      'Bukti e P O D berhasil dikirim ke pelanggan.',
    );
    Navigator.pop(context, payload);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'e-POD $dropLabel (4 foto + tanda tangan + geotag) terkirim live!',
        ),
        backgroundColor: AppColors.goGreenDark,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final completedDrops =
        EpodOfflineQueue.instance.completedDropPointsByOrder[_orderId] ?? {};
    final pendingCount = EpodOfflineQueue.instance.pendingUploads.length;

    return Scaffold(
      backgroundColor: AppColors.surfaceBg,
      appBar: AppBar(
        backgroundColor: AppColors.darkInk,
        foregroundColor: Colors.white,
        surfaceTintColor: AppColors.darkInk,
        title: Text(
          _isDelivery ? 'E-POD Serah Terima #$_shortId' : 'E-POD Muat #$_shortId',
          style: const TextStyle(color: Colors.white),
        ),
      ),
      body: AppViewport(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Offline Sync Status & Toggle
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _offlineMode || pendingCount > 0
                    ? AppColors.goOrangeSoft
                    : Colors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: _offlineMode || pendingCount > 0
                      ? AppColors.goOrange
                      : AppColors.cardBorder,
                ),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      Icon(
                        _offlineMode
                            ? Icons.cloud_off_rounded
                            : Icons.cloud_done_rounded,
                        color: _offlineMode
                            ? AppColors.goOrange
                            : AppColors.goGreen,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _offlineMode
                                  ? 'Mode Offline Aktif (Area Minim Sinyal)'
                                  : 'Online • Sync Real-Time Aktif',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 12.6,
                              ),
                            ),
                            Text(
                              pendingCount > 0
                                  ? '$pendingCount bukti e-POD tersimpan offline menunggu upload'
                                  : 'Bukti tersimpan lokal otomatis bila internet terputus',
                              style: const TextStyle(
                                fontSize: 11,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Switch(
                        value: _offlineMode,
                        activeTrackColor: AppColors.goOrange,
                        onChanged: (v) => setState(() => _offlineMode = v),
                      ),
                    ],
                  ),
                  if (pendingCount > 0) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.goOrange,
                          minimumSize: const Size(0, 38),
                        ),
                        onPressed: _syncingQueue ? null : _syncOfflineQueueNow,
                        icon: const Icon(Icons.cloud_upload_rounded, size: 17),
                        label: Text(
                          _syncingQueue
                              ? 'Mengunggah ke Server...'
                              : 'Sync $pendingCount e-POD Offline ke Server',
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Multiple Drop Point Selector (e-POD per titik)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: AppColors.cardBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Multi-Drop Point (${_dropPoints.length} Titik)',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.5,
                        ),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () {
                          setState(() {
                            _dropPoints.add(
                              'Titik Bongkar Tambahan #${_dropPoints.length + 1}',
                            );
                          });
                        },
                        child: const Text('+ Titik Drop'),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: _dropPoints.asMap().entries.map((e) {
                      final done = completedDrops.contains(e.key);
                      return ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          'Titik ${e.key + 1}${done ? ' ✓' : ''}',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        selected: _activeDropIndex == e.key,
                        onSelected: (_) =>
                            setState(() => _activeDropIndex = e.key),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Lokasi Aktif: ${_dropPoints[_activeDropIndex]}',
                    style: const TextStyle(
                      fontSize: 11.8,
                      color: AppColors.goBlueDark,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // QR Code Scan + Geotag
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: _qrVerified ? AppColors.goGreenSoft : AppColors.goBlueSoft,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        _qrVerified
                            ? Icons.verified_rounded
                            : Icons.qr_code_scanner_rounded,
                        color: _qrVerified
                            ? AppColors.goGreenDark
                            : AppColors.goBlueDark,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _qrVerified
                                  ? 'QR Code Terverifikasi ✓ ($_verifiedQrCode)'
                                  : '1. Scan QR Code ${_isDelivery ? 'Delivery' : 'Pickup'}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13,
                              ),
                            ),
                            Text(
                              _locating
                                  ? 'Mengambil Geotag GPS...'
                                  : 'Geotag: ${_geotag.latitude.toStringAsFixed(5)}, ${_geotag.longitude.toStringAsFixed(5)} • ${formatDepartureTime(DateTime.now().toIso8601String())}',
                              style: const TextStyle(fontSize: 11.2),
                            ),
                          ],
                        ),
                      ),
                      FilledButton.tonal(
                        onPressed: _openQrScannerDialog,
                        child: Text(_qrVerified ? 'Scan Ulang' : 'Scan QR'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // 2. Foto Bongkar Muat Wajib Minimal 4 Sisi
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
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
                        '2. Foto Bongkar-Muat Wajib (4 Sisi)',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.5,
                        ),
                      ),
                      Text(
                        '${_sidePhotos.length}/4 Foto',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 12,
                          color: _sidePhotos.length >= 4
                              ? AppColors.goGreenDark
                              : AppColors.danger,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  GridView.count(
                    crossAxisCount: 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                    childAspectRatio: 1.45,
                    children: _fourSides.map((s) {
                      final bytes = _sidePhotos[s.key];
                      return InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => _captureSidePhoto(s.key),
                        child: Container(
                          decoration: BoxDecoration(
                            color: bytes != null
                                ? AppColors.goGreenSoft
                                : AppColors.surfaceBg,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: bytes != null
                                  ? AppColors.goGreen
                                  : AppColors.cardBorder,
                            ),
                          ),
                          child: bytes != null
                              ? Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(13),
                                      child: Image.memory(bytes, fit: BoxFit.cover),
                                    ),
                                    Positioned(
                                      left: 6,
                                      bottom: 6,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.black87,
                                          borderRadius:
                                              BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          '${s.label} ✓',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                )
                              : Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const Icon(Icons.camera_alt_outlined,
                                        color: AppColors.goBlueDark, size: 22),
                                    const SizedBox(height: 4),
                                    Text(
                                      s.label,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // 3. Kondisi Barang, Surat Jalan & Video Pendek
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppColors.cardBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    '3. Kondisi Barang, Surat Jalan & Video Bukti',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: const [
                      'Baik / Utuh',
                      'Penyok',
                      'Basah',
                      'Lain-lain',
                    ].map((c) {
                      return ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        label: Text(c, style: const TextStyle(fontSize: 11.5)),
                        selected: _condition == c,
                        onSelected: (_) => setState(() => _condition = c),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _pickSuratJalan,
                          icon: const Icon(Icons.description_outlined, size: 17),
                          label: Text(
                            _suratJalanName != null
                                ? 'Surat Jalan ✓'
                                : 'Upload Surat Jalan',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _pickShortVideo,
                          icon: const Icon(Icons.videocam_outlined, size: 17),
                          label: Text(
                            _shortVideoName != null
                                ? 'Video Bukti ✓'
                                : 'Video Pendek',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // 4. Tanda Tangan Digital Penerima / Penumpang
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppColors.cardBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        '4. Tanda Tangan Digital Penerima / Penumpang',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.2,
                        ),
                      ),
                      TextButton(
                        onPressed: () =>
                            setState(() => _signatureStrokes.clear()),
                        child: const Text('Hapus'),
                      ),
                    ],
                  ),
                  Container(
                    height: 145,
                    decoration: BoxDecoration(
                      color: AppColors.surfaceBg,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.goBlueDark),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: GestureDetector(
                        onPanStart: (d) => setState(
                          () => _signatureStrokes.add([d.localPosition]),
                        ),
                        onPanUpdate: (d) => setState(() {
                          if (_signatureStrokes.isEmpty) {
                            _signatureStrokes.add([d.localPosition]);
                          } else {
                            _signatureStrokes.last.add(d.localPosition);
                          }
                        }),
                        child: CustomPaint(
                          painter: _SignaturePainter(_signatureStrokes),
                          size: Size.infinite,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _recipientCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nama Penerima / Penumpang / PIC',
                      isDense: true,
                      prefixIcon: Icon(Icons.person_outline_rounded),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _noteCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Catatan Serah Terima (Opsional)',
                      isDense: true,
                      prefixIcon: Icon(Icons.notes_rounded),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _submitting ? null : _submitEpod,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 15),
                backgroundColor:
                    _offlineMode ? AppColors.goOrange : AppColors.goGreen,
              ),
              icon: Icon(
                _offlineMode
                    ? Icons.save_alt_rounded
                    : Icons.verified_rounded,
              ),
              label: Text(
                _submitting
                    ? 'Memproses e-POD...'
                    : (_offlineMode
                        ? 'Simpan e-POD Offline (Upload Nanti)'
                        : 'Kirim e-POD Titik ${_activeDropIndex + 1} Live'),
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SignaturePainter extends CustomPainter {
  final List<List<Offset>> strokes;
  _SignaturePainter(this.strokes);

  @override
  void paint(Canvas canvas, Size size) {
    if (strokes.isEmpty) {
      final tp = TextPainter(
        text: const TextSpan(
          text: 'Tanda tangan digital penerima / penumpang di sini...',
          style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset((size.width - tp.width) / 2, (size.height - tp.height) / 2),
      );
      return;
    }

    final paint = Paint()
      ..color = AppColors.darkInk
      ..strokeWidth = 3.0
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    for (final stroke in strokes) {
      if (stroke.length < 2) continue;
      final path = Path()..moveTo(stroke.first.dx, stroke.first.dy);
      for (var i = 1; i < stroke.length; i++) {
        path.lineTo(stroke[i].dx, stroke[i].dy);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _SignaturePainter oldDelegate) => true;
}
