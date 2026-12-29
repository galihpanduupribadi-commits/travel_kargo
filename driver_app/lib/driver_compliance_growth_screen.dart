import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher/url_launcher.dart';
import 'app_theme.dart';
import 'driver_safety_screen.dart';
import 'format_utils.dart';
import 'speech_input_helper.dart';
import 'voice_alert_helper.dart';

/// 11. Keamanan & Kepatuhan + 12. Fitur Kreatif / Diferensiasi:
/// - SOS ke Admin + Kontak Darurat Keluarga
/// - Rekaman suara saat trip (opsional, perlindungan data)
/// - Mode "Driver Mode" (mengunci akses fitur lain agar fokus di jalan)
/// - Alarm KIR / Pajak Expired, Aturan & Sanksi Transparan, Lapor Masalah (Penumpang/Kendaraan/Sistem)
/// - Paket Bonus Bensin (10 trip), Poin Loyalty (tukar asuransi gratis), Referral Driver
/// - "Rute Langganan" (auto-broadcast ke penumpang cocok) & Chat Grup Tim Gudang B2B
/// - Aplikasi Kesehatan (jeda istirahat & alarm 4 jam) + Voice-to-Text Catatan Bongkar Muat
class DriverComplianceGrowthScreen extends StatefulWidget {
  final int initialTab;
  final Duration activeWorkDuration;

  const DriverComplianceGrowthScreen({
    super.key,
    this.initialTab = 0,
    required this.activeWorkDuration,
  });

  @override
  State<DriverComplianceGrowthScreen> createState() =>
      _DriverComplianceGrowthScreenState();
}

