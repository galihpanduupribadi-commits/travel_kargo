import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher/url_launcher.dart';
import 'app_theme.dart';
import 'driver_live_tracking_screen.dart';
import 'driver_route_map_screen.dart';
import 'driver_safety_screen.dart';
import 'epod_capture_screen.dart';
import 'format_utils.dart';
import 'order_chat_screen.dart';
import 'tronton_bid_mode_screen.dart';

/// 3. Manajemen Order Mitra Lengkap:
/// - Job Pool di sekitar (jarak, estimasi penghasilan, jenis barang)
/// - Terima / Tolak Cepat: geser/slide (Dismissible) ATAU tombol besar
/// - Alasan tolak order (dokumentasi analitik, bukan hukuman)
/// - Detail order lengkap (alamat jemput/drop, dimensi + foto, catatan, kursi, kontak)
/// - Navigasi integrasi: Google Maps / Waze / Rute Optimal
/// - Multi-Trip View (kelompokkan >1 order per trip/koridor)
/// - Milestone Checklist 6 langkah eksplisit + Bid Mode Tronton/Kargo
class DriverOrderManagementScreen extends StatefulWidget {
  final int initialTab;
  final List<dynamic> activeOrders;
  final List<dynamic> activeTrips;
  final double radiusKm;
  final String onlineMode;
  final VoidCallback? onOrdersUpdated;

  const DriverOrderManagementScreen({
    super.key,
    this.initialTab = 0,
    required this.activeOrders,
    required this.activeTrips,
    this.radiusKm = 50,
    this.onlineMode = 'penumpang',
    this.onOrdersUpdated,
  });

  @override
  State<DriverOrderManagementScreen> createState() =>
      _DriverOrderManagementScreenState();
}

