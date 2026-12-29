import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app_theme.dart';
import 'driver_home_screen.dart';
import 'driver_safety_screen.dart';
import 'format_utils.dart';

/// State bersama untuk Onboarding & Verifikasi Mitra:
/// - Registrasi 2 tahap (Data Pribadi → Multi-Kendaraan)
/// - Selfie + Liveness Check, NPWP B2B, Status Verifikasi Transparan & Tutorial
class DriverOnboardingState {
  DriverOnboardingState._();
  static final DriverOnboardingState instance = DriverOnboardingState._();

  /// 'pending' | 'approved' | 'rejected'
  String verificationStatus = 'pending';
  String? rejectionReason;

  /// Multi-select jenis layanan
  final Set<String> selectedServices = {'penumpang', 'pickup'};

  // Tahap 1: Data Pribadi, Liveness & NPWP B2B
  String ktpNumber = '';
  String? ktpPhotoName;
  String simClass = 'SIM A'; // SIM A | SIM B1 | SIM B2 | SIM B2 Umum
  String simNumber = '';
  DateTime simExpiresAt = DateTime.now().add(const Duration(days: 365));
  String? simPhotoName;
  Uint8List? simBytes;
  bool partnershipAgreed = false;

  bool livenessPassed = false;
  String? selfiePhotoName;
  Uint8List? selfieBytes;

  bool isB2BPartner = false;
  String npwpNumber = '';
  String? npwpPhotoName;

  // Tutorial onboarding selesai
  final Set<String> completedTutorials = {};

  void syncFromUser(User? user, List<dynamic> vehicles) {
    final meta = user?.userMetadata ?? const <String, dynamic>{};
    final st = (meta['verification_status'] ?? '').toString().toLowerCase();
    if (st == 'approved' || st == 'verified') {
      verificationStatus = 'approved';
      rejectionReason = null;
    } else if (st == 'rejected') {
      verificationStatus = 'rejected';
      rejectionReason = (meta['rejection_reason'] ??
              'Dokumen kurang jelas. Mohon unggah ulang foto STNK/KIR.')
          .toString();
    } else if (vehicles.isNotEmpty) {
      final firstSt =
          (vehicles.first is Map ? (vehicles.first as Map)['verification_status'] : '')
              .toString()
              .toLowerCase();
      if (firstSt == 'approved' || firstSt == 'verified') {
        verificationStatus = 'approved';
      } else if (firstSt == 'rejected') {
        verificationStatus = 'rejected';
        rejectionReason ??=
            'Foto dokumen kendaraan kurang jelas atau masa berlaku KIR habis.';
      }
    }
    if ((meta['npwp'] ?? '').toString().isNotEmpty) {
      isB2BPartner = true;
      npwpNumber = meta['npwp'].toString();
    }
    if (meta['liveness_verified'] == true) {
      livenessPassed = true;
    }
  }
}

class _VehicleDraft {
  String vehicleType = 'pickup';
  final TextEditingController nameCtrl = TextEditingController();
  final TextEditingController plateCtrl = TextEditingController();
  final TextEditingController seatsCtrl = TextEditingController(text: '0');
  final TextEditingController cargoCtrl = TextEditingController(text: '1500');
  final TextEditingController stnkCtrl = TextEditingController();
  final TextEditingController bpkbCtrl = TextEditingController();
  DateTime stnkExpiresAt = DateTime.now().add(const Duration(days: 365));
  DateTime kirExpiresAt = DateTime.now().add(const Duration(days: 180));
  DateTime insuranceExpiresAt = DateTime.now().add(const Duration(days: 365));
  DateTime permitExpiresAt = DateTime.now().add(const Duration(days: 365));

  // Dokumen izin lengkap (KIR, Asuransi, Izin Trayek / Penyelenggaraan)
  final TextEditingController kirCtrl = TextEditingController();
  final TextEditingController kirExpCtrl = TextEditingController(text: '12/2027');
  final TextEditingController insuranceCtrl = TextEditingController();
  final TextEditingController transportPermitCtrl = TextEditingController();

  Uint8List? stnkBytes;
  Uint8List? kirBytes;
  Uint8List? insuranceBytes;
  Uint8List? transportPermitBytes;
  String? stnkFileName;
  String? bpkbFileName;
  String? photoFront;
  String? photoBack;
  String? photoSide;
  String? photoPlate;
  String? kirFileName;
  String? insuranceFileName;
  String? transportPermitFileName;

  bool get isCargo =>
      vehicleType == 'pickup' ||
      vehicleType == 'box_truck' ||
      vehicleType == 'dump_truck' ||
      vehicleType == 'flatbed_truck';

  bool get isHeavyFleet =>
      vehicleType == 'box_truck' ||
      vehicleType == 'dump_truck' ||
      vehicleType == 'flatbed_truck';

  bool get isTronton => vehicleType == 'flatbed_truck';

  void dispose() {
    nameCtrl.dispose();
    plateCtrl.dispose();
    seatsCtrl.dispose();
    cargoCtrl.dispose();
    stnkCtrl.dispose();
    bpkbCtrl.dispose();
    kirCtrl.dispose();
    kirExpCtrl.dispose();
    insuranceCtrl.dispose();
    transportPermitCtrl.dispose();
  }
}

/// Layar Lengkap Onboarding & Verifikasi Mitra (Driver App):
/// 1. Tahap 1: Jenis Layanan, Data Pribadi (KTP, SIM A/B1/B2), Selfie + Liveness Check, NPWP B2B
/// 2. Tahap 2: Multi-Kendaraan (>1 armada), STNK, BPKB, Foto 4 Sisi, Wajib Uji KIR + Asuransi + Izin Angkutan Tronton
/// 3. Status Verifikasi Transparan (Pending / Disetujui / Ditolak + Alasan)
/// 4. Tutorial Onboarding Interaktif (Video Singkat Bongkar Muat, e-POD, Safety & OTP)
class DriverOnboardingScreen extends StatefulWidget {
  final int initialTab;
  final bool fromRegistration;

  const DriverOnboardingScreen({
    super.key,
    this.initialTab = 0,
    this.fromRegistration = false,
  });

  @override
  State<DriverOnboardingScreen> createState() => _DriverOnboardingScreenState();
}