class _DriverComplianceGrowthScreenState
    extends State<DriverComplianceGrowthScreen>
    with SingleTickerProviderStateMixin {
  final _supabase = Supabase.instance.client;
  late final TabController _tabController;

  // Section 11: Audio recording, Emergency Contact & Issue Report
  bool _tripAudioRecording = false;
  int _audioSeconds = 0;
  Timer? _audioTimer;
  final _emergencyContactCtrl = TextEditingController(text: '081234567890');
  String _issueCategory = 'Penumpang';
  final _issueDescCtrl = TextEditingController();

  // Section 12: Loyalty, Bonus, Referral
  int _loyaltyPoints = 1450;
  final Set<String> _claimedBonuses = {};
  final String _referralCode = 'MITRA-8842';
  int _referredCount = 3;

  // Section 12: Rute Langganan (Auto-Broadcast)
  final List<Map<String, dynamic>> _recurringRoutes = [
    {
      'route': 'Palangka Raya → Banjarmasin',
      'day': 'Setiap Senin & Kamis • 07:00',
      'fleet': 'Travel HiAce / MPV',
      'auto_broadcast': true,
    },
    {
      'route': 'Palangka Raya → Sampit',
      'day': 'Setiap Rabu • 06:30',
      'fleet': 'Tronton / Kargo B2B',
      'auto_broadcast': true,
    },
  ];

  // Section 12: Chat Grup Tim Gudang B2B
  final _warehouseInputCtrl = TextEditingController();
  final List<Map<String, String>> _warehouseChat = [
    {
      'sender': 'Admin Gudang (Pak Agus)',
      'text': 'Gate 2 sudah dibuka untuk Tronton muat besi 20 ton.',
      'time': '08:15',
    },
    {
      'sender': 'PIC Bongkar (Rudi)',
      'text': 'Forklift 5 ton standby di dock B, silakan masuk.',
      'time': '08:18',
    },
  ];

  // Section 12: Aplikasi Kesehatan (Alarm 4 Jam) & Voice-to-Text
  bool _fatigue4HourAlarm = true;
  bool _listeningVoice = false;
  final _voiceNoteCtrl = TextEditingController();
  final List<String> _savedVoiceNotes = [
    '20 koli semen aman, segel utuh, tiba gudang tepat waktu.',
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 4,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 3),
    );
  }

  @override
  void dispose() {
    _audioTimer?.cancel();
    _tabController.dispose();
    _emergencyContactCtrl.dispose();
    _issueDescCtrl.dispose();
    _warehouseInputCtrl.dispose();
    _voiceNoteCtrl.dispose();
    super.dispose();
  }

  void _toggleTripAudio(bool enable) {
    _audioTimer?.cancel();
    setState(() {
      _tripAudioRecording = enable;
      if (!enable) _audioSeconds = 0;
    });
    if (enable) {
      VoiceAlertHelper.instance.speakIndonesian(
        'Rekaman suara transparansi trip aktif.',
      );
      _audioTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _audioSeconds++);
      });
    }
  }

  void _launchFocusDriverMode() {
    VoiceAlertHelper.instance.speakIndonesian(
      'Driver Mode aktif. Fitur lain dikunci agar Anda fokus di jalan.',
    );
    Navigator.push(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _FocusDriverModeOverlay(
          emergencyPhone: _emergencyContactCtrl.text.trim(),
          onVoiceNoteSaved: (note) {
            setState(() => _savedVoiceNotes.insert(0, note));
          },
        ),
      ),
    );
  }

  void _startVoiceToText() {
    if (_listeningVoice) return;
    if (!SpeechInputHelper.instance.isSupported) {
      // Fallback cepat bila browser memblokir mic
      setState(() {
        _voiceNoteCtrl.text =
            'Bongkar muat selesai 15 koli dalam kondisi baik tanpa kerusakan.';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Mikrofon browser tidak tersedia — contoh teks catatan suara diisi otomatis.',
          ),
        ),
      );
      return;
    }
    setState(() => _listeningVoice = true);
    SpeechInputHelper.instance.startListening(
      onResult: (transcript) {
        if (!mounted) return;
        setState(() {
          _voiceNoteCtrl.text = transcript;
          _listeningVoice = false;
        });
      },
      onError: (err) {
        if (!mounted) return;
        setState(() => _listeningVoice = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
      },
      onEnd: () {
        if (mounted) setState(() => _listeningVoice = false);
      },
    );
  }

  Future<void> _showAddRecurringRouteDialog() async {
    final routeCtrl = TextEditingController(text: 'Jakarta → Bandung');
    final dayCtrl = TextEditingController(text: 'Setiap Senin • 06:00');
    final fleetCtrl = TextEditingController(text: 'Travel HiAce / MPV');

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tambah Rute Langganan'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: routeCtrl,
              decoration: const InputDecoration(labelText: 'Rute (Asal → Tujuan)'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: dayCtrl,
              decoration: const InputDecoration(labelText: 'Hari & Jam Rutin'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: fleetCtrl,
              decoration: const InputDecoration(labelText: 'Armada'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Simpan & Broadcast'),
          ),
        ],
      ),
    );

    if (ok == true && mounted) {
      setState(() {
        _recurringRoutes.insert(0, {
          'route': routeCtrl.text.trim(),
          'day': dayCtrl.text.trim(),
          'fleet': fleetCtrl.text.trim(),
          'auto_broadcast': true,
        });
      });
      try {
        final ch = _supabase.channel('recurring-route-matches').subscribe();
        await Future<void>.delayed(const Duration(milliseconds: 300));
        await ch.sendBroadcastMessage(
          event: 'route_broadcast',
          payload: {
            'route': routeCtrl.text.trim(),
            'day': dayCtrl.text.trim(),
            'fleet': fleetCtrl.text.trim(),
          },
        );
        await _supabase.removeChannel(ch);
      } catch (_) {}
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Rute langganan "${routeCtrl.text.trim()}" di-broadcast otomatis ke penumpang yang cocok!',
          ),
          backgroundColor: AppColors.goGreenDark,
        ),
      );
    }
    routeCtrl.dispose();
    dayCtrl.dispose();
    fleetCtrl.dispose();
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
          'Kepatuhan, Bonus & Kesehatan',
          style: TextStyle(color: Colors.white),
        ),
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          labelColor: AppColors.goGreenGlow,
          unselectedLabelColor: Colors.white70,
          indicatorColor: AppColors.goGreenGlow,
          tabs: const [
            Tab(text: 'Driver Mode & SOS'),
            Tab(text: 'Bonus & Loyalty'),
            Tab(text: 'Rute & Gudang'),
            Tab(text: 'Sehat & Suara'),
          ],
        ),
      ),
      body: AppViewport(
        child: TabBarView(
          controller: _tabController,
          children: [
            _buildComplianceDriverModeTab(),
            _buildBonusLoyaltyReferralTab(),
            _buildRecurringAndWarehouseTab(),
            _buildHealthAndVoiceTab(),
          ],
        ),
      ),
    );
  }

  // ==================== TAB 1: DRIVER MODE, AUDIO, SOS, ATURAN & LAPOR ====================
  Widget _buildComplianceDriverModeTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Driver Mode (Kunci Fokus di Jalan)
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [AppColors.darkInk, AppColors.goGreenDeep],
            ),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Row(
                children: [
                  Icon(Icons.lock_clock_rounded,
                      color: AppColors.goGreenGlow, size: 26),
                  SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Mode "Driver Mode" (Fokus di Jalan)',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 14.5,
                          ),
                        ),
                        Text(
                          'Mengunci akses menu lain agar fokus berkendara. Hanya tampil navigasi, catatan suara & SOS.',
                          style: TextStyle(color: Colors.white70, fontSize: 11.5),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.goGreen,
                ),
                onPressed: _launchFocusDriverMode,
                icon: const Icon(Icons.directions_car_rounded),
                label: const Text('Aktifkan Driver Mode Layar Penuh'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Rekaman Suara Transparansi + SOS ke Admin & Kontak Darurat
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.cardBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                activeTrackColor: AppColors.danger,
                title: Text(
                  _tripAudioRecording
                      ? 'Rekaman Suara Trip AKTIF (${_audioSeconds}s)'
                      : 'Rekaman Suara Saat Trip (Opsional)',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13.4,
                  ),
                ),
                subtitle: const Text(
                  'Terenkripsi & otomatis terhapus 7 hari sesuai aturan perlindungan data pribadi.',
                  style: TextStyle(fontSize: 11.2),
                ),
                value: _tripAudioRecording,
                onChanged: _toggleTripAudio,
              ),
              const Divider(height: 18),
              TextField(
                controller: _emergencyContactCtrl,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Kontak Darurat Keluarga (untuk SOS)',
                  isDense: true,
                  prefixIcon: Icon(Icons.contact_emergency_outlined),
                ),
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
                onPressed: () {
                  final phone =
                      normalizeWhatsAppPhone(_emergencyContactCtrl.text);
                  final msg = Uri.encodeComponent(
                    '*SOS DARURAT DRIVER*\nSaya membutuhkan bantuan segera. Lokasi dikirim otomatis ke Admin & Anda.',
                  );
                  DriverSafetyState.instance.addAuditLog(
                    event: 'SOS_FAMILY_ADMIN',
                    note:
                        'SOS dikirim ke Admin & Kontak Darurat ${_emergencyContactCtrl.text}',
                  );
                  launchUrl(
                    Uri.parse('https://wa.me/$phone?text=$msg'),
                    mode: LaunchMode.externalApplication,
                  );
                },
                icon: const Icon(Icons.emergency_rounded, size: 18),
                label: const Text('Kirim SOS ke Admin + Kontak Darurat'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Aturan Perjalanan & Sanksi Transparan + Lapor Masalah
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.cardBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Aturan Perjalanan & Sanksi Transparan',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
              ),
              const SizedBox(height: 6),
              const Text(
                '• Pembatalan sepihak setelah diterima: peringatan 1 → kredit penalti transparan.\n'
                '• Uji KIR / Pajak Expired > 7 hari: armada besar dijeda sementara hingga diperpanjang.\n'
                '• Menolak order di Job Pool (dengan alasan analitik): 0 hukuman & 0 penalti.',
                style: TextStyle(fontSize: 11.8, height: 1.4),
              ),
              const Divider(height: 20),
              const Text(
                'Lapor Masalah (Penumpang / Kendaraan / Sistem)',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                children: const ['Penumpang', 'Kendaraan', 'Sistem'].map((c) {
                  return ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(c),
                    selected: _issueCategory == c,
                    onSelected: (_) => setState(() => _issueCategory = c),
                  );
                }).toList(),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _issueDescCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Jelaskan kendala Anda...',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () {
                  if (_issueDescCtrl.text.trim().isEmpty) return;
                  DriverSafetyState.instance.addAuditLog(
                    event: 'ISSUE_REPORT_$_issueCategory'.toUpperCase(),
                    note: _issueDescCtrl.text.trim(),
                  );
                  _issueDescCtrl.clear();
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        'Laporan kategori $_issueCategory diterima tim Support Mitra!',
                      ),
                      backgroundColor: AppColors.goGreenDark,
                    ),
                  );
                },
                icon: const Icon(Icons.flag_outlined, size: 17),
                label: const Text('Kirim Laporan Masalah'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ==================== TAB 2: BONUS BENSIN, POIN LOYALTY & REFERRAL ====================
  Widget _buildBonusLoyaltyReferralTab() {
    const rewards = [
      ('asuransi_free', 'Asuransi Driver Gratis 1 Bulan', 800),
      ('voucher_solar', 'Voucher Solar / BBM Rp 50.000', 500),
      ('free_comm', 'Bebas Komisi Platform 1 Hari', 1200),
    ];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Poin Loyalty
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [AppColors.goPurple, Color(0xFF4C1D95)],
            ),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Row(
            children: [
              const Icon(Icons.stars_rounded, color: Colors.amber, size: 34),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Poin Loyalty Mitra',
                      style: TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                    Text(
                      '$_loyaltyPoints Poin',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const Text(
                      'Tukar poin untuk asuransi gratis, voucher bensin, atau bebas komisi!',
                      style: TextStyle(color: Colors.white70, fontSize: 11.2),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        ...rewards.map((r) {
          final canRedeem = _loyaltyPoints >= r.$3;
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppColors.cardBorder),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        r.$2,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.2,
                        ),
                      ),
                      Text(
                        '${r.$3} Poin',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.goPurple,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                FilledButton.tonal(
                  onPressed: canRedeem
                      ? () {
                          setState(() => _loyaltyPoints -= r.$3);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Berhasil menukar "${r.$2}"!'),
                              backgroundColor: AppColors.goGreenDark,
                            ),
                          );
                        }
                      : null,
                  child: const Text('Tukar'),
                ),
              ],
            ),
          );
        }),
        const SizedBox(height: 12),

        // Paket Bonus Bensin (10 Trip)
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
                'Paket Bonus Bensin & Servis',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
              ),
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.local_gas_station_rounded,
                    color: AppColors.goOrange),
                title: const Text(
                  'Selesaikan 10 Trip → Bonus Bensin Rp 100.000',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.8),
                ),
                subtitle: const Text('Progres: 10/10 Trip Siap Diklaim!'),
                trailing: FilledButton(
                  onPressed: _claimedBonuses.contains('bensin10')
                      ? null
                      : () {
                          setState(() => _claimedBonuses.add('bensin10'));
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Bonus Bensin Rp 100.000 masuk ke Dompet Mitra!',
                              ),
                              backgroundColor: AppColors.goGreenDark,
                            ),
                          );
                        },
                  child: Text(
                    _claimedBonuses.contains('bensin10') ? 'Diklaim ✓' : 'Klaim',
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Referral Driver
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: AppColors.goGreenSoft,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.goGreen.withValues(alpha: 0.4)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Program Referral Driver (Komisi Rp 150rb/Teman)',
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  fontSize: 13.8,
                  color: AppColors.goGreenDark,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Kode Referral Anda: $_referralCode • $_referredCount teman sudah bergabung!',
                style: const TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: _referralCode));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Kode referral disalin!'),
                          ),
                        );
                      },
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: const Text('Salin Kode'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () {
                        setState(() => _referredCount++);
                        final msg = Uri.encodeComponent(
                          'Gabung jadi Mitra Travel & Kargo pakai kode referral saya $_referralCode dan dapatkan bonus daftar pertama!',
                        );
                        launchUrl(
                          Uri.parse('https://wa.me/?text=$msg'),
                          mode: LaunchMode.externalApplication,
                        );
                      },
                      icon: const Icon(Icons.share_rounded, size: 16),
                      label: const Text('Ajak via WA'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ==================== TAB 3: RUTE LANGGANAN & CHAT GRUP GUDANG B2B ====================
  Widget _buildRecurringAndWarehouseTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Rute Langganan (Auto-Broadcast)',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
            ),
            TextButton.icon(
              onPressed: _showAddRecurringRouteDialog,
              icon: const Icon(Icons.add_circle_rounded, size: 17),
              label: const Text('Tambah'),
            ),
          ],
        ),
        ..._recurringRoutes.map((r) {
          final active = r['auto_broadcast'] == true;
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: active ? AppColors.goGreen : AppColors.cardBorder,
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        r['route'] as String,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.5,
                        ),
                      ),
                      Text(
                        '${r['day']} • ${r['fleet']}',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: active,
                  activeTrackColor: AppColors.goGreen,
                  onChanged: (v) => setState(() => r['auto_broadcast'] = v),
                ),
              ],
            ),
          );
        }),
        const SizedBox(height: 14),
        // Chat Grup Tim Gudang Kargo B2B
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
              const Row(
                children: [
                  Icon(Icons.groups_rounded, color: AppColors.goBlueDark),
                  SizedBox(width: 8),
                  Text(
                    'Chat Grup Tim Gudang (Kargo B2B)',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ..._warehouseChat.map((m) {
                final isMe = m['sender'] == 'Anda (Mitra)';
                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: isMe ? AppColors.goGreenSoft : AppColors.surfaceBg,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${m['sender']} • ${m['time']}',
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.goBlueDark,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(m['text']!, style: const TextStyle(fontSize: 12.4)),
                    ],
                  ),
                );
              }),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _warehouseInputCtrl,
                      decoration: const InputDecoration(
                        hintText: 'Kirim info ke Admin Gudang & PIC...',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    style: IconButton.styleFrom(
                      backgroundColor: AppColors.goGreen,
                    ),
                    onPressed: () {
                      final txt = _warehouseInputCtrl.text.trim();
                      if (txt.isEmpty) return;
                      setState(() {
                        _warehouseChat.add({
                          'sender': 'Anda (Mitra)',
                          'text': txt,
                          'time': 'Baru saja',
                        });
                        _warehouseInputCtrl.clear();
                      });
                    },
                    icon: const Icon(Icons.send_rounded, color: Colors.white),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ==================== TAB 4: KESEHATAN (ALARM 4 JAM) & VOICE-TO-TEXT ====================
  Widget _buildHealthAndVoiceTab() {
    final drivenMin = widget.activeWorkDuration.inMinutes;
    final progress4h = (drivenMin / 240).clamp(0.0, 1.0);
    final needBreak = drivenMin >= 240;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Aplikasi Kesehatan: Alarm 4 Jam
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: needBreak ? AppColors.dangerSoft : Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: needBreak ? AppColors.danger : AppColors.cardBorder,
            ),
            boxShadow: softCardShadow(),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.favorite_rounded,
                    color: needBreak ? AppColors.danger : AppColors.goGreen,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Kesehatan Driver & Alarm Istirahat 4 Jam',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13.8,
                      ),
                    ),
                  ),
                  Switch(
                    value: _fatigue4HourAlarm,
                    activeTrackColor: AppColors.goGreen,
                    onChanged: (v) => setState(() => _fatigue4HourAlarm = v),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Durasi mengemudi berkelanjutan: ${formatWorkDuration(widget.activeWorkDuration)} / 4 jam batas aman',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: progress4h,
                  minHeight: 8,
                  backgroundColor: AppColors.surfaceBg,
                  color: needBreak ? AppColors.danger : AppColors.goGreen,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Tips Sehat: Berhenti 15 menit setiap 4 jam, peregangan bahu/pinggang, dan minum air putih minimal 250 ml.',
                style: TextStyle(
                  fontSize: 11.4,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Voice-to-Text Catatan Bongkar Muat (Hands-Free)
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
              const Row(
                children: [
                  Icon(Icons.mic_rounded, color: AppColors.goBlueDark),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Voice-to-Text Catatan Bongkar-Muat',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                'Dikte catatan muatan tanpa mengetik saat di jalan/area bongkar.',
                style: TextStyle(
                  fontSize: 11.6,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _voiceNoteCtrl,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Hasil Transkrip Suara',
                  hintText: 'Tekan tombol Mikrofon lalu ucapkan catatan...',
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: _listeningVoice
                            ? AppColors.danger
                            : AppColors.goBlueDark,
                      ),
                      onPressed: _startVoiceToText,
                      icon: Icon(
                        _listeningVoice
                            ? Icons.graphic_eq_rounded
                            : Icons.mic_rounded,
                      ),
                      label: Text(
                        _listeningVoice ? 'Mendengarkan...' : 'Rekam Suara ID',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () {
                      final t = _voiceNoteCtrl.text.trim();
                      if (t.isEmpty) return;
                      setState(() {
                        _savedVoiceNotes.insert(0, t);
                        _voiceNoteCtrl.clear();
                      });
                      DriverSafetyState.instance.addAuditLog(
                        event: 'VOICE_LOADING_NOTE',
                        note: t,
                      );
                    },
                    child: const Text('Simpan'),
                  ),
                ],
              ),
              if (_savedVoiceNotes.isNotEmpty) ...[
                const Divider(height: 20),
                ..._savedVoiceNotes.map((n) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.notes_rounded,
                            size: 15, color: AppColors.goGreenDark),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(n, style: const TextStyle(fontSize: 12)),
                        ),
                      ],
                    ),
                  );
                }),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// Layar Fokus "Driver Mode" — Mengunci akses fitur lain agar fokus penuh di jalan.
