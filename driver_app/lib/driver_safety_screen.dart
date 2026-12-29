import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher/url_launcher.dart';
import 'app_theme.dart';
import 'format_utils.dart';

/// State bersama untuk Safety Moda Besar:
/// - Log perjalanan driver (untuk audit)
/// - Telemetri GPS real-time tiap 30 detik
/// - Status dokumen verifikasi (KTP, SIM, STNK, Uji KIR)
/// - Riwayat SOS / Panic Button
class DriverSafetyState {
  DriverSafetyState._();
  static final DriverSafetyState instance = DriverSafetyState._();

  final List<Map<String, dynamic>> auditLogs = [
    {
      'id': 'AUD-001',
      'event': 'SHIFT_INIT',
      'note': 'Sistem Safety & Audit Perjalanan aktif (Telemetri GPS 30 detik).',
      'lat': -2.2136,
      'lng': 113.9108,
      'speed_kmh': 0.0,
      'timestamp': DateTime.now().toIso8601String(),
    },
  ];

  /// Key = plate_number (uppercase) -> {ktp_number, sim_number, kir_number, kir_expiry, ktp_photo, sim_photo, kir_photo}
  final Map<String, Map<String, dynamic>> vehicleDocs = {};

  final List<Map<String, dynamic>> sosHistory = [];

  LatLng? lastGpsPoint;
  DateTime? lastGpsPingAt;
  int gpsPingCount = 0;

  void addAuditLog({
    required String event,
    required String note,
    LatLng? point,
    double? speedKmh,
    String? orderId,
  }) {
    final now = DateTime.now();
    final pt = point ?? lastGpsPoint;
    final entry = {
      'id': 'AUD-${now.millisecondsSinceEpoch.toString().substring(8)}',
      'event': event,
      'note': note,
      if (orderId != null && orderId.isNotEmpty) 'order_id': orderId,
      if (pt != null) 'lat': pt.latitude,
      if (pt != null) 'lng': pt.longitude,
      'speed_kmh': speedKmh ?? 0.0,
      'timestamp': now.toIso8601String(),
    };
    auditLogs.insert(0, entry);
    if (auditLogs.length > 200) {
      auditLogs.removeRange(200, auditLogs.length);
    }

    // Optional server persistence (fallback aman bila tabel belum dibuat)
    try {
      final uid = Supabase.instance.client.auth.currentUser?.id;
      if (uid != null) {
        Supabase.instance.client.from('driver_audit_logs').insert({
          'driver_id': uid,
          'event_type': event,
          'note': note,
          'order_id': orderId,
          'lat': pt?.latitude,
          'lng': pt?.longitude,
          'speed_kmh': speedKmh ?? 0.0,
        }).then((_) {}, onError: (_) {});
      }
    } catch (_) {}
  }

  void recordGpsPing(LatLng pt, {double speedKmh = 0, String? contextLabel}) {
    lastGpsPoint = pt;
    lastGpsPingAt = DateTime.now();
    gpsPingCount++;
    addAuditLog(
      event: 'GPS_PING_30S',
      note:
          'Ping GPS #${gpsPingCount.toString().padLeft(3, '0')}${contextLabel != null ? ' ($contextLabel)' : ''} • ${pt.latitude.toStringAsFixed(5)}, ${pt.longitude.toStringAsFixed(5)}',
      point: pt,
      speedKmh: speedKmh,
    );
  }

  void saveVehicleDocs({
    required String plateNumber,
    required String ktpNumber,
    required String simNumber,
    required String stnkNumber,
    required String kirNumber,
    required String kirExpiry,
    String? ktpPhotoName,
    String? simPhotoName,
    String? kirPhotoName,
  }) {
    final key = plateNumber.trim().toUpperCase();
    vehicleDocs[key] = {
      'ktp_number': ktpNumber.trim(),
      'sim_number': simNumber.trim(),
      'stnk_number': stnkNumber.trim(),
      'kir_number': kirNumber.trim(),
      'kir_expiry': kirExpiry.trim(),
      'ktp_photo': ?ktpPhotoName,
      'sim_photo': ?simPhotoName,
      'kir_photo': ?kirPhotoName,
      'updated_at': DateTime.now().toIso8601String(),
    };
    addAuditLog(
      event: 'VEHICLE_VERIFICATION',
      note:
          'Dokumen armada $key diperbarui (KTP: ${ktpNumber.isNotEmpty ? 'OK' : '-'}, SIM: ${simNumber.isNotEmpty ? 'OK' : '-'}, KIR: ${kirNumber.isNotEmpty ? kirNumber : '-'})',
    );
  }