class _DriverOrderManagementScreenState
    extends State<DriverOrderManagementScreen>
    with SingleTickerProviderStateMixin {
  final _supabase = Supabase.instance.client;
  late final TabController _tabController;

  // Job Pool lokal + realtime broadcast
  late List<Map<String, dynamic>> _poolOrders;
  final List<Map<String, dynamic>> _rejectedAnalyticsLog = [];

  // Progress checklist 6 langkah per orderId (0..5)
  final Map<String, int> _checklistStepByOrder = {};
  final Set<String> _updatingIds = {};

  static const List<String> _sixMilestones = [
    'Konfirmasi penjemputan',
    'Tiba di titik jemput',
    'Bongkar-muat selesai',
    'Dalam perjalanan',
    'Tiba di tujuan',
    'Serah terima selesai',
  ];

  static const List<String> _rejectReasons = [
    'Jarak jemput terlalu jauh dari posisi saat ini',
    'Muatan melebihi kapasitas / dimensi bak armada',
    'Estimasi tarif belum masuk margin solar & tol',
    'Sedang antre bongkar-muat order lain',
    'Akses jalan sempit / tidak muat truk besar',
    'Sedang istirahat / di luar jam operasional',
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 2),
    );
    _poolOrders = [
      {
        'id': 'ORD-POOL-101',
        'service_type': 'full_cargo',
        'vehicle_mode': 'truk',
        'item_type': 'Material Proyek: Pasir & Semen (10 Ton)',
        'dimensions': '420 × 200 × 130 cm • 10,9 m³',
        'seats': 0,
        'distance_km': 4.6,
        'gross_price': 1250000,
        'est_net_income': 1125000,
        'pickup_address': 'Quarry Tangkiling Km 30, Palangka Raya',
        'dropoff_address': 'Proyek Perumahan Tjilik Riwut Km 9',
        'notes': 'Akses jalan beton lebar • Bawa terpal • Bayar Transfer',
        'contact_name': 'Pak Hendra (Site Manager)',
        'contact_phone': '081255443322',
        'photo_tag': 'Foto tumpukan semen & pasir terlampir',
      },
      {
        'id': 'ORD-POOL-102',
        'service_type': 'seat',
        'vehicle_mode': 'penumpang',
        'item_type': 'Travel Penumpang (4 Kursi + 3 Koper)',
        'dimensions': 'Bagasi 3 koper sedang + 1 kardus oleh-oleh',
        'seats': 4,
        'distance_km': 2.8,
        'gross_price': 640000,
        'est_net_income': 544000,
        'pickup_address': 'Jl. RTA Milono Km 3 No. 18, Palangka Raya',
        'dropoff_address': 'Bandara Syamsudin Noor, Banjarmasin',
        'notes': 'Jemput tepat jam 07:00 • Pembayaran QRIS • AC dingin',
        'contact_name': 'Ibu Ratna Sari',
        'contact_phone': '081344556677',
        'photo_tag': 'Foto bagasi koper terlampir',
      },
      {
        'id': 'ORD-POOL-103',
        'service_type': 'full_cargo',
        'vehicle_mode': 'tronton',
        'item_type': 'Kargo B2B: Baja Ringan & Pipa (22 Ton)',
        'dimensions': '900 × 235 × 200 cm • 42,3 m³',
        'seats': 0,
        'distance_km': 11.4,
        'gross_price': 6400000,
        'est_net_income': 5760000,
        'pickup_address': 'Depo Baja Km 12, Palangka Raya',
        'dropoff_address': 'Kawasan Industri Pelabuhan Sampit',
        'notes': 'Bisa Bid Mode • Wajib Uji KIR aktif • DP 30% di muka',
        'contact_name': 'PT Mega Baja (Bpk. Darmawan)',
        'contact_phone': '081122334455',
        'photo_tag': 'Foto muatan baja & surat jalan terlampir',
      },
      {
        'id': 'ORD-POOL-104',
        'service_type': 'parcel',
        'vehicle_mode': 'pickup',
        'item_type': 'Barang Dapur & Stok Restoran (18 Koli)',
        'dimensions': '210 × 145 × 110 cm • 3,3 m³ • 920 Kg',
        'seats': 0,
        'distance_km': 3.5,
        'gross_price': 310000,
        'est_net_income': 263500,
        'pickup_address': 'Gudang Pasar Kahayan, Palangka Raya',
        'dropoff_address': 'Resto Borneo Jl. Yos Sudarso & Cabang Km 5',
        'notes': 'FRAGILE • Multi-drop 2 cabang • COD di tujuan akhir',
        'contact_name': 'Chef Dimas (Dapur Borneo)',
        'contact_phone': '085299887766',
        'photo_tag': 'Foto 18 koli kardus berlabel terlampir',
      },
    ];

    for (final raw in widget.activeOrders) {
      final o = Map<String, dynamic>.from(raw as Map);
      final id = (o['id'] ?? '').toString();
      _checklistStepByOrder[id] = _statusToSixStep(
        (o['status'] ?? 'pending').toString(),
      );
    }
  }

  int _statusToSixStep(String status) {
    switch (status.trim().toLowerCase()) {
      case 'confirmed':
        return 0; // Konfirmasi penjemputan
      case 'pickup_arrived':
        return 1; // Tiba di titik jemput
      case 'loading':
        return 2; // Bongkar-muat selesai
      case 'ongoing':
      case 'in_progress':
        return 3; // Dalam perjalanan
      case 'arrived':
        return 4; // Tiba di tujuan
      case 'completed':
      case 'done':
      case 'selesai':
        return 5; // Serah terima selesai
      default:
        return -1;
    }
  }

  String _sixStepToDbStatus(int stepIndex) {
    switch (stepIndex) {
      case 0:
      case 1:
        return 'confirmed';
      case 2:
        return 'loading';
      case 3:
        return 'ongoing';
      case 4:
        return 'arrived';
      case 5:
        return 'completed';
      default:
        return 'confirmed';
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  // ==================== NAVIGASI INTEGRASI: GOOGLE MAPS & WAZE ====================
  Future<void> _openGoogleMapsNav(String address) async {
    final pt = extractLatLngFromAddress(address);
    final dest = pt != null
        ? '${pt.latitude},${pt.longitude}'
        : Uri.encodeComponent(cleanAddress(address));
    final uri = Uri.parse(
      'https://www.google.com/maps/dir/?api=1&destination=$dest&travelmode=driving',
    );
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _openWazeNav(String address) async {
    final pt = extractLatLngFromAddress(address);
    final uri = pt != null
        ? Uri.parse(
            'https://waze.com/ul?ll=${pt.latitude},${pt.longitude}&navigate=yes',
          )
        : Uri.parse(
            'https://waze.com/ul?q=${Uri.encodeComponent(cleanAddress(address))}&navigate=yes',
          );
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _openContactCall(String? phone) async {
    final digits = (phone ?? '').replaceAll(RegExp(r'[^0-9+]'), '');
    if (digits.isEmpty) return;
    await launchUrl(Uri.parse('tel:$digits'));
  }

  Future<void> _openContactWhatsApp(String? phone, String orderRef) async {
    final wa = normalizeWhatsAppPhone(phone);
    if (wa.isEmpty) return;
    final msg = Uri.encodeComponent(
      'Halo, saya Mitra Driver Travel & Kargo untuk pesanan $orderRef.',
    );
    await launchUrl(
      Uri.parse('https://wa.me/$wa?text=$msg'),
      mode: LaunchMode.externalApplication,
    );
  }

  // ==================== TERIMA / TOLAK CEPAT + ALASAN ANALITIK ====================
  Future<void> _acceptPoolOrder(Map<String, dynamic> order) async {
    setState(() {
      order['accepted'] = true;
      _poolOrders.remove(order);
    });
    DriverSafetyState.instance.addAuditLog(
      event: 'ORDER_ACCEPTED',
      note:
          'Menerima order Job Pool ${order['id']} (${order['item_type']}) • Est. ${formatRupiah(order['est_net_income'])}',
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Order ${order['id']} DITERIMA! Estimasi bersih ${formatRupiah(order['est_net_income'])}.',
        ),
        backgroundColor: AppColors.goGreenDark,
      ),
    );
  }

  Future<bool> _rejectOrderWithAnalyticsReason(
    Map<String, dynamic> order,
  ) async {
    String selectedReason = _rejectReasons.first;
    final noteCtrl = TextEditingController();

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            4,
            20,
            MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Alasan Menolak Order',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.goBlueSoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.analytics_outlined,
                          size: 18, color: AppColors.goBlueDark),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Hanya untuk dokumentasi analitik tarif & rute — BUKAN hukuman dan tidak menurunkan rating Anda.',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.goBlueDark,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                ..._rejectReasons.map((r) {
                  final sel = selectedReason == r;
                  return ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      sel
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_off_rounded,
                      color: sel ? AppColors.goGreen : AppColors.textSecondary,
                      size: 20,
                    ),
                    title: Text(
                      r,
                      style: TextStyle(
                        fontSize: 12.8,
                        fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                    onTap: () => setModal(() => selectedReason = r),
                  );
                }),
                TextField(
                  controller: noteCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Catatan Tambahan (Opsional)',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('Batal'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.danger,
                        ),
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('Konfirmasi Tolak'),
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

    final extra = noteCtrl.text.trim();
    noteCtrl.dispose();

    if (confirmed == true && mounted) {
      setState(() {
        _poolOrders.remove(order);
        _rejectedAnalyticsLog.insert(0, {
          'order_id': order['id'],
          'reason': selectedReason,
          'note': extra,
          'time': formatDepartureTime(DateTime.now().toIso8601String()),
        });
      });
      DriverSafetyState.instance.addAuditLog(
        event: 'ORDER_REJECTED_ANALYTICS',
        note:
            'Tolak order ${order['id']} • Alasan: $selectedReason${extra.isNotEmpty ? ' ($extra)' : ''}',
      );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Order ${order['id']} dilewati. Alasan dicatat untuk analitik rute (tanpa penalti).',
          ),
        ),
      );
      return true;
    }
    return false;
  }

  // ==================== DETAIL ORDER LENGKAP MODAL ====================
  void _showCompleteOrderDetail(Map<String, dynamic> o, {bool isPool = false}) {
    final oid = (o['id'] ?? '').toString();
    final shortId = oid.length > 8 ? oid.substring(0, 8) : oid;
    final pickup = cleanAddress(o['pickup_address']);
    final dropoff = cleanAddress(o['dropoff_address']);
    final desc = (o['item_description'] ?? o['notes'] ?? '-').toString();
    final photoMatch = RegExp(r'Foto:\s*(https?://\S+)').firstMatch(desc);
    final photoUrl = photoMatch?.group(1);
    final contactName =
        (o['contact_name'] ?? o['customer_name'] ?? 'Pelanggan').toString();
    final contactPhone =
        (o['contact_phone'] ?? o['customer_phone'])?.toString();
    final seats = (o['seats'] ?? o['seats_booked'] ?? 0);
    final dim = (o['dimensions'] ?? o['item_type'] ?? serviceTypeLabel(o['service_type']))
        .toString();

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 26),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Detail Order #$shortId',
                    style: const TextStyle(
                      fontSize: 17.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    formatRupiah(o['total_price'] ?? o['gross_price']),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                      color: AppColors.goGreenDark,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _detailRow('Alamat Jemput', pickup),
              _detailRow('Alamat Drop', dropoff),
              _detailRow('Dimensi / Jenis', dim),
              if (seats is num && seats > 0)
                _detailRow('Jumlah Kursi', '$seats Kursi Penumpang'),
              _detailRow('Catatan Khusus', desc),
              _detailRow(
                'Kontak Pelanggan',
                '$contactName (${contactPhone != null && contactPhone.isNotEmpty ? contactPhone : 'Via Chat In-App'})',
              ),
              const SizedBox(height: 10),
              // Foto Barang (jika ada URL atau preview bukti foto)
              if (photoUrl != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Image.network(
                    photoUrl,
                    height: 145,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                )
              else
                Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.cardBorder),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.photo_library_outlined,
                          color: AppColors.goBlueDark, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          (o['photo_tag'] ??
                                  'Foto validasi dimensi & muatan siap diperiksa saat muat.')
                              .toString(),
                          style: const TextStyle(
                            fontSize: 11.8,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 12),
              const Text(
                'Navigasi Integrasi:',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () =>
                          _openGoogleMapsNav((o['pickup_address'] ?? pickup).toString()),
                      icon: const Icon(Icons.map_rounded, size: 16),
                      label: const Text('G-Maps'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () =>
                          _openWazeNav((o['pickup_address'] ?? pickup).toString()),
                      icon: const Icon(Icons.navigation_rounded, size: 16),
                      label: const Text('Waze'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => DriverRouteMapScreen(
                              activeOrders: widget.activeOrders
                                  .map((e) => Map<String, dynamic>.from(e as Map))
                                  .toList(),
                            ),
                          ),
                        );
                      },
                      icon: const Icon(Icons.alt_route_rounded, size: 16),
                      label: const Text('Rute'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (contactPhone != null && contactPhone.isNotEmpty)
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _openContactCall(contactPhone),
                        icon: const Icon(Icons.call_rounded, size: 16),
                        label: const Text('Telepon'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF16A34A),
                        ),
                        onPressed: () =>
                            _openContactWhatsApp(contactPhone, '#$shortId'),
                        icon: const Icon(Icons.chat_rounded, size: 16),
                        label: const Text('WhatsApp'),
                      ),
                    ),
                  ],
                ),
              if (isPool) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.danger,
                        ),
                        onPressed: () {
                          Navigator.pop(ctx);
                          _rejectOrderWithAnalyticsReason(o);
                        },
                        child: const Text('Tolak Order'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: FilledButton(
                        onPressed: () {
                          Navigator.pop(ctx);
                          _acceptPoolOrder(o);
                        },
                        child: const Text('Terima Order Sekarang'),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _detailRow(String k, String v) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 112,
            child: Text(
              k,
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.textSecondary,
              ),
            ),
          ),
          Expanded(
            child: Text(
              v,
              style: const TextStyle(
                fontSize: 12.4,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ==================== UPDATE MILESTONE CHECKLIST 6 LANGKAH ====================
  Future<void> _advanceOrderMilestone(
    Map<String, dynamic> order,
    int stepIdx,
  ) async {
    final oid = (order['id'] ?? '').toString();
    if (oid.isEmpty || _updatingIds.contains(oid)) return;
    setState(() => _updatingIds.add(oid));

    final dbStatus = _sixStepToDbStatus(stepIdx);
    try {
      await _supabase
          .from('orders')
          .update({'status': dbStatus})
          .eq('id', oid);
      if (mounted) {
        setState(() {
          _checklistStepByOrder[oid] = stepIdx;
          order['status'] = dbStatus;
        });
      }
      DriverSafetyState.instance.addAuditLog(
        event: 'MILESTONE_CHECKLIST',
        orderId: oid,
        note: 'Checklist #${oid.substring(0, oid.length > 8 ? 8 : oid.length)}: ${_sixMilestones[stepIdx]}',
      );
      widget.onOrdersUpdated?.call();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Checklist diperbarui: ${_sixMilestones[stepIdx]} ✓'),
            backgroundColor: AppColors.goGreenDark,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Gagal update milestone: $e'),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _updatingIds.remove(oid));
    }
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
          'Manajemen Order Mitra',
          style: TextStyle(color: Colors.white),
        ),
        bottom: TabBar(
          controller: _tabController,
          labelColor: AppColors.goGreenGlow,
          unselectedLabelColor: Colors.white70,
          indicatorColor: AppColors.goGreenGlow,
          tabs: [
            Tab(text: 'Job Pool (${_poolOrders.length})'),
            Tab(text: 'Multi-Trip (${widget.activeOrders.length})'),
            const Tab(text: 'Bid Tronton'),
          ],
        ),
      ),
      body: AppViewport(
        child: TabBarView(
          controller: _tabController,
          children: [
            _buildJobPoolSwipeTab(),
            _buildMultiTripChecklistTab(),
            const DriverTrontonBidScreen(),
          ],
        ),
      ),
    );
  }

  // ==================== TAB 1: JOB POOL + GESER TERIMA / TOLAK CEPAT ====================
  Widget _buildJobPoolSwipeTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.goGreenSoft,
            borderRadius: BorderRadius.circular(14),
          ),
          child: const Row(
            children: [
              Icon(Icons.swipe_rounded, color: AppColors.goGreenDark, size: 19),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Geser Kanan untuk TERIMA cepat • Geser Kiri untuk TOLAK (analitik), atau tekan tombol besar di kartu.',
                  style: TextStyle(
                    fontSize: 11.6,
                    fontWeight: FontWeight.w700,
                    color: AppColors.goGreenDark,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (_poolOrders.isEmpty)
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.cardBorder),
            ),
            child: const Center(
              child: Text(
                'Semua order Job Pool di sekitar sudah diproses!',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
          )
        else
          ..._poolOrders.map((o) {
            final id = o['id'].toString();
            return Dismissible(
              key: ValueKey(id),
              background: Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.symmetric(horizontal: 22),
                alignment: Alignment.centerLeft,
                decoration: BoxDecoration(
                  color: AppColors.goGreen,
                  borderRadius: BorderRadius.circular(22),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.check_circle_rounded, color: Colors.white, size: 28),
                    SizedBox(width: 8),
                    Text(
                      'TERIMA ORDER',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
              secondaryBackground: Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.symmetric(horizontal: 22),
                alignment: Alignment.centerRight,
                decoration: BoxDecoration(
                  color: AppColors.danger,
                  borderRadius: BorderRadius.circular(22),
                ),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text(
                      'TOLAK ORDER',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                        fontSize: 14,
                      ),
                    ),
                    SizedBox(width: 8),
                    Icon(Icons.cancel_rounded, color: Colors.white, size: 28),
                  ],
                ),
              ),
              confirmDismiss: (direction) async {
                if (direction == DismissDirection.startToEnd) {
                  await _acceptPoolOrder(o);
                  return false; // sudah dihapus di _acceptPoolOrder
                } else {
                  await _rejectOrderWithAnalyticsReason(o);
                  return false; // sudah dihapus jika dikonfirmasi
                }
              },
              child: Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(15),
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
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.goBlueSoft,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '${o['distance_km']} km dari Anda',
                            style: const TextStyle(
                              fontSize: 10.8,
                              fontWeight: FontWeight.w800,
                              color: AppColors.goBlueDark,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.goGreenSoft,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            'Bersih ${formatRupiah(o['est_net_income'])}',
                            style: const TextStyle(
                              fontSize: 10.8,
                              fontWeight: FontWeight.w800,
                              color: AppColors.goGreenDark,
                            ),
                          ),
                        ),
                        const Spacer(),
                        TextButton(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          onPressed: () =>
                              _showCompleteOrderDetail(o, isPool: true),
                          child: const Text('Detail'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      o['item_type'].toString(),
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14.5,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${o['pickup_address']} → ${o['dropoff_address']}',
                      style: const TextStyle(
                        fontSize: 12.2,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      '${o['dimensions']} • ${o['notes']}',
                      style: const TextStyle(
                        fontSize: 11.4,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    // Tombol Besar Terima / Tolak Cepat + Navigasi
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.danger,
                              side: BorderSide(
                                color: AppColors.danger.withValues(alpha: 0.45),
                              ),
                              minimumSize: const Size(0, 44),
                            ),
                            onPressed: () =>
                                _rejectOrderWithAnalyticsReason(o),
                            icon: const Icon(Icons.close_rounded, size: 18),
                            label: const Text('Tolak'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 44),
                            ),
                            onPressed: () => _acceptPoolOrder(o),
                            icon: const Icon(Icons.check_rounded, size: 19),
                            label: Text(
                              'Terima (${formatRupiah(o['gross_price'])})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }),
        if (_rejectedAnalyticsLog.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            'Catatan Analitik Tolak Order (${_rejectedAnalyticsLog.length})',
            style: const TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 13.5,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          ..._rejectedAnalyticsLog.map((r) {
            return Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.cardBorder),
              ),
              child: Text(
                '${r['order_id']} • ${r['reason']} (${r['time']})',
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppColors.textSecondary,
                ),
              ),
            );
          }),
        ],
      ],
    );
  }

  // ==================== TAB 2: MULTI-TRIP VIEW & MILESTONE CHECKLIST ====================
  Widget _buildMultiTripChecklistTab() {
    if (widget.activeOrders.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.layers_outlined,
                  size: 42, color: AppColors.textSecondary),
              const SizedBox(height: 10),
              const Text(
                'Belum ada order aktif di Multi-Trip View.',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 10),
              FilledButton.tonal(
                onPressed: () => _tabController.animateTo(0),
                child: const Text('Cari Order di Job Pool'),
              ),
            ],
          ),
        ),
      );
    }

    // Kelompokkan >1 order sekaligus berdasarkan trip_id
    final Map<String, List<Map<String, dynamic>>> groupedByTrip = {};
    for (final raw in widget.activeOrders) {
      final o = Map<String, dynamic>.from(raw as Map);
      final key = (o['trip_id']?.toString().isNotEmpty == true)
          ? o['trip_id'].toString()
          : 'direct';
      groupedByTrip.putIfAbsent(key, () => []).add(o);
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: groupedByTrip.entries.toList().asMap().entries.map((entry) {
        final groupIdx = entry.key + 1;
        final tripId = entry.value.key;
        final orders = entry.value.value;
        final first = orders.first;
        final routeTitle =
            first['origin_city'] != null && first['dest_city'] != null
                ? '${first['origin_city']} → ${first['dest_city']}'
                : 'Grup Trip #$groupIdx';
        final totalValue = orders.fold<num>(
          0,
          (sum, o) => sum + ((o['total_price'] as num?) ?? 0),
        );

        return Container(
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: orders.length > 1
                  ? AppColors.goGreen
                  : AppColors.cardBorder,
              width: orders.length > 1 ? 1.5 : 1,
            ),
            boxShadow: softCardShadow(),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.goGreenSoft,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      orders.length > 1
                          ? 'MULTI-TRIP • ${orders.length} ORDER'
                          : 'TRIP #$groupIdx • 1 ORDER',
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w900,
                        color: AppColors.goGreenDark,
                      ),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    formatRupiah(totalValue),
                    style: const TextStyle(
                      fontWeight: FontWeight.w900,
                      color: AppColors.goGreenDark,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      routeTitle,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 34),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => DriverRouteMapScreen(
                            activeOrders: orders,
                            tripTitle: '$routeTitle (${orders.length} Order)',
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.alt_route_rounded, size: 15),
                    label: const Text('Peta Rute', style: TextStyle(fontSize: 11.5)),
                  ),
                ],
              ),
              const Divider(height: 18),
              ...orders.map((o) => _buildActiveOrderChecklistCard(o, tripId)),
            ],
          ),
        );
      }).toList(),
    );
  }

  Widget _buildActiveOrderChecklistCard(
    Map<String, dynamic> o,
    String tripId,
  ) {
    final oid = (o['id'] ?? '').toString();
    final shortId = oid.length > 8 ? oid.substring(0, 8) : oid;
    final curStep = _checklistStepByOrder[oid] ??
        _statusToSixStep((o['status'] ?? 'pending').toString());
    final customerName = (o['customer_name'] ?? 'Pelanggan').toString();
    final pickup = cleanAddress(o['pickup_address']);
    final dropoff = cleanAddress(o['dropoff_address']);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '#$shortId • $customerName',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                  ),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () => _showCompleteOrderDetail(o),
                child: const Text('Detail Lengkap'),
              ),
            ],
          ),
          Text(
            '$pickup → $dropoff',
            style: const TextStyle(
              fontSize: 11.8,
              color: AppColors.textSecondary,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 8),
          // 6-Step Milestone Checklist
          const Text(
            'Milestone Checklist (Ketuk untuk Centang):',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 11.8),
          ),
          const SizedBox(height: 4),
          ...List.generate(_sixMilestones.length, (idx) {
            final done = idx <= curStep;
            final isNext = idx == curStep + 1;
            return InkWell(
              onTap: _updatingIds.contains(oid)
                  ? null
                  : () => _advanceOrderMilestone(o, idx),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 3.5),
                child: Row(
                  children: [
                    Icon(
                      done
                          ? Icons.check_box_rounded
                          : (isNext
                              ? Icons.indeterminate_check_box_outlined
                              : Icons.check_box_outline_blank_rounded),
                      size: 18,
                      color: done
                          ? AppColors.goGreen
                          : (isNext
                              ? AppColors.goBlueDark
                              : AppColors.textSecondary),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        '${idx + 1}. ${_sixMilestones[idx]}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight:
                              (done || isNext) ? FontWeight.w700 : FontWeight.w500,
                          color: done
                              ? AppColors.goGreenDark
                              : (isNext
                                  ? AppColors.textPrimary
                                  : AppColors.textSecondary),
                        ),
                      ),
                    ),
                    if (isNext)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.goBlueSoft,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text(
                          'Berikutnya',
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                            color: AppColors.goBlueDark,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          }),
          const SizedBox(height: 8),
          // Navigasi Integrasi (Google Maps, Waze, Live, e-POD, Chat)
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ActionChip(
                visualDensity: VisualDensity.compact,
                avatar: const Icon(Icons.map_rounded, size: 15),
                label: const Text('G-Maps', style: TextStyle(fontSize: 11.2)),
                onPressed: () => _openGoogleMapsNav(
                  (o['pickup_address'] ?? pickup).toString(),
                ),
              ),
              ActionChip(
                visualDensity: VisualDensity.compact,
                avatar: const Icon(Icons.navigation_rounded, size: 15),
                label: const Text('Waze', style: TextStyle(fontSize: 11.2)),
                onPressed: () =>
                    _openWazeNav((o['pickup_address'] ?? pickup).toString()),
              ),
              ActionChip(
                visualDensity: VisualDensity.compact,
                avatar: const Icon(Icons.draw_rounded, size: 15),
                label: const Text('e-POD', style: TextStyle(fontSize: 11.2)),
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => EpodCaptureScreen(order: o),
                    ),
                  );
                },
              ),
              ActionChip(
                visualDensity: VisualDensity.compact,
                avatar: const Icon(Icons.radar_rounded, size: 15),
                label: const Text('Live GPS', style: TextStyle(fontSize: 11.2)),
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => DriverLiveTrackingScreen(order: o),
                    ),
                  );
                },
              ),
              ActionChip(
                visualDensity: VisualDensity.compact,
                avatar: const Icon(Icons.chat_bubble_outline_rounded, size: 15),
                label: const Text('Chat', style: TextStyle(fontSize: 11.2)),
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => OrderChatScreen(
                        bookingId: oid,
                        peerName: customerName,
                        peerPhone: o['customer_phone']?.toString(),
                        isOrderActive: true,
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}