class _FocusDriverModeOverlay extends StatefulWidget {
  final String emergencyPhone;
  final ValueChanged<String> onVoiceNoteSaved;

  const _FocusDriverModeOverlay({
    required this.emergencyPhone,
    required this.onVoiceNoteSaved,
  });

  @override
  State<_FocusDriverModeOverlay> createState() =>
      _FocusDriverModeOverlayState();
}

class _FocusDriverModeOverlayState extends State<_FocusDriverModeOverlay> {
  String _lastVoice = 'Ketuk tombol mikrofon untuk catatan bongkar-muat hands-free';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.darkInk,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.lock_rounded, color: AppColors.goGreenGlow),
                      SizedBox(width: 8),
                      Text(
                        'DRIVER MODE AKTIF',
                        style: TextStyle(
                          color: AppColors.goGreenGlow,
                          fontWeight: FontWeight.w900,
                          fontSize: 15,
                        ),
                      ),
                    ],
                  ),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white54),
                    ),
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Buka Kunci'),
                  ),
                ],
              ),
              const Spacer(),
              const Icon(
                Icons.navigation_rounded,
                color: AppColors.goGreenGlow,
                size: 72,
              ),
              const SizedBox(height: 16),
              const Text(
                'Fokus Berkendara • Fitur Lain Dikunci',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                _lastVoice,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 13.5),
              ),
              const Spacer(),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.goBlueDark,
                  padding: const EdgeInsets.symmetric(vertical: 18),
                ),
                onPressed: () {
                  const note =
                      'Catatan Driver Mode: Perjalanan lancar, muatan aman.';
                  setState(() => _lastVoice = 'Tersimpan: "$note"');
                  widget.onVoiceNoteSaved(note);
                  VoiceAlertHelper.instance.speakIndonesian(
                    'Catatan suara tersimpan.',
                  );
                },
                icon: const Icon(Icons.mic_rounded, size: 24),
                label: const Text(
                  'DICTE CATATAN SUARA (HANDS-FREE)',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.danger,
                  padding: const EdgeInsets.symmetric(vertical: 18),
                ),
                onPressed: () {
                  VoiceAlertHelper.instance.speakIndonesian(
                    'Mengirim sinyal darurat S O S.',
                  );
                  launchUrl(Uri.parse('tel:110'));
                },
                icon: const Icon(Icons.emergency_rounded, size: 24),
                label: const Text(
                  'PANIC BUTTON / SOS DARURAT',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