  Map<String, dynamic> docsForVehicle(Map<String, dynamic> v) {
    final plate = (v['plate_number'] ?? '').toString().trim().toUpperCase();
    final saved = vehicleDocs[plate] ?? const <String, dynamic>{};
    final rawStnk = (v['stnk_number'] ?? '').toString();
    final rawSim = (v['sim_number'] ?? '').toString();

    // Cek apakah nomor KIR / KTP disisipkan saat pendaftaran kendaraan
    final kirMatch = RegExp(r'KIR:([^|]+)').firstMatch(rawStnk);
    final ktpMatch = RegExp(r'KTP:([^|]+)').firstMatch(rawSim);

    return {
      'ktp_number': (saved['ktp_number'] ?? ktpMatch?.group(1) ?? '').toString().trim(),
      'sim_number': (saved['sim_number'] ?? rawSim.split('|').first).toString().trim(),
      'stnk_number': (saved['stnk_number'] ?? rawStnk.split('|').first).toString().trim(),
      'kir_number': (saved['kir_number'] ?? kirMatch?.group(1) ?? '').toString().trim(),
      'kir_expiry': (saved['kir_expiry'] ?? '').toString().trim(),
      'ktp_photo': saved['ktp_photo'],
      'sim_photo': saved['sim_photo'],
      'kir_photo': saved['kir_photo'],
    };
  }
}

/// Layar Pusat Safety & Audit Mitra:
/// 1. Panic Button / SOS Darurat + Status GPS Real-Time Tiap 30 Detik
/// 2. Verifikasi Kendaraan (KTP, SIM, STNK, Wajib Uji KIR untuk Tronton)
/// 3. Log Perjalanan Driver (Audit Trail + Ekspor CSV)
class DriverSafetyScreen extends StatefulWidget {
  final int initialTab;
  final List<dynamic> vehicles;
  final bool isGps30sActive;
  final VoidCallback? onTriggerManualPing;

  const DriverSafetyScreen({
    super.key,
    this.initialTab = 0,
    required this.vehicles,
    this.isGps30sActive = true,
    this.onTriggerManualPing,
  });

  @override
  State<DriverSafetyScreen> createState() => _DriverSafetyScreenState();
}