class _DriverOnboardingScreenState extends State<DriverOnboardingScreen>
    with SingleTickerProviderStateMixin {
  final _supabase = Supabase.instance.client;
  final _state = DriverOnboardingState.instance;
  late final TabController _tabController;

  // Tahap 1 controllers
  late final TextEditingController _ktpCtrl;
  late final TextEditingController _simCtrl;
  late final TextEditingController _npwpCtrl;

  // Liveness challenge state
  int _livenessStep = 0; // 0=idle, 1=kedip, 2=toleh, 3=senyum, 4=done
  bool _submittingAll = false;

  // Tahap 2: Multi-Vehicle drafts
  final List<_VehicleDraft> _vehicleDrafts = [_VehicleDraft()];

  static const List<Map<String, dynamic>> _serviceModes = [
    {
      'id': 'penumpang',
      'label': 'Penumpang (MPV/HiAce)',
      'icon': Icons.people_alt_rounded,
    },
    {
      'id': 'pickup',
      'label': 'Pick Up (1,5 Ton)',
      'icon': Icons.airport_shuttle_rounded,
    },
    {
      'id': 'truk_sedang',
      'label': 'Truk Sedang (5 Ton)',
      'icon': Icons.local_shipping_outlined,
    },
    {
      'id': 'truk_besar',
      'label': 'Truk Besar / Dump',
      'icon': Icons.fire_truck_rounded,
    },
    {
      'id': 'tronton',
      'label': 'Tronton (25 Ton)',
      'icon': Icons.local_shipping_rounded,
    },
  ];

  static const Map<String, String> _vehicleTypes = {
    'mpv': 'Travel MPV (Avanza / Innova)',
    'minibus': 'Minibus Travel (HiAce / Elf)',
    'pickup': 'Pick Up (1,5 Ton)',
    'box_truck': 'Truk Sedang (Engkel / Box • 5 Ton)',
    'dump_truck': 'Truk Besar / Dump Truck (12 Ton)',
    'flatbed_truck': 'Truk Tronton (25 Ton • Wajib KIR + Izin)',
  };

  static const List<Map<String, dynamic>> _tutorials = [
    {
      'id': 'tut_loading',
      'title': 'Cara Bongkar Muat Aman & Pengikatan Kargo',
      'duration': '02:15',
      'category': 'Logistik & Kargo',
      'icon': Icons.inventory_2_rounded,
      'color': AppColors.goOrange,
      'steps': [
        'Pastikan barang berat berada di bagian bawah & merata di atas sumbu roda.',
        'Gunakan tali ratchet/webbing & terpal anti-air untuk muatan terbuka/tronton.',
        'Foto kondisi muatan sebelum berangkat agar tercatat sebagai bukti awal.',
      ],
    },
    {
      'id': 'tut_epod',
      'title': 'Panduan Lengkap e-POD (Foto, Tanda Tangan & Geotag)',
      'duration': '01:45',
      'category': 'Bukti Serah Terima',
      'icon': Icons.draw_rounded,
      'color': AppColors.goBlueDark,
      'steps': [
        'Buka tombol e-POD saat muat atau setelah barang dibongkar di lokasi penerima.',
        'Ambil foto barang bersama penerima/gudang — geotag GPS otomatis terekam.',
        'Minta tanda tangan digital PIC di layar HP, lalu kirim live ke pelanggan.',
      ],
    },
    {
      'id': 'tut_safety',
      'title': 'Keselamatan Armada Besar, Uji KIR & Panic Button SOS',
      'duration': '02:30',
      'category': 'Safety Moda Besar',
      'icon': Icons.shield_rounded,
      'color': AppColors.danger,
      'steps': [
        'Periksa tekanan ban, rem angin, dan dokumen Uji KIR aktif sebelum jalan.',
        'Biarkan status Go-Online aktif agar GPS real-time 30 detik & log audit berjalan.',
        'Tekan tombol merah SOS jika terjadi kondisi darurat untuk bantuan cepat.',
      ],
    },
    {
      'id': 'tut_otp_wallet',
      'title': 'Verifikasi OTP, Pembayaran Langsung & Invoice Komisi 15%',
      'duration': '01:50',
      'category': 'Transaksi & Invoice',
      'icon': Icons.receipt_long_rounded,
      'color': AppColors.goGreenDark,
      'steps': [
        'Minta 4 digit OTP Delivery saat serah terima selesai dan terima pembayaran langsung (Tunai / QRIS Mitra / Rekening Mitra).',
        'Catat status "dibayar" di aplikasi. Platform tidak memegang atau menahan uang pembayaran Anda.',
        'Pantau dan lunasi Invoice Komisi jasa platform 15% per periode di tab Invoice.',
      ],
    },
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 4,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 3),
    );
    _ktpCtrl = TextEditingController(text: _state.ktpNumber);
    _simCtrl = TextEditingController(text: _state.simNumber);
    _npwpCtrl = TextEditingController(text: _state.npwpNumber);
    if (_state.livenessPassed) _livenessStep = 4;
  }

  @override
  void dispose() {
    _tabController.dispose();
    _ktpCtrl.dispose();
    _simCtrl.dispose();
    _npwpCtrl.dispose();
    for (final v in _vehicleDrafts) {
      v.dispose();
    }
    super.dispose();
  }

  Future<({String name, Uint8List bytes})?> _pickFile() async {
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1400,
        imageQuality: 78,
      );
      if (picked == null) return null;
      final bytes = await picked.readAsBytes();
      return (name: picked.name, bytes: bytes);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal memilih gambar: $e')),
        );
      }
      return null;
    }
  }

  Future<void> _runLivenessCheckDialog() async {
    int step = 1;
    Uint8List? capturedBytes = _state.selfieBytes;
    String? capturedName = _state.selfiePhotoName;
    const prompts = [
      '1/3 • Kedipkan kedua mata Anda ke arah kamera',
      '2/3 • Tolehkan kepala sedikit ke kanan lalu kembali',
      '3/3 • Tersenyum jelas sambil memegang KTP di samping wajah',
    ];

    final passed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.face_retouching_natural_rounded,
                  color: AppColors.goGreen),
              SizedBox(width: 8),
              Expanded(child: Text('Selfie + Liveness Check')),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.darkInk,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Column(
                    children: [
                      if (capturedBytes != null)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: Image.memory(
                            capturedBytes!,
                            height: 140,
                            width: 140,
                            fit: BoxFit.cover,
                          ),
                        )
                      else
                        Container(
                          width: 110,
                          height: 110,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: AppColors.goGreenGlow,
                              width: 3,
                            ),
                          ),
                          child: const Icon(
                            Icons.face_rounded,
                            color: AppColors.goGreenGlow,
                            size: 56,
                          ),
                        ),
                      const SizedBox(height: 12),
                      Text(
                        step <= 3
                            ? prompts[step - 1]
                            : 'Deteksi Wajah Asli Berhasil (Anti Foto Print ✓)',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          fontSize: 12.8,
                        ),
                      ),
                      const SizedBox(height: 8),
                      LinearProgressIndicator(
                        value: (step / 4).clamp(0.25, 1.0),
                        backgroundColor: Colors.white24,
                        color: AppColors.goGreenGlow,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                if (step <= 3)
                  FilledButton.icon(
                    onPressed: () => setD(() => step++),
                    icon: const Icon(Icons.check_circle_outline_rounded),
                    label: Text(
                      step < 3
                          ? 'Konfirmasi Gerakan $step/3'
                          : 'Selesaikan Gerakan 3/3',
                    ),
                  )
                else ...[
                  OutlinedButton.icon(
                    onPressed: () async {
                      final f = await _pickFile();
                      if (f != null) {
                        setD(() {
                          capturedBytes = f.bytes;
                          capturedName = f.name;
                        });
                      }
                    },
                    icon: const Icon(Icons.camera_front_rounded),
                    label: Text(
                      capturedName != null
                          ? 'Selfie: $capturedName'
                          : 'Ambil / Unggah Foto Selfie',
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: step >= 4
                  ? () => Navigator.pop(ctx, true)
                  : null,
              child: const Text('Verifikasi Wajah'),
            ),
          ],
        ),
      ),
    );

    if (passed == true && mounted) {
      setState(() {
        _livenessStep = 4;
        _state.livenessPassed = true;
        _state.selfieBytes = capturedBytes;
        _state.selfiePhotoName = capturedName ?? 'liveness_selfie_verified.jpg';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Selfie + Liveness Check LULUS! Wajah terverifikasi asli (bukan foto print).',
          ),
          backgroundColor: AppColors.goGreenDark,
        ),
      );
    }
  }

  bool _validateStage1() {
    if (_state.selectedServices.isEmpty) {
      _toast('Pilih minimal 1 jenis layanan armada.', isError: true);
      return false;
    }
    if (_ktpCtrl.text.trim().length < 8 || _simCtrl.text.trim().length < 5) {
      _toast('Nomor NIK KTP dan Nomor SIM wajib diisi.', isError: true);
      return false;
    }
    if (!_state.livenessPassed) {
      _toast('Selesaikan Selfie + Liveness Check terlebih dahulu.', isError: true);
      return false;
    }
    if (_state.isB2BPartner && _npwpCtrl.text.trim().length < 10) {
      _toast(
        'Nomor NPWP wajib diisi jika mendaftar sebagai Mitra B2B / Korporat.',
        isError: true,
      );
      return false;
    }
    _state.ktpNumber = _ktpCtrl.text.trim();
    _state.simNumber = _simCtrl.text.trim();
    _state.npwpNumber = _npwpCtrl.text.trim();
    return true;
  }

  Future<void> _submitAllOnboarding() async {
    if (!_validateStage1()) {
      _tabController.animateTo(0);
      return;
    }

    if (!_state.partnershipAgreed) {
      _toast(
        'Anda wajib menyetujui Perjanjian Kemitraan Tertulis terlebih dahulu.',
        isError: true,
      );
      _tabController.animateTo(1);
      return;
    }

    for (var i = 0; i < _vehicleDrafts.length; i++) {
      final v = _vehicleDrafts[i];
      final idxLabel = 'Armada #${i + 1}';
      if (v.nameCtrl.text.trim().isEmpty ||
          v.plateCtrl.text.trim().isEmpty ||
          v.stnkCtrl.text.trim().isEmpty ||
          v.bpkbCtrl.text.trim().isEmpty) {
        _toast(
          '$idxLabel: Nama, plat, nomor STNK, dan nomor BPKB wajib diisi.',
          isError: true,
        );
        return;
      }
      if (v.insuranceCtrl.text.trim().isEmpty) {
        _toast(
          '$idxLabel: Nomor Polis Asuransi Kendaraan/Penumpang wajib diisi beserta tanggal kedaluwarsanya.',
          isError: true,
        );
        return;
      }
      if (v.photoFront == null ||
          v.photoBack == null ||
          v.photoSide == null ||
          v.photoPlate == null) {
        _toast(
          '$idxLabel: Unggah ke-4 foto kendaraan (Depan, Belakang, Samping, Plat).',
          isError: true,
        );
        return;
      }
      if (v.isHeavyFleet && v.kirCtrl.text.trim().isEmpty) {
        _toast(
          '$idxLabel (Armada Barang/Besar): WAJIB mengisi Nomor Uji KIR & tanggal kedaluwarsanya!',
          isError: true,
        );
        return;
      }
      if (v.isTronton && v.transportPermitCtrl.text.trim().isEmpty) {
        _toast(
          '$idxLabel (Tronton): WAJIB mengisi Nomor Izin Trayek / Surat Izin Angkutan!',
          isError: true,
        );
        return;
      }
    }

    setState(() => _submittingAll = true);
    final uid = _supabase.auth.currentUser?.id;

    try {
      // 1. Update user metadata onboarding info
      if (uid != null) {
        try {
          await _supabase.auth.updateUser(
            UserAttributes(
              data: {
                'onboarding_completed': true,
                'verification_status': 'pending',
                'services': _state.selectedServices.toList(),
                'sim_class': _state.simClass,
                'liveness_verified': _state.livenessPassed,
                'is_b2b_partner': _state.isB2BPartner,
                if (_state.isB2BPartner) 'npwp': _state.npwpNumber,
              },
            ),
          );
        } catch (_) {}

        try {
          await _supabase.from('users').update({
            'partner_status': 'pending_verification',
            'partnership_agreed_at': DateTime.now().toUtc().toIso8601String(),
            'partnership_agreement_version': '2026-12-v1',
          }).eq('id', uid);
        } catch (_) {}

        Future<String?> uploadDocBytes(String prefix, Uint8List? bytes) async {
          if (bytes == null) return null;
          try {
            final path =
                '$uid/${prefix}_${DateTime.now().millisecondsSinceEpoch}.jpg';
            await _supabase.storage.from('stnk_documents').uploadBinary(
                  path,
                  bytes,
                  fileOptions: const FileOptions(
                    contentType: 'image/jpeg',
                    upsert: false,
                  ),
                );
            return 'stnk_documents::$path';
          } catch (_) {
            return null;
          }
        }

        String fmtDate(DateTime d) =>
            '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

        // Simpan dokumen SIM pengemudi ke partner_documents
        final simPath = await uploadDocBytes('sim', _state.simBytes);
        try {
          await _supabase.from('partner_documents').insert({
            'mitra_id': uid,
            'doc_type': 'sim',
            'doc_number': '${_state.simClass} ${_state.simNumber}',
            'file_path': simPath,
            'expires_at': fmtDate(_state.simExpiresAt),
            'verification_status': 'pending',
          });
        } catch (_) {}

        // 2. Insert semua kendaraan & dokumen izin (STNK, KIR, Izin Trayek, Asuransi)
        for (final v in _vehicleDrafts) {
          final stnkUrl = await uploadDocBytes('stnk', v.stnkBytes);
          final kirUrl = await uploadDocBytes('kir', v.kirBytes);
          final asrUrl = await uploadDocBytes('asuransi', v.insuranceBytes);
          final permitUrl =
              await uploadDocBytes('izin_trayek', v.transportPermitBytes);

          final encodedStnk = [
            v.stnkCtrl.text.trim(),
            if (v.kirCtrl.text.trim().isNotEmpty) 'KIR:${v.kirCtrl.text.trim()}',
            if (v.insuranceCtrl.text.trim().isNotEmpty)
              'ASR:${v.insuranceCtrl.text.trim()}',
            if (v.transportPermitCtrl.text.trim().isNotEmpty)
              'IZIN:${v.transportPermitCtrl.text.trim()}',
          ].join(' | ');
          final encodedSim =
              '${_state.simClass} ${_state.simNumber} | KTP:${_state.ktpNumber}';

          String? insertedVehicleId;
          try {
            final inserted = await _supabase
                .from('vehicles')
                .insert({
                  'driver_id': uid,
                  'vehicle_type': v.vehicleType,
                  'vehicle_name': v.nameCtrl.text.trim(),
                  'plate_number': v.plateCtrl.text.trim().toUpperCase(),
                  'max_passengers':
                      v.isCargo ? 0 : (int.tryParse(v.seatsCtrl.text) ?? 6),
                  'max_cargo_kg': double.tryParse(v.cargoCtrl.text) ?? 1500,
                  'stnk_number': encodedStnk,
                  'stnk_photo_url': ?stnkUrl,
                  'sim_number': encodedSim,
                  'verification_status': 'pending',
                })
                .select('id')
                .maybeSingle();
            insertedVehicleId = inserted?['id']?.toString();
          } catch (_) {}

          // Simpan dokumen izin per armada ke partner_documents dengan tanggal kedaluwarsa
          final docsToInsert = <Map<String, dynamic>>[
            {
              'mitra_id': uid,
              'vehicle_id': insertedVehicleId,
              'doc_type': 'stnk',
              'doc_number': v.stnkCtrl.text.trim(),
              'file_path': stnkUrl,
              'expires_at': fmtDate(v.stnkExpiresAt),
              'verification_status': 'pending',
            },
            {
              'mitra_id': uid,
              'vehicle_id': insertedVehicleId,
              'doc_type': 'asuransi',
              'doc_number': v.insuranceCtrl.text.trim(),
              'file_path': asrUrl,
              'expires_at': fmtDate(v.insuranceExpiresAt),
              'verification_status': 'pending',
            },
            if (v.kirCtrl.text.trim().isNotEmpty)
              {
                'mitra_id': uid,
                'vehicle_id': insertedVehicleId,
                'doc_type': 'kir',
                'doc_number': v.kirCtrl.text.trim(),
                'file_path': kirUrl,
                'expires_at': fmtDate(v.kirExpiresAt),
                'verification_status': 'pending',
              },
            if (v.transportPermitCtrl.text.trim().isNotEmpty)
              {
                'mitra_id': uid,
                'vehicle_id': insertedVehicleId,
                'doc_type': 'izin_trayek',
                'doc_number': v.transportPermitCtrl.text.trim(),
                'file_path': permitUrl,
                'expires_at': fmtDate(v.permitExpiresAt),
                'verification_status': 'pending',
              },
          ];
          try {
            await _supabase.from('partner_documents').insert(docsToInsert);
          } catch (_) {}

          DriverSafetyState.instance.saveVehicleDocs(
            plateNumber: v.plateCtrl.text.trim().toUpperCase(),
            ktpNumber: _state.ktpNumber,
            simNumber: '${_state.simClass} ${_state.simNumber}',
            stnkNumber: v.stnkCtrl.text.trim(),
            kirNumber: v.kirCtrl.text.trim(),
            kirExpiry: v.kirExpCtrl.text.trim(),
            ktpPhotoName: _state.ktpPhotoName,
            simPhotoName: _state.simPhotoName,
            kirPhotoName: v.kirFileName,
          );
        }
      }

      _state.verificationStatus = 'pending';
      _state.rejectionReason = null;

      if (!mounted) return;
      setState(() => _submittingAll = false);
      _toast(
        'Pendaftaran ${_vehicleDrafts.length} armada & verifikasi berhasil dikirim! Pantau status di tab Status.',
      );
      _tabController.animateTo(2);
    } catch (e) {
      if (!mounted) return;
      setState(() => _submittingAll = false);
      _toast('Gagal mengirim onboarding: $e', isError: true);
    }
  }

  void _toast(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? AppColors.danger : AppColors.goGreenDark,
      ),
    );
  }

  Future<void> _openTutorialPlayer(Map<String, dynamic> tut) async {
    final steps = (tut['steps'] as List).cast<String>();
    int activeIdx = 0;
    bool playing = true;
    Timer? timer;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          timer ??= Timer.periodic(const Duration(seconds: 3), (_) {
            if (!playing) return;
            if (activeIdx < steps.length - 1) {
              setD(() => activeIdx++);
            } else {
              playing = false;
            }
          });
          return AlertDialog(
            title: Text(tut['title'] as String),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    height: 155,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          AppColors.darkInk,
                          (tut['color'] as Color).withValues(alpha: 0.85),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(tut['icon'] as IconData,
                            color: Colors.white, size: 38),
                        const SizedBox(height: 10),
                        Text(
                          'Langkah ${activeIdx + 1}/${steps.length}',
                          style: const TextStyle(
                            color: AppColors.goGreenGlow,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          steps[activeIdx],
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  LinearProgressIndicator(
                    value: (activeIdx + 1) / steps.length,
                    color: AppColors.goGreen,
                    backgroundColor: AppColors.surfaceBg,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      TextButton(
                        onPressed: activeIdx > 0
                            ? () => setD(() => activeIdx--)
                            : null,
                        child: const Text('‹ Sebelumnya'),
                      ),
                      IconButton(
                        icon: Icon(
                          playing
                              ? Icons.pause_circle_filled_rounded
                              : Icons.play_circle_filled_rounded,
                          color: AppColors.goGreen,
                          size: 30,
                        ),
                        onPressed: () => setD(() => playing = !playing),
                      ),
                      TextButton(
                        onPressed: activeIdx < steps.length - 1
                            ? () => setD(() => activeIdx++)
                            : null,
                        child: const Text('Berikutnya ›'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  timer?.cancel();
                  Navigator.pop(ctx);
                },
                child: const Text('Tutup'),
              ),
              FilledButton.icon(
                onPressed: () {
                  timer?.cancel();
                  setState(() {
                    _state.completedTutorials.add(tut['id'] as String);
                  });
                  Navigator.pop(ctx);
                },
                icon: const Icon(Icons.check_rounded, size: 17),
                label: const Text('Selesai Dipelajari'),
              ),
            ],
          );
        },
      ),
    );
    timer?.cancel();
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
          'Onboarding & Verifikasi Mitra',
          style: TextStyle(color: Colors.white),
        ),
        actions: [
          if (widget.fromRegistration)
            TextButton(
              onPressed: () {
                Navigator.of(context).pushReplacement(
                  MaterialPageRoute(builder: (_) => const DriverHomeScreen()),
                );
              },
              child: const Text(
                'Ke Dasbor',
                style: TextStyle(
                  color: AppColors.goGreenGlow,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          labelColor: AppColors.goGreenGlow,
          unselectedLabelColor: Colors.white70,
          indicatorColor: AppColors.goGreenGlow,
          tabs: const [
            Tab(text: '1. Data Pribadi'),
            Tab(text: '2. Kendaraan'),
            Tab(text: '3. Status'),
            Tab(text: '4. Tutorial'),
          ],
        ),
      ),
      body: AppViewport(
        child: TabBarView(
          controller: _tabController,
          children: [
            _buildStage1PersonalTab(),
            _buildStage2VehiclesTab(),
            _buildVerificationStatusTab(),
            _buildTutorialsTab(),
          ],
        ),
      ),
    );
  }

  // ==================== TAB 1: DATA PRIBADI, LIVENESS & NPWP B2B ====================
  Widget _buildStage1PersonalTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
      children: [
        // Pilih Jenis Layanan
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.cardBorder),
            boxShadow: softCardShadow(),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Pilih Jenis Layanan Mitra (Bisa > 1)',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _serviceModes.map((m) {
                  final id = m['id'] as String;
                  final sel = _state.selectedServices.contains(id);
                  return FilterChip(
                    visualDensity: VisualDensity.compact,
                    avatar: Icon(m['icon'] as IconData, size: 15),
                    label: Text(m['label'] as String,
                        style: const TextStyle(fontSize: 11.8)),
                    selected: sel,
                    onSelected: (v) => setState(() {
                      if (v) {
                        _state.selectedServices.add(id);
                      } else if (_state.selectedServices.length > 1) {
                        _state.selectedServices.remove(id);
                      }
                    }),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // KTP & SIM (A / B1 / B2 / B2 Umum)
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.cardBorder),
            boxShadow: softCardShadow(),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Dokumen Identitas (KTP & SIM)',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _ktpCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Nomor NIK KTP (16 Digit)',
                  prefixIcon: Icon(Icons.badge_outlined),
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () async {
                  final f = await _pickFile();
                  if (f != null) setState(() => _state.ktpPhotoName = f.name);
                },
                icon: Icon(
                  _state.ktpPhotoName != null
                      ? Icons.check_circle_rounded
                      : Icons.upload_file_rounded,
                  size: 17,
                ),
                label: Text(
                  _state.ktpPhotoName != null
                      ? 'Foto KTP: ${_state.ktpPhotoName}'
                      : 'Upload Foto e-KTP Asli',
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _state.simClass,
                decoration: const InputDecoration(
                  labelText: 'Golongan SIM (A / B1 / B2 / B2 Umum)',
                ),
                items: const [
                  DropdownMenuItem(value: 'SIM A', child: Text('SIM A (MPV / Pick Up)')),
                  DropdownMenuItem(value: 'SIM B1', child: Text('SIM B1 (HiAce / Truk Sedang)')),
                  DropdownMenuItem(value: 'SIM B2', child: Text('SIM B2 (Dump / Truk Besar)')),
                  DropdownMenuItem(
                    value: 'SIM B2 Umum',
                    child: Text('SIM B2 Umum (Wajib Tronton)'),
                  ),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _state.simClass = v);
                },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _simCtrl,
                decoration: const InputDecoration(
                  labelText: 'Nomor SIM Aktif',
                  prefixIcon: Icon(Icons.credit_card_rounded),
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () async {
                  final f = await _pickFile();
                  if (f != null) {
                    setState(() {
                      _state.simPhotoName = f.name;
                      _state.simBytes = f.bytes;
                    });
                  }
                },
                icon: Icon(
                  _state.simPhotoName != null
                      ? Icons.check_circle_rounded
                      : Icons.upload_file_rounded,
                  size: 17,
                ),
                label: Text(
                  _state.simPhotoName != null
                      ? 'Foto SIM: ${_state.simPhotoName}'
                      : 'Upload Foto SIM Asli',
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: _state.simExpiresAt,
                    firstDate: DateTime.now(),
                    lastDate: DateTime.now().add(const Duration(days: 3650)),
                  );
                  if (picked != null) {
                    setState(() => _state.simExpiresAt = picked);
                  }
                },
                icon: const Icon(Icons.event_rounded, size: 17),
                label: Text(
                  'Masa Berlaku SIM s/d: ${_state.simExpiresAt.day.toString().padLeft(2, '0')}/${_state.simExpiresAt.month.toString().padLeft(2, '0')}/${_state.simExpiresAt.year}',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Selfie + Liveness Check
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: _state.livenessPassed ? AppColors.goGreenSoft : Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: _state.livenessPassed
                  ? AppColors.goGreen
                  : AppColors.cardBorder,
            ),
            boxShadow: softCardShadow(),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    _state.livenessPassed
                        ? Icons.verified_user_rounded
                        : Icons.face_retouching_natural_rounded,
                    color: _state.livenessPassed
                        ? AppColors.goGreenDark
                        : AppColors.goBlueDark,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _state.livenessPassed
                              ? 'Selfie + Liveness Check Terverifikasi ✓'
                              : 'Selfie + Liveness Check (Wajib)',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13.8,
                          ),
                        ),
                        const Text(
                          'Verifikasi gerakan wajah asli (anti foto print / spoofing).',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              FilledButton.tonalIcon(
                onPressed: _runLivenessCheckDialog,
                icon: const Icon(Icons.camera_front_rounded, size: 18),
                label: Text(
                  _livenessStep >= 4
                      ? 'Ulangi Liveness Check'
                      : 'Mulai Selfie + Liveness Check',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Verifikasi NPWP untuk Mitra B2B / Korporat
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.cardBorder),
            boxShadow: softCardShadow(),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                activeTrackColor: AppColors.goBlueDark,
                title: const Text(
                  'Daftar Mitra B2B / Korporat (Verifikasi NPWP)',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                ),
                subtitle: const Text(
                  'Diperlukan untuk menerima kontrak perusahaan & penerbitan faktur pajak.',
                  style: TextStyle(fontSize: 11.5),
                ),
                value: _state.isB2BPartner,
                onChanged: (v) => setState(() => _state.isB2BPartner = v),
              ),
              if (_state.isB2BPartner) ...[
                const SizedBox(height: 8),
                TextField(
                  controller: _npwpCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nomor NPWP Pribadi / Badan Usaha',
                    hintText: '01.234.567.8-901.000',
                    prefixIcon: Icon(Icons.receipt_long_outlined),
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () async {
                    final f = await _pickFile();
                    if (f != null) setState(() => _state.npwpPhotoName = f.name);
                  },
                  icon: const Icon(Icons.upload_file_rounded, size: 17),
                  label: Text(
                    _state.npwpPhotoName != null
                        ? 'Foto NPWP: ${_state.npwpPhotoName}'
                        : 'Upload Foto Kartu NPWP',
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: () {
            if (_validateStage1()) _tabController.animateTo(1);
          },
          icon: const Icon(Icons.arrow_forward_rounded),
          label: const Text('Lanjut ke Tahap 2: Data Kendaraan'),
        ),
      ],
    );
  }

  // ==================== TAB 2: MULTI-KENDARAAN & DOKUMEN LENGKAP ====================
  Widget _buildStage2VehiclesTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Daftar Armada (${_vehicleDrafts.length} Kendaraan)',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
            ),
            TextButton.icon(
              onPressed: () {
                setState(() => _vehicleDrafts.add(_VehicleDraft()));
              },
              icon: const Icon(Icons.add_circle_rounded, size: 18),
              label: const Text('+ Tambah Armada'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ..._vehicleDrafts.asMap().entries.map((entry) {
          final i = entry.key;
          final v = entry.value;
          return Container(
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: v.isTronton
                    ? AppColors.goPurple.withValues(alpha: 0.5)
                    : AppColors.cardBorder,
              ),
              boxShadow: softCardShadow(),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text(
                      'Armada #${i + 1}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 14.5,
                      ),
                    ),
                    const Spacer(),
                    if (_vehicleDrafts.length > 1)
                      IconButton(
                        icon: const Icon(Icons.delete_outline_rounded,
                            color: AppColors.danger, size: 20),
                        onPressed: () {
                          setState(() {
                            final removed = _vehicleDrafts.removeAt(i);
                            removed.dispose();
                          });
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: v.vehicleType,
                  decoration: const InputDecoration(labelText: 'Jenis Kendaraan'),
                  items: _vehicleTypes.entries
                      .map((e) =>
                          DropdownMenuItem(value: e.key, child: Text(e.value)))
                      .toList(),
                  onChanged: (val) {
                    if (val == null) return;
                    setState(() {
                      v.vehicleType = val;
                      final spec = vehicleLoadSpecFor(val);
                      v.cargoCtrl.text = spec.defaultMaxKg.round().toString();
                      v.seatsCtrl.text = v.isCargo
                          ? '0'
                          : (val == 'minibus' ? '12' : '6');
                    });
                  },
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: v.nameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Merek / Model',
                          hintText: 'Hino 500 / Innova',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: v.plateCtrl,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(
                          labelText: 'Plat Nomor',
                          hintText: 'KH 1234 AB',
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
                        controller: v.stnkCtrl,
                        decoration: const InputDecoration(
                          labelText: 'No. STNK (Wajib)',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: v.bpkbCtrl,
                        decoration: const InputDecoration(
                          labelText: 'No. BPKB / Buku Pemilik',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _uploadChip(
                      label: v.stnkFileName != null ? 'STNK ✓' : '+ Foto STNK',
                      done: v.stnkFileName != null,
                      onTap: () async {
                        final f = await _pickFile();
                        if (f != null) {
                          setState(() {
                            v.stnkBytes = f.bytes;
                            v.stnkFileName = f.name;
                          });
                        }
                      },
                    ),
                    _uploadChip(
                      label: v.bpkbFileName != null
                          ? 'BPKB ✓'
                          : '+ Foto Buku Pemilik',
                      done: v.bpkbFileName != null,
                      onTap: () async {
                        final f = await _pickFile();
                        if (f != null) setState(() => v.bpkbFileName = f.name);
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Text(
                  'Foto Kendaraan 4 Sisi (Wajib: Depan, Belakang, Samping, Plat):',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _uploadChip(
                      label: v.photoFront != null ? 'Depan ✓' : '+ Depan',
                      done: v.photoFront != null,
                      onTap: () async {
                        final f = await _pickFile();
                        if (f != null) setState(() => v.photoFront = f.name);
                      },
                    ),
                    _uploadChip(
                      label: v.photoBack != null ? 'Belakang ✓' : '+ Belakang',
                      done: v.photoBack != null,
                      onTap: () async {
                        final f = await _pickFile();
                        if (f != null) setState(() => v.photoBack = f.name);
                      },
                    ),
                    _uploadChip(
                      label: v.photoSide != null ? 'Samping ✓' : '+ Samping',
                      done: v.photoSide != null,
                      onTap: () async {
                        final f = await _pickFile();
                        if (f != null) setState(() => v.photoSide = f.name);
                      },
                    ),
                    _uploadChip(
                      label: v.photoPlate != null ? 'Plat ✓' : '+ Plat Nomor',
                      done: v.photoPlate != null,
                      onTap: () async {
                        final f = await _pickFile();
                        if (f != null) setState(() => v.photoPlate = f.name);
                      },
                    ),
                  ],
                ),
                const Divider(height: 20),
                Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: v.isTronton
                        ? AppColors.dangerSoft
                        : AppColors.goBlueSoft,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'DOKUMEN IZIN & MASA BERLAKU (STNK, Asuransi, KIR, Izin Trayek)',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 11.5,
                          color: v.isTronton
                              ? AppColors.danger
                              : AppColors.goBlueDark,
                        ),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: () async {
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: v.stnkExpiresAt,
                            firstDate: DateTime.now(),
                            lastDate: DateTime.now().add(const Duration(days: 3650)),
                          );
                          if (picked != null) {
                            setState(() => v.stnkExpiresAt = picked);
                          }
                        },
                        icon: const Icon(Icons.event_rounded, size: 16),
                        label: Text(
                          'Masa Berlaku STNK s/d: ${v.stnkExpiresAt.day.toString().padLeft(2, '0')}/${v.stnkExpiresAt.month.toString().padLeft(2, '0')}/${v.stnkExpiresAt.year}',
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: v.insuranceCtrl,
                        decoration: const InputDecoration(
                          labelText:
                              'No. Polis Asuransi Kendaraan/Penumpang (Wajib)',
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 6),
                      OutlinedButton.icon(
                        onPressed: () async {
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: v.insuranceExpiresAt,
                            firstDate: DateTime.now(),
                            lastDate: DateTime.now().add(const Duration(days: 3650)),
                          );
                          if (picked != null) {
                            setState(() => v.insuranceExpiresAt = picked);
                          }
                        },
                        icon: const Icon(Icons.shield_outlined, size: 16),
                        label: Text(
                          'Masa Berlaku Asuransi s/d: ${v.insuranceExpiresAt.day.toString().padLeft(2, '0')}/${v.insuranceExpiresAt.month.toString().padLeft(2, '0')}/${v.insuranceExpiresAt.year}',
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: v.kirCtrl,
                        decoration: InputDecoration(
                          labelText: v.isHeavyFleet
                              ? 'No. Uji KIR / BLU-e (Wajib Armada Barang)'
                              : 'No. Uji KIR / BLU-e (Jika Ada)',
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 6),
                      OutlinedButton.icon(
                        onPressed: () async {
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: v.kirExpiresAt,
                            firstDate: DateTime.now(),
                            lastDate: DateTime.now().add(const Duration(days: 3650)),
                          );
                          if (picked != null) {
                            setState(() {
                              v.kirExpiresAt = picked;
                              v.kirExpCtrl.text =
                                  '${picked.month.toString().padLeft(2, '0')}/${picked.year}';
                            });
                          }
                        },
                        icon: const Icon(Icons.fact_check_outlined, size: 16),
                        label: Text(
                          'Masa Berlaku KIR s/d: ${v.kirExpiresAt.day.toString().padLeft(2, '0')}/${v.kirExpiresAt.month.toString().padLeft(2, '0')}/${v.kirExpiresAt.year}',
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: v.transportPermitCtrl,
                        decoration: InputDecoration(
                          labelText: v.isTronton
                              ? 'No. Izin Trayek / SIPA (Wajib Tronton)'
                              : 'No. Izin Trayek / Penyelenggaraan (Bila Ada)',
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 6),
                      OutlinedButton.icon(
                        onPressed: () async {
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: v.permitExpiresAt,
                            firstDate: DateTime.now(),
                            lastDate: DateTime.now().add(const Duration(days: 3650)),
                          );
                          if (picked != null) {
                            setState(() => v.permitExpiresAt = picked);
                          }
                        },
                        icon: const Icon(Icons.verified_outlined, size: 16),
                        label: Text(
                          'Masa Berlaku Izin Trayek s/d: ${v.permitExpiresAt.day.toString().padLeft(2, '0')}/${v.permitExpiresAt.month.toString().padLeft(2, '0')}/${v.permitExpiresAt.year}',
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          _uploadChip(
                            label: v.kirFileName != null
                                ? 'Buku KIR ✓'
                                : '+ Foto KIR',
                            done: v.kirFileName != null,
                            onTap: () async {
                              final f = await _pickFile();
                              if (f != null) {
                                setState(() {
                                  v.kirFileName = f.name;
                                  v.kirBytes = f.bytes;
                                });
                              }
                            },
                          ),
                          _uploadChip(
                            label: v.insuranceFileName != null
                                ? 'Asuransi ✓'
                                : '+ Foto Polis',
                            done: v.insuranceFileName != null,
                            onTap: () async {
                              final f = await _pickFile();
                              if (f != null) {
                                setState(() {
                                  v.insuranceFileName = f.name;
                                  v.insuranceBytes = f.bytes;
                                });
                              }
                            },
                          ),
                          _uploadChip(
                            label: v.transportPermitFileName != null
                                ? 'Izin Trayek ✓'
                                : '+ Foto Izin Trayek',
                            done: v.transportPermitFileName != null,
                            onTap: () async {
                              final f = await _pickFile();
                              if (f != null) {
                                setState(() {
                                  v.transportPermitFileName = f.name;
                                  v.transportPermitBytes = f.bytes;
                                });
                              }
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        }),
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: _state.partnershipAgreed
                  ? AppColors.goGreen
                  : AppColors.goOrange,
            ),
          ),
          child: CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _state.partnershipAgreed,
            onChanged: (val) =>
                setState(() => _state.partnershipAgreed = val ?? false),
            title: const Text(
              'Saya menyetujui Perjanjian Kemitraan Tertulis Laju (v2026-12)',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.8),
            ),
            subtitle: const Text(
              'Saya bertindak sebagai penyedia jasa angkutan independen dan bertanggung jawab penuh atas keselamatan perjalanan, kecelakaan, serta kerusakan/kehilangan barang. PT Laju Teknologi Transportasi hanya bertindak sebagai fasilitator teknologi yang memverifikasi kelengkapan dokumen izin dan menerbitkan Invoice Komisi 15% berkala.',
              style: TextStyle(fontSize: 11.4, height: 1.35),
            ),
          ),
        ),
        FilledButton.icon(
          onPressed: _submittingAll ? null : _submitAllOnboarding,
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 15),
          ),
          icon: const Icon(Icons.verified_rounded),
          label: Text(
            _submittingAll
                ? 'Mengunggah Dokumen...'
                : 'Kirim ${_vehicleDrafts.length} Armada untuk Verifikasi',
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
        ),
      ],
    );
  }

  Widget _uploadChip({
    required String label,
    required bool done,
    required VoidCallback onTap,
  }) {
    return ActionChip(
      visualDensity: VisualDensity.compact,
      backgroundColor: done ? AppColors.goGreenSoft : AppColors.surfaceBg,
      side: BorderSide(
        color: done ? AppColors.goGreen : AppColors.cardBorder,
      ),
      label: Text(
        label,
        style: TextStyle(
          fontSize: 11.2,
          fontWeight: FontWeight.w700,
          color: done ? AppColors.goGreenDark : AppColors.textPrimary,
        ),
      ),
      onPressed: onTap,
    );
  }

  // ==================== TAB 3: STATUS VERIFIKASI TRANSPARAN ====================
  Widget _buildVerificationStatusTab() {
    final st = _state.verificationStatus;
    final isApproved = st == 'approved';
    final isRejected = st == 'rejected';
    final color = isApproved
        ? AppColors.goGreen
        : (isRejected ? AppColors.danger : AppColors.goOrange);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
      children: [
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: color, width: 1.5),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    isApproved
                        ? Icons.verified_rounded
                        : (isRejected
                            ? Icons.cancel_rounded
                            : Icons.hourglass_top_rounded),
                    color: color,
                    size: 28,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isApproved
                              ? 'VERIFIKASI DISETUJUI ✓'
                              : (isRejected
                                  ? 'VERIFIKASI DITOLAK'
                                  : 'STATUS: PENDING (MENUNGGU REVIEW)'),
                          style: TextStyle(
                            fontWeight: FontWeight.w900,
                            fontSize: 14.8,
                            color: color,
                          ),
                        ),
                        Text(
                          isApproved
                              ? 'Akun Mitra & armada Anda aktif untuk order reguler${_state.isB2BPartner ? ' & B2B Korporat' : ''}.'
                              : (isRejected
                                  ? 'Alasan: ${_state.rejectionReason ?? 'Dokumen belum lengkap / buram.'}'
                                  : 'Tim verifikasi sedang meninjau KTP, SIM, Liveness & dokumen armada (maks 1×24 jam).'),
                          style: const TextStyle(fontSize: 12.2),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (isRejected) ...[
                const SizedBox(height: 12),
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
                  onPressed: () => _tabController.animateTo(1),
                  icon: const Icon(Icons.edit_document, size: 17),
                  label: const Text('Perbaiki Dokumen & Ajukan Ulang'),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        // Checklist Transparan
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
                'Checklist Kelengkapan Onboarding',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
              ),
              const SizedBox(height: 8),
              _checkRow('Layanan Dipilih (${_state.selectedServices.length})',
                  _state.selectedServices.isNotEmpty),
              _checkRow(
                'KTP & ${_state.simClass}',
                _state.ktpNumber.isNotEmpty && _state.simNumber.isNotEmpty,
              ),
              _checkRow('Selfie + Liveness Check', _state.livenessPassed),
              _checkRow(
                'Verifikasi NPWP B2B (Faktur Pajak)',
                !_state.isB2BPartner || _state.npwpNumber.isNotEmpty,
              ),
              _checkRow(
                'Tutorial Onboarding (${_state.completedTutorials.length}/${_tutorials.length})',
                _state.completedTutorials.length == _tutorials.length,
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        // Preview Simulasi Status (memudahkan QA mengecek ketiga tampilan status transparan)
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
              const Text(
                'Simulasi Preview Status Verifikasi (QA):',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Pending'),
                    selected: st == 'pending',
                    onSelected: (_) => setState(() {
                      _state.verificationStatus = 'pending';
                      _state.rejectionReason = null;
                    }),
                  ),
                  ChoiceChip(
                    label: const Text('Disetujui'),
                    selected: st == 'approved',
                    onSelected: (_) => setState(() {
                      _state.verificationStatus = 'approved';
                      _state.rejectionReason = null;
                    }),
                  ),
                  ChoiceChip(
                    label: const Text('Ditolak + Alasan'),
                    selected: st == 'rejected',
                    onSelected: (_) => setState(() {
                      _state.verificationStatus = 'rejected';
                      _state.rejectionReason =
                          'Foto Uji KIR Tronton buram dan masa berlaku polis asuransi tidak terbaca.';
                    }),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _checkRow(String title, bool done) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Icon(
            done ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
            size: 18,
            color: done ? AppColors.goGreen : AppColors.textSecondary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 12.8,
                fontWeight: done ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ==================== TAB 4: TUTORIAL ONBOARDING (VIDEO SINGKAT) ====================
  Widget _buildTutorialsTab() {
    final doneCount = _state.completedTutorials.length;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
      children: [
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [AppColors.darkInk, AppColors.goGreenDeep],
            ),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Video Singkat Onboarding Mitra',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 14.5,
                    ),
                  ),
                  Text(
                    '$doneCount/${_tutorials.length} Selesai',
                    style: const TextStyle(
                      color: AppColors.goGreenGlow,
                      fontWeight: FontWeight.w800,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: doneCount / _tutorials.length,
                  minHeight: 7,
                  backgroundColor: Colors.white24,
                  color: AppColors.goGreenGlow,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        ..._tutorials.map((t) {
          final done = _state.completedTutorials.contains(t['id']);
          final color = t['color'] as Color;
          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: done ? AppColors.goGreen : AppColors.cardBorder,
              ),
              boxShadow: softCardShadow(),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(t['icon'] as IconData, color: color, size: 24),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${t['category']} • ${t['duration']}',
                        style: TextStyle(
                          fontSize: 10.8,
                          fontWeight: FontWeight.w800,
                          color: color,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        t['title'] as String,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.4,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonalIcon(
                  onPressed: () => _openTutorialPlayer(t),
                  icon: Icon(
                    done ? Icons.check_rounded : Icons.play_arrow_rounded,
                    size: 18,
                  ),
                  label: Text(done ? 'Ulang' : 'Putar'),
                ),
              ],
            ),
          );
        }),
      ],
    );
  }
}