class _DriverSafetyScreenState extends State<DriverSafetyScreen>
    with SingleTickerProviderStateMixin {
  final _supabase = Supabase.instance.client;
  final _safety = DriverSafetyState.instance;
  late final TabController _tabController;

  String _sosCategory = 'Kecelakaan / Rem Blong';
  final _sosNoteCtrl = TextEditingController();
  bool _sendingSos = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 2),
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    _sosNoteCtrl.dispose();
    super.dispose();
  }

  Future<void> _triggerDriverSos() async {
    setState(() => _sendingSos = true);
    final pt = _safety.lastGpsPoint ?? const LatLng(-2.2136, 113.9108);
    final sosId =
        'SOS-${DateTime.now().millisecondsSinceEpoch.toString().substring(8)}';
    final uid = _supabase.auth.currentUser?.id ?? 'driver';
    final mapsUrl =
        'https://www.google.com/maps/search/?api=1&query=${pt.latitude.toStringAsFixed(5)},${pt.longitude.toStringAsFixed(5)}';

    final payload = {
      'id': sosId,
      'sender_role': 'driver',
      'sender_id': uid,
      'category': _sosCategory,
      'note': _sosNoteCtrl.text.trim(),
      'lat': pt.latitude,
      'lng': pt.longitude,
      'maps_url': mapsUrl,
      'created_at': DateTime.now().toIso8601String(),
    };

    try {
      final ch = _supabase.channel('safety-sos-alerts');
      final ready = Completer<void>();
      ch.subscribe((status, [_]) {
        if (status == RealtimeSubscribeStatus.subscribed && !ready.isCompleted) {
          ready.complete();
        }
      });
      await ready.future.timeout(const Duration(seconds: 2), onTimeout: () {});
      await ch.sendBroadcastMessage(event: 'sos_alert', payload: payload);
      await _supabase.removeChannel(ch);
    } catch (_) {}

    try {
      await _supabase.from('sos_alerts').insert(payload);
    } catch (_) {}

    _safety.sosHistory.insert(0, payload);
    _safety.addAuditLog(
      event: 'SOS_TRIGGERED',
      note:
          'PANIC BUTTON AKTIF ($sosId): $_sosCategory${_sosNoteCtrl.text.trim().isNotEmpty ? ' - ${_sosNoteCtrl.text.trim()}' : ''}',
      point: pt,
    );

    if (!mounted) return;
    setState(() => _sendingSos = false);

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.emergency_rounded, color: AppColors.danger),
            SizedBox(width: 8),
            Expanded(child: Text('Sinyal SOS Terkirim!')),
          ],
        ),
        content: Text(
          'Kode Darurat #$sosId telah dikirim ke Pusat Keamanan & Tim Operasional beserta koordinat GPS (${pt.latitude.toStringAsFixed(5)}, ${pt.longitude.toStringAsFixed(5)}).\n\nKirim juga lokasi darurat ke WhatsApp Tim Tanggap Darurat?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Tutup'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () {
              Navigator.pop(ctx);
              _launchExternal(
                'https://wa.me/6281200008899?text=${Uri.encodeComponent('*DARURAT SOS MITRA [$sosId]*\nKondisi: $_sosCategory\nCatatan: ${_sosNoteCtrl.text.trim()}\nLokasi GPS: $mapsUrl')}',
              );
            },
            icon: const Icon(Icons.chat_rounded, size: 17),
            label: const Text('Kirim WA Darurat'),
          ),
        ],
      ),
    );
  }

  Future<void> _launchExternal(String url) async {
    final uri = Uri.tryParse(url);
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _showUpdateDocsDialog(Map<String, dynamic> v) async {
    final plate = (v['plate_number'] ?? '-').toString();
    final vType = (v['vehicle_type'] ?? 'mpv').toString().toLowerCase();
    final isTronton = vType == 'flatbed_truck';
    final docs = _safety.docsForVehicle(v);

    final ktpCtrl = TextEditingController(text: docs['ktp_number'].toString());
    final simCtrl = TextEditingController(text: docs['sim_number'].toString());
    final stnkCtrl = TextEditingController(text: docs['stnk_number'].toString());
    final kirCtrl = TextEditingController(text: docs['kir_number'].toString());
    final kirExpCtrl = TextEditingController(
      text: docs['kir_expiry'].toString().isEmpty
          ? '12/2027'
          : docs['kir_expiry'].toString(),
    );
    String? ktpFile = docs['ktp_photo']?.toString();
    String? simFile = docs['sim_photo']?.toString();
    String? kirFile = docs['kir_photo']?.toString();

    Future<String?> pickDocName() async {
      try {
        final picked = await ImagePicker().pickImage(
          source: ImageSource.gallery,
          maxWidth: 1400,
          imageQuality: 75,
        );
        return picked?.name;
      } catch (_) {
        return null;
      }
    }

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text('Verifikasi Dokumen • $plate'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (isTronton)
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.dangerSoft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Text(
                      'Armada Tronton WAJIB memiliki Uji KIR (BLU-e) aktif dan SIM B2 Umum.',
                      style: TextStyle(
                        fontSize: 11.8,
                        fontWeight: FontWeight.w800,
                        color: AppColors.danger,
                      ),
                    ),
                  ),
                TextField(
                  controller: ktpCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Nomor NIK KTP Sopir (Wajib)',
                    prefixIcon: Icon(Icons.badge_outlined),
                  ),
                ),
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  onPressed: () async {
                    final n = await pickDocName();
                    if (n != null) setD(() => ktpFile = n);
                  },
                  icon: const Icon(Icons.upload_file_rounded, size: 16),
                  label: Text(ktpFile != null ? 'Foto KTP: $ktpFile' : 'Upload Foto KTP'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: simCtrl,
                  decoration: InputDecoration(
                    labelText: isTronton
                        ? 'Nomor SIM B2 Umum (Wajib Tronton)'
                        : 'Nomor SIM (A / B1 / B2)',
                    prefixIcon: const Icon(Icons.credit_card_rounded),
                  ),
                ),
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  onPressed: () async {
                    final n = await pickDocName();
                    if (n != null) setD(() => simFile = n);
                  },
                  icon: const Icon(Icons.upload_file_rounded, size: 16),
                  label: Text(simFile != null ? 'Foto SIM: $simFile' : 'Upload Foto SIM'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: stnkCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nomor STNK Kendaraan',
                    prefixIcon: Icon(Icons.description_outlined),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: kirCtrl,
                  decoration: InputDecoration(
                    labelText: isTronton
                        ? 'Nomor Uji KIR / BLU-e (WAJIB Tronton)'
                        : 'Nomor Uji KIR / BLU-e (Untuk Truk / Pick Up)',
                    hintText: 'Contoh: KIR-KH-2026-08812',
                    prefixIcon: const Icon(Icons.verified_outlined),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: kirExpCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Masa Berlaku Uji KIR (MM/YYYY)',
                    prefixIcon: Icon(Icons.event_available_outlined),
                  ),
                ),
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  onPressed: () async {
                    final n = await pickDocName();
                    if (n != null) setD(() => kirFile = n);
                  },
                  icon: const Icon(Icons.upload_file_rounded, size: 16),
                  label: Text(
                    kirFile != null
                        ? 'Foto Uji KIR: $kirFile'
                        : 'Upload Foto Buku / Kartu Uji KIR',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () {
                if (ktpCtrl.text.trim().isEmpty || simCtrl.text.trim().isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Nomor KTP dan SIM wajib diisi.'),
                    ),
                  );
                  return;
                }
                if (isTronton && kirCtrl.text.trim().isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Untuk armada Tronton, nomor Uji KIR WAJIB diisi!',
                      ),
                      backgroundColor: AppColors.danger,
                    ),
                  );
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: const Text('Simpan Verifikasi'),
            ),
          ],
        ),
      ),
    );

    if (saved == true && mounted) {
      setState(() {
        _safety.saveVehicleDocs(
          plateNumber: plate,
          ktpNumber: ktpCtrl.text,
          simNumber: simCtrl.text,
          stnkNumber: stnkCtrl.text,
          kirNumber: kirCtrl.text,
          kirExpiry: kirExpCtrl.text,
          ktpPhotoName: ktpFile,
          simPhotoName: simFile,
          kirPhotoName: kirFile,
        );
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Dokumen Safety armada $plate berhasil diverifikasi!'),
          backgroundColor: AppColors.goGreenDark,
        ),
      );
    }

    ktpCtrl.dispose();
    simCtrl.dispose();
    stnkCtrl.dispose();
    kirCtrl.dispose();
    kirExpCtrl.dispose();
  }

  void _copyAuditCsv() {
    final buf = StringBuffer('id,timestamp,event,lat,lng,speed_kmh,note\n');
    for (final row in _safety.auditLogs) {
      final cleanNote = (row['note'] ?? '').toString().replaceAll(',', ';');
      buf.writeln(
        '${row['id']},${row['timestamp']},${row['event']},${row['lat'] ?? ''},${row['lng'] ?? ''},${row['speed_kmh'] ?? 0},"$cleanNote"',
      );
    }
    Clipboard.setData(ClipboardData(text: buf.toString()));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '${_safety.auditLogs.length} baris Log Audit Perjalanan disalin (format CSV).',
        ),
        backgroundColor: AppColors.goGreenDark,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surfaceBg,
      appBar: AppBar(
        backgroundColor: AppColors.darkInk,
        foregroundColor: Colors.white,
        surfaceTintColor: AppColors.darkInk,
        title: const Text(
          'Safety, SOS & Audit Armada',
          style: TextStyle(color: Colors.white),
        ),
        bottom: TabBar(
          controller: _tabController,
          labelColor: AppColors.goGreenGlow,
          unselectedLabelColor: Colors.white70,
          indicatorColor: AppColors.goGreenGlow,
          tabs: const [
            Tab(text: 'SOS & GPS 30s'),
            Tab(text: 'KTP/SIM/KIR'),
            Tab(text: 'Log Audit'),
          ],
        ),
      ),
      body: AppViewport(
        child: TabBarView(
          controller: _tabController,
          children: [
            _buildSosAndGpsTab(),
            _buildVehicleComplianceTab(),
            _buildAuditLogTab(),
          ],
        ),
      ),
    );
  }

  // ==================== TAB 1: SOS & GPS REAL-TIME 30 DETIK ====================
  Widget _buildSosAndGpsTab() {
    final pt = _safety.lastGpsPoint;
    final lastAt = _safety.lastGpsPingAt;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Panic Button Card
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF991B1B), AppColors.danger],
            ),
            borderRadius: BorderRadius.circular(24),
            boxShadow: softCardShadow(AppColors.danger),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Row(
                children: [
                  Icon(Icons.emergency_rounded, color: Colors.white, size: 28),
                  SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'PANIC BUTTON / SOS DARURAT',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w900,
                            fontSize: 15.5,
                          ),
                        ),
                        Text(
                          'Kirim sinyal darurat + koordinat GPS ke Pusat Keamanan secara instan.',
                          style: TextStyle(color: Colors.white70, fontSize: 11.8),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: const [
                  'Kecelakaan / Rem Blong',
                  'Tindak Kejahatan / Begal',
                  'Armada Mogok / Jalan Rusak',
                  'Darurat Medis',
                ].map((cat) {
                  final sel = _sosCategory == cat;
                  return ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    backgroundColor: Colors.white.withValues(alpha: 0.16),
                    selectedColor: Colors.white,
                    label: Text(
                      cat,
                      style: TextStyle(
                        fontSize: 11.2,
                        fontWeight: FontWeight.w800,
                        color: sel ? AppColors.danger : Colors.white,
                      ),
                    ),
                    selected: sel,
                    onSelected: (_) => setState(() => _sosCategory = cat),
                  );
                }).toList(),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _sosNoteCtrl,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.14),
                  hintText: 'Catatan lokasi / kondisi (opsional)...',
                  hintStyle: const TextStyle(color: Colors.white70),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: AppColors.danger,
                  padding: const EdgeInsets.symmetric(vertical: 15),
                ),
                onPressed: _sendingSos ? null : _triggerDriverSos,
                icon: const Icon(Icons.campaign_rounded, size: 22),
                label: Text(
                  _sendingSos
                      ? 'MENGIRIM SINYAL SOS...'
                      : 'TEKAN SOS — KIRIM DARURAT SEKARANG',
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 14,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        backgroundColor: Colors.white.withValues(alpha: 0.12),
                        side: const BorderSide(color: Colors.white54),
                      ),
                      onPressed: () => _launchExternal('tel:110'),
                      icon: const Icon(Icons.local_police_rounded, size: 16),
                      label: const Text('Polisi 110'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        backgroundColor: Colors.white.withValues(alpha: 0.12),
                        side: const BorderSide(color: Colors.white54),
                      ),
                      onPressed: () => _launchExternal('tel:119'),
                      icon: const Icon(Icons.medical_services_rounded, size: 16),
                      label: const Text('Medis 119'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // GPS Real-Time 30 Detik Telemetry Card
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
                children: [
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: AppColors.goGreenSoft,
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: const Icon(
                      Icons.satellite_alt_rounded,
                      color: AppColors.goGreenDark,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Telemetri GPS Real-Time (Tiap 30 Detik)',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13.8,
                          ),
                        ),
                        Text(
                          widget.isGps30sActive
                              ? 'Aktif otomatis saat Online • Total ${_safety.gpsPingCount} ping tercatat'
                              : 'Offline — Aktifkan Go-Online untuk ping otomatis 30 detik',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _infoLine(
                'Koordinat Terakhir',
                pt != null
                    ? '${pt.latitude.toStringAsFixed(5)}, ${pt.longitude.toStringAsFixed(5)}'
                    : 'Menunggu sinyal GPS...',
              ),
              _infoLine(
                'Update Terakhir',
                lastAt != null
                    ? formatDepartureTime(lastAt.toIso8601String())
                    : '-',
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () {
                    widget.onTriggerManualPing?.call();
                    setState(() {});
                  },
                  icon: const Icon(Icons.my_location_rounded, size: 17),
                  label: const Text('Kirim Ping GPS & Catat Audit Sekarang'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ==================== TAB 2: VERIFIKASI KTP, SIM, STNK & UJI KIR ====================
  Widget _buildVehicleComplianceTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.goBlueSoft,
            borderRadius: BorderRadius.circular(18),
          ),
          child: const Row(
            children: [
              Icon(Icons.verified_user_rounded, color: AppColors.goBlueDark),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Standar Keselamatan Moda Besar: KTP, SIM, STNK & Uji KIR (BLU-e) — WAJIB Uji KIR aktif khusus untuk Truk Tronton.',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.goBlueDark,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (widget.vehicles.isEmpty)
          const Text(
            'Belum ada armada terdaftar. Tambahkan armada di Dasbor Mitra.',
            style: TextStyle(color: AppColors.textSecondary),
          )
        else
          ...widget.vehicles.map((raw) {
            final v = Map<String, dynamic>.from(raw as Map);
            final vType = (v['vehicle_type'] ?? 'mpv').toString().toLowerCase();
            final isTronton = vType == 'flatbed_truck';
            final docs = _safety.docsForVehicle(v);
            final hasKtp = docs['ktp_number'].toString().isNotEmpty;
            final hasSim = docs['sim_number'].toString().isNotEmpty;
            final hasStnk = docs['stnk_number'].toString().isNotEmpty;
            final hasKir = docs['kir_number'].toString().isNotEmpty;
            final trontonMissingKir = isTronton && !hasKir;

            return Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: trontonMissingKir
                      ? AppColors.danger
                      : AppColors.cardBorder,
                  width: trontonMissingKir ? 1.5 : 1,
                ),
                boxShadow: softCardShadow(),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${v['vehicle_name']} • ${v['plate_number']}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 14,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: vehicleCategoryColor(vType)
                              .withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          vehicleCategoryLabel(vType),
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: vehicleCategoryColor(vType),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      _docBadge('KTP', hasKtp, requiredDoc: true),
                      _docBadge(
                        isTronton ? 'SIM B2' : 'SIM',
                        hasSim,
                        requiredDoc: true,
                      ),
                      _docBadge('STNK', hasStnk, requiredDoc: true),
                      _docBadge(
                        isTronton ? 'Uji KIR (WAJIB)' : 'Uji KIR',
                        hasKir,
                        requiredDoc: isTronton,
                      ),
                    ],
                  ),
                  if (hasKir) ...[
                    const SizedBox(height: 6),
                    Text(
                      'No. KIR: ${docs['kir_number']}${docs['kir_expiry'].toString().isNotEmpty ? ' • Berlaku s/d ${docs['kir_expiry']}' : ''}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.goGreenDark,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () => _showUpdateDocsDialog(v),
                      icon: const Icon(Icons.fact_check_outlined, size: 17),
                      label: Text(
                        trontonMissingKir
                            ? 'Lengkapi Uji KIR Tronton (Wajib)'
                            : 'Lengkapi / Perbarui KTP, SIM, STNK & KIR',
                      ),
                    ),
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }

  Widget _docBadge(String label, bool ok, {required bool requiredDoc}) {
    final color = ok
        ? AppColors.goGreenDark
        : (requiredDoc ? AppColors.danger : AppColors.textSecondary);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        '$label ${ok ? '✓' : (requiredDoc ? '!' : '–')}',
        style: TextStyle(
          fontSize: 10.8,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );
  }

  // ==================== TAB 3: LOG PERJALANAN DRIVER (AUDIT) ====================
  Widget _buildAuditLogTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${_safety.auditLogs.length} Catatan Audit Perjalanan',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13.8,
                  ),
                ),
              ),
              OutlinedButton.icon(
                onPressed: _copyAuditCsv,
                icon: const Icon(Icons.download_rounded, size: 17),
                label: const Text('Salin CSV Audit'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            itemCount: _safety.auditLogs.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, i) {
              final row = _safety.auditLogs[i];
              final ev = (row['event'] ?? 'LOG').toString();
              final isSos = ev == 'SOS_TRIGGERED';
              final isGps = ev == 'GPS_PING_30S';
              final color = isSos
                  ? AppColors.danger
                  : (isGps ? AppColors.goBlueDark : AppColors.goGreenDark);

              return Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: isSos ? AppColors.danger : AppColors.cardBorder,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            ev,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: color,
                            ),
                          ),
                        ),
                        Text(
                          formatDepartureTime(row['timestamp']),
                          style: const TextStyle(
                            fontSize: 10.8,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      (row['note'] ?? '-').toString(),
                      style: const TextStyle(
                        fontSize: 12.2,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (row['lat'] != null && row['lng'] != null)
                      Text(
                        'GPS: ${(row['lat'] as num).toStringAsFixed(5)}, ${(row['lng'] as num).toStringAsFixed(5)}',
                        style: const TextStyle(
                          fontSize: 10.8,
                          color: AppColors.textSecondary,
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _infoLine(String k, String v) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            k,
            style: const TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
            ),
          ),
          Text(
            v,
            style: const TextStyle(fontSize: 12.2, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}
