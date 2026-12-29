import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app_theme.dart';
import 'chat_notifier.dart';
import 'format_utils.dart';
import 'invoice_efaktur_screen.dart';
import 'order_chat_screen.dart';
import 'order_tracking_screen.dart';
import 'service_return_screen.dart';
import 'service_trips_screen.dart';
import 'shipping_label_screen.dart';

class MyBookingsScreen extends StatefulWidget {
  final bool embedded;
  final int refreshSignal;

  const MyBookingsScreen({
    super.key,
    this.embedded = false,
    this.refreshSignal = 0,
  });

  @override
  State<MyBookingsScreen> createState() => _MyBookingsScreenState();
}

class _MyBookingsScreenState extends State<MyBookingsScreen>
    with SingleTickerProviderStateMixin {
  final _supabase = Supabase.instance.client;
  late final TabController _tabController;
  Future<List<Map<String, dynamic>>>? _ordersFuture;
  RealtimeChannel? _ordersChannel;
  final Set<String> _cancellingIds = <String>{};
  String _categoryFilter = 'all'; // all | passenger | cargo

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _ordersFuture = _loadOrders();
    _subscribeOrdersRealtime();
  }

  @override
  void didUpdateWidget(covariant MyBookingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshSignal != widget.refreshSignal) {
      _refresh();
    }
  }

  void _subscribeOrdersRealtime() {
    final uid = _supabase.auth.currentUser?.id;
    if (uid == null) return;
    _ordersChannel = _supabase
        .channel('customer-orders-sync-$uid')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'orders',
          callback: (_) {
            if (mounted) _refresh();
          },
        )
        .subscribe();
  }

  @override
  void dispose() {
    if (_ordersChannel != null) {
      _supabase.removeChannel(_ordersChannel!);
    }
    _tabController.dispose();
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _loadOrders() async {
    final uid = _supabase.auth.currentUser?.id;
    if (uid == null) return const [];

    final rows = await _supabase
        .from('orders')
        .select()
        .eq('customer_id', uid)
        .order('id', ascending: false);
    final orders = (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    final tripIds = orders
        .map((o) => o['trip_id']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();

    if (tripIds.isNotEmpty) {
      try {
        final tripsRes = await _supabase
            .from('trips')
            .select(
              'id, driver_id, origin_city, dest_city, departure_time, vehicles(vehicle_type)',
            )
            .inFilter('id', tripIds);

        final tripMap = <String, Map<String, dynamic>>{};
        final driverIds = <String>{};
        for (final t in (tripsRes as List<dynamic>)) {
          final tMap = Map<String, dynamic>.from(t as Map);
          final tid = tMap['id']?.toString() ?? '';
          if (tid.isNotEmpty) tripMap[tid] = tMap;
          final did = tMap['driver_id']?.toString() ?? '';
          if (did.isNotEmpty) driverIds.add(did);
        }

        final driverMap = <String, Map<String, dynamic>>{};
        if (driverIds.isNotEmpty) {
          try {
            final usersRes = await _supabase
                .from('users')
                .select('id, full_name, phone')
                .inFilter('id', driverIds.toList());
            for (final u in (usersRes as List<dynamic>)) {
              final uMap = Map<String, dynamic>.from(u as Map);
              final did = uMap['id']?.toString() ?? '';
              if (did.isNotEmpty) driverMap[did] = uMap;
            }
          } catch (_) {}
        }

        for (final o in orders) {
          final tid = o['trip_id']?.toString() ?? '';
          final trip = tripMap[tid];
          if (trip != null) {
            o['origin_city'] ??= trip['origin_city'];
            o['dest_city'] ??= trip['dest_city'];
            o['departure_time'] ??= trip['departure_time'];
            final veh = trip['vehicles'] is Map ? trip['vehicles'] as Map : null;
            if (veh != null) {
              o['vehicle_type'] ??= veh['vehicle_type'];
            }
            final did = trip['driver_id']?.toString() ?? '';
            if (did.isNotEmpty) o['driver_id'] ??= did;
            final driver = driverMap[did];
            if (driver != null) {
              o['driver_name'] ??= driver['full_name'];
              o['driver_phone'] ??= driver['phone'];
            }
          }
        }
      } catch (_) {}
    }

    try {
      final ratingsRes = await _supabase
          .from('order_ratings')
          .select('order_id, rating, review, tags, created_at')
          .eq('customer_id', uid);
      for (final r in (ratingsRes as List<dynamic>)) {
        final m = Map<String, dynamic>.from(r as Map);
        final oid = m['order_id']?.toString() ?? '';
        if (oid.isNotEmpty) {
          CustomerServiceState.instance.orderReviews[oid] = {
            'rating': (m['rating'] as num?)?.toInt() ?? 5,
            'comment': (m['review'] ?? '').toString(),
            'tags': (m['tags'] as List?)?.cast<String>() ?? const <String>[],
            'created_at': (m['created_at'] ?? '').toString(),
          };
        }
      }
    } catch (_) {}

    return orders;
  }

  Future<void> _refresh() async {
    final next = _loadOrders();
    setState(() {
      _ordersFuture = next;
    });
    await next;
  }

  List<Map<String, dynamic>> _filterByTab(
    List<Map<String, dynamic>> items,
    int tabIndex,
  ) {
    return items.where((e) {
      if (_categoryFilter != 'all') {
        final st = (e['service_type'] ?? 'seat').toString().toLowerCase();
        final isCargo = st == 'parcel' || st == 'full_cargo';
        if (_categoryFilter == 'cargo' && !isCargo) return false;
        if (_categoryFilter == 'passenger' && isCargo) return false;
      }
      final status = (e['status'] ?? 'pending').toString().trim().toLowerCase();
      final isDone = status == 'completed' ||
          status == 'finished' ||
          status == 'done' ||
          status == 'selesai';
      final isCancelled = status == 'cancelled' ||
          status == 'canceled' ||
          status == 'dibatalkan' ||
          status == 'rejected';
      if (tabIndex == 1) return isDone;
      if (tabIndex == 2) return isCancelled;
      return !isDone && !isCancelled;
    }).toList();
  }

  bool _canCancelOrder(Map<String, dynamic> b) {
    final status = (b['status'] ?? 'pending').toString().trim().toLowerCase();
    return status == 'pending' ||
        status == 'confirmed' ||
        status == 'waiting' ||
        status == 'menunggu';
  }

  Future<void> _cancelOrder(Map<String, dynamic> b) async {
    final uid = _supabase.auth.currentUser?.id;
    final orderId = (b['id'] ?? '').toString();
    if (uid == null || orderId.isEmpty) return;
    if (_cancellingIds.contains(orderId)) return;

    final shortId = orderId.length > 8 ? orderId.substring(0, 8) : orderId;
    final routeText =
        '${cleanPickupAddress(b['pickup_address'])} → ${cleanAddress(b['dropoff_address'])}';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Batalkan Pesanan?'),
        content: Text('Pesanan #$shortId ($routeText) akan dibatalkan.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Kembali'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.danger,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Ya, Batalkan'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _cancellingIds.add(orderId));

    try {
      final updated = await _supabase
          .from('orders')
          .update({'status': 'cancelled'})
          .eq('id', orderId)
          .eq('customer_id', uid)
          .select('id, status');

      if ((updated as List).isEmpty) {
        throw 'Status pesanan tidak berubah di database (izin update ditolak).';
      }

      final nextFuture = _loadOrders();
      if (!mounted) return;
      setState(() {
        _ordersFuture = nextFuture;
      });
      await nextFuture;

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Pesanan #$shortId berhasil dibatalkan.')),
      );
      if (_tabController.index != 2) {
        _tabController.animateTo(2);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal membatalkan pesanan: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _cancellingIds.remove(orderId));
      } else {
        _cancellingIds.remove(orderId);
      }
    }
  }

  void _showBookingDetail(Map<String, dynamic> b) {
    final status = (b['status'] ?? 'pending').toString();
    final routeText =
        '${cleanPickupAddress(b['pickup_address'])} → ${cleanAddress(b['dropoff_address'])}';
    final cityRoute = b['origin_city'] != null && b['dest_city'] != null
        ? '${b['origin_city']} → ${b['dest_city']}'
        : null;
    final canCancel = _canCancelOrder(b);

    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              routeText,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 12),
            _detailRow('ID Pesanan', '${b['id'] ?? '-'}'),
            if (cityRoute != null) _detailRow('Rute Kota', cityRoute),
            if (b['departure_time'] != null)
              _detailRow(
                'Berangkat',
                formatDepartureTime(b['departure_time']),
              ),
            _detailRow('Mitra Penyedia Jasa', '${b['driver_name'] ?? 'Mitra Operator'}'),
            _detailRow('Status Order', orderStatusLabel(status)),
            _detailRow(
              'Status Bayar ke Mitra',
              (b['payment_status'] ?? 'unpaid').toString().toLowerCase() == 'paid'
                  ? 'Dibayar (${b['payment_method'] ?? 'Tunai'})'
                  : 'Belum Dibayar (${b['payment_method'] ?? 'Tunai'} — langsung ke Mitra)',
            ),
            _detailRow('Layanan', serviceTypeLabel(b['service_type'])),
            if ((b['item_description'] ?? '').toString().trim().isNotEmpty)
              _detailRow(
                'Detail Muatan',
                (b['item_description'] ?? '').toString().trim(),
              ),
            if (b['total_price'] != null) ...[
              const Divider(height: 22),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Total Pembayaran',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    formatRupiah(b['total_price']),
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 17,
                      color: AppColors.goGreenDark,
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.goBlueDark,
                  ),
                  onPressed: () {
                    Navigator.pop(ctx);
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => InvoiceEfakturScreen(order: b),
                      ),
                    );
                  },
                  icon: const Icon(Icons.receipt_long_rounded, size: 17),
                  label: const Text('Invoice & e-Faktur'),
                ),
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _showProofAndReceiptDialog(b);
                  },
                  icon: const Icon(Icons.photo_library_outlined, size: 17),
                  label: const Text('Resi & Foto Bukti'),
                ),
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _reorderLikeThis(b);
                  },
                  icon: const Icon(Icons.replay_rounded, size: 17),
                  label: const Text('Order Ulang'),
                ),
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _showPostOrderTipDialog(b);
                  },
                  icon: const Icon(Icons.star_rate_rounded, size: 17),
                  label: const Text('Review & Rating Mitra'),
                ),
                if ((b['payment_status'] ?? 'unpaid').toString().toLowerCase() != 'paid')
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.goGreenDark,
                    ),
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await _confirmDirectPaidToPartner(b);
                    },
                    icon: const Icon(Icons.check_circle_outline_rounded, size: 17),
                    label: const Text('Tandai Sudah Dibayar ke Mitra'),
                  ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.danger,
                  ),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _showReportPartnerDialog(b);
                  },
                  icon: const Icon(Icons.flag_rounded, size: 17),
                  label: const Text('Laporkan Pelanggaran Mitra'),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.danger,
                  ),
                  onPressed: () {
                    Navigator.pop(ctx);
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => ServiceReturnScreen(
                          initialTab: 1,
                          prefilledOrder: b,
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.assignment_return_rounded, size: 17),
                  label: const Text('Refund / Komplain'),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.goOrange,
                  ),
                  onPressed: () {
                    Navigator.pop(ctx);
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => ServiceReturnScreen(
                          initialTab: 2,
                          prefilledOrder: b,
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.luggage_rounded, size: 17),
                  label: const Text('Lost & Found'),
                ),
              ],
            ),
            if (canCancel) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.danger,
                    side: BorderSide(
                      color: AppColors.danger.withValues(alpha: 0.4),
                    ),
                  ),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _cancelOrder(b);
                  },
                  child: const Text('Batalkan Pesanan'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _reorderLikeThis(Map<String, dynamic> b) {
    final svcType = (b['service_type'] ?? 'seat').toString();
    final vehType = b['vehicle_type']?.toString();
    final pickup = cleanPickupAddress(b['pickup_address']);
    final dropoff = cleanAddress(b['dropoff_address']);
    if (pickup != '-' && pickup.isNotEmpty) {
      final exists = CustomerServiceState.instance.favoriteAddresses
          .any((f) => f['address'] == pickup);
      if (!exists) {
        CustomerServiceState.instance.addFavoriteAddress(
          category: (svcType == 'parcel' || svcType == 'full_cargo')
              ? 'Gudang'
              : 'Rumah',
          label: 'Order Ulang Terakhir',
          address: pickup,
        );
      }
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Order ulang ${serviceTypeLabel(svcType)} ($pickup → $dropoff) siap dipilih!',
        ),
        backgroundColor: AppColors.goGreenDark,
      ),
    );
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ServiceTripsScreen(
          serviceType: svcType,
          serviceTitle: 'Order Ulang • ${serviceTypeLabel(svcType)}',
          initialVehicleFilter: svcType == 'full_cargo' ? vehType : null,
          initialOrigin: b['origin_city']?.toString(),
          initialDest: b['dest_city']?.toString(),
        ),
      ),
    );
  }

  void _showProofAndReceiptDialog(Map<String, dynamic> b) {
    final orderId = (b['id'] ?? '').toString();
    final shortId = orderId.length > 8 ? orderId.substring(0, 8) : orderId;
    final desc = (b['item_description'] ?? '').toString();
    final photoMatch = RegExp(r'Foto:\s*(https?://\S+)').firstMatch(desc);
    final photoUrl = photoMatch?.group(1);

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Resi & Foto Bukti • #$shortId'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _detailRow('Layanan', serviceTypeLabel(b['service_type'])),
              _detailRow('Status', orderStatusLabel((b['status'] ?? '').toString())),
              _detailRow('OTP Pickup', generatePickupOtp(orderId)),
              _detailRow('OTP Delivery', generateDeliveryOtp(orderId)),
              _detailRow('Total', formatRupiah(b['total_price'])),
              const SizedBox(height: 10),
              const Text(
                'Foto Bukti Barang / Serah Terima:',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
              ),
              const SizedBox(height: 6),
              if (photoUrl != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Image.network(
                    photoUrl,
                    height: 160,
                    width: double.infinity,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const Text(
                      'Foto tersimpan namun tidak dapat dimuat.',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                )
              else
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.goGreenSoft,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.verified_rounded,
                          color: AppColors.goGreenDark, size: 22),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Bukti Serah Terima Digital terverifikasi OTP. Gunakan tombol di bawah untuk mencetak Resi atau Invoice PDF.',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ShippingLabelScreen(order: b),
                ),
              );
            },
            child: const Text('Cetak Resi PDF'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => InvoiceEfakturScreen(order: b),
                ),
              );
            },
            child: const Text('Invoice PDF'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDirectPaidToPartner(Map<String, dynamic> b) async {
    final orderId = (b['id'] ?? '').toString();
    if (orderId.isEmpty) return;
    final method = (b['payment_method'] ?? 'Tunai').toString();
    try {
      await _supabase.rpc(
        'mark_order_direct_paid',
        params: {'p_order_id': orderId, 'p_payment_method': method},
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Status pembayaran dicatat DIBAYAR langsung ke Mitra ($method).'),
          backgroundColor: AppColors.goGreenDark,
        ),
      );
      _refresh();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal mencatat status pembayaran: $e'),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  Future<void> _showReportPartnerDialog(Map<String, dynamic> b) async {
    final orderId = (b['id'] ?? '').toString();
    final mitraId = (b['driver_id'] ?? '').toString();
    final driverName = (b['driver_name'] ?? 'Mitra').toString();
    String category = 'keselamatan';
    final descCtrl = TextEditingController();
    bool submitting = false;

    const categories = <String, String>{
      'keselamatan': 'Keselamatan Berkendara / Kelayakan Armada',
      'dokumen_tidak_sesuai': 'Plat / Sopir / Dokumen Tidak Sesuai',
      'kerusakan_barang': 'Kerusakan / Kehilangan Barang',
      'perilaku': 'Perilaku / Pelanggaran Etika',
      'tarif_tidak_sesuai': 'Tarif Tidak Sesuai Kesepakatan',
      'lainnya': 'Pelanggaran Lainnya',
    };

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Laporkan Pelanggaran Mitra'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Laporkan pelanggaran oleh $driverName. Laporan akan ditinjau tim kepatuhan PT Laju dan dapat berujung pada suspend akun mitra.',
                  style: const TextStyle(
                    fontSize: 12.2,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: category,
                  decoration: const InputDecoration(
                    labelText: 'Kategori Pelanggaran',
                  ),
                  items: categories.entries
                      .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
                      .toList(),
                  onChanged: submitting
                      ? null
                      : (v) {
                          if (v != null) setD(() => category = v);
                        },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: descCtrl,
                  enabled: !submitting,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Kronologi / Detail Pelanggaran',
                    hintText: 'Jelaskan kejadian secara singkat dan jelas...',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.pop(ctx),
              child: const Text('Batal'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
              onPressed: submitting
                  ? null
                  : () async {
                      if (descCtrl.text.trim().length < 10) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Isi kronologi minimal 10 karakter.'),
                          ),
                        );
                        return;
                      }
                      setD(() => submitting = true);
                      try {
                        final uid = _supabase.auth.currentUser?.id;
                        if (uid != null && mitraId.isNotEmpty) {
                          await _supabase.from('partner_reports').insert({
                            'order_id': orderId,
                            'reporter_id': uid,
                            'mitra_id': mitraId,
                            'category': category,
                            'description': descCtrl.text.trim(),
                            'status': 'open',
                          });
                        }
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Laporan pelanggaran terkirim ke tim kepatuhan untuk evaluasi suspend mitra.',
                              ),
                              backgroundColor: AppColors.goGreenDark,
                            ),
                          );
                        }
                      } catch (e) {
                        setD(() => submitting = false);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Gagal mengirim laporan: $e'),
                              backgroundColor: AppColors.danger,
                            ),
                          );
                        }
                      }
                    },
              child: Text(submitting ? 'Mengirim...' : 'Kirim Laporan'),
            ),
          ],
        ),
      ),
    );
    descCtrl.dispose();
  }

  Future<void> _showPostOrderTipDialog(Map<String, dynamic> b) async {
    final orderId = (b['id'] ?? '').toString();
    final driverName = (b['driver_name'] ?? 'Sopir Travel').toString();
    final existing = CustomerServiceState.instance.orderReviews[orderId];
    int starRating = (existing?['rating'] as int?) ?? 5;
    String itemCondition =
        (existing?['item_condition'] ?? 'Utuh & Sempurna').toString();
    final selectedTags = <String>{
      ...((existing?['tags'] as List?)?.cast<String>() ?? const ['Tepat Waktu']),
    };
    final reviewCtrl = TextEditingController(
      text: (existing?['comment'] ?? '').toString(),
    );
    int selectedTip = (existing?['tip'] as int?) ?? 10000;
    final customCtrl = TextEditingController();
    bool sending = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Review, Rating & Tip Sopir'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Bagaimana pengalaman Anda bersama $driverName?',
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(5, (idx) {
                    final s = idx + 1;
                    return IconButton(
                      padding: const EdgeInsets.all(2),
                      constraints: const BoxConstraints(),
                      onPressed: () => setDialogState(() => starRating = s),
                      icon: Icon(
                        s <= starRating
                            ? Icons.star_rounded
                            : Icons.star_outline_rounded,
                        size: 32,
                        color: AppColors.goOrange,
                      ),
                    );
                  }),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: const [
                    'Tepat Waktu',
                    'Armada Bersih',
                    'Ramah & Aman',
                    'Bongkar Muat Rapi',
                    'Rute Efisien',
                  ].map((tag) {
                    return FilterChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(tag, style: const TextStyle(fontSize: 11)),
                      selected: selectedTags.contains(tag),
                      onSelected: (v) => setDialogState(() {
                        if (v) {
                          selectedTags.add(tag);
                        } else {
                          selectedTags.remove(tag);
                        }
                      }),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 10),
                const Text(
                  'Rating Kondisi Barang / Bagasi:',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.2),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: const [
                    'Utuh & Sempurna',
                    'Kemasan Penyok Ringan',
                    'Barang Rusak / Pecah',
                    'Barang Kurang / Hilang',
                  ].map((cond) {
                    final isIssue = cond.contains('Rusak') || cond.contains('Hilang');
                    return ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      selectedColor: isIssue
                          ? AppColors.danger
                          : AppColors.goGreen,
                      label: Text(
                        cond,
                        style: const TextStyle(fontSize: 11),
                      ),
                      selected: itemCondition == cond,
                      onSelected: (_) => setDialogState(() {
                        itemCondition = cond;
                        if (isIssue && starRating > 2) starRating = 2;
                      }),
                    );
                  }).toList(),
                ),
                if (itemCondition.contains('Rusak') ||
                    itemCondition.contains('Hilang')) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.danger,
                      side: const BorderSide(color: AppColors.danger),
                    ),
                    onPressed: () {
                      Navigator.pop(ctx);
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => ServiceReturnScreen(
                            initialTab: 1,
                            prefilledOrder: b,
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.report_problem_rounded, size: 17),
                    label: const Text('Laporkan Barang Rusak/Hilang & Refund'),
                  ),
                ],
                const SizedBox(height: 10),
                TextField(
                  controller: reviewCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Ulasan Singkat (Opsional)',
                    hintText: 'Contoh: Pengiriman cepat, barang aman...',
                  ),
                ),
                const Divider(height: 20),
                const Text(
                  'Tip Apresiasi Sopir (Opsional — 100% milik Sopir)',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.2),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [0, 10000, 20000, 50000].map((amt) {
                    return ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        amt == 0 ? 'Tanpa Tip' : '+${formatRupiah(amt)}',
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      selected: selectedTip == amt && customCtrl.text.isEmpty,
                      onSelected: (_) => setDialogState(() {
                        selectedTip = amt;
                        customCtrl.clear();
                      }),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: customCtrl,
                  keyboardType: TextInputType.number,
                  onChanged: (v) {
                    final parsed = int.tryParse(
                      v.replaceAll(RegExp(r'[^0-9]'), ''),
                    );
                    if (parsed != null && parsed >= 0) {
                      setDialogState(() => selectedTip = parsed);
                    }
                  },
                  decoration: const InputDecoration(
                    labelText: 'Atau Nominal Tip Lain (Rp)',
                    isDense: true,
                    prefixIcon: Icon(Icons.volunteer_activism_outlined),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: sending ? null : () => Navigator.pop(ctx),
              child: const Text('Nanti Saja'),
            ),
            FilledButton(
              onPressed: sending
                  ? null
                  : () async {
                      setDialogState(() => sending = true);
                      CustomerServiceState.instance.orderReviews[orderId] = {
                        'rating': starRating,
                        'item_condition': itemCondition,
                        'tags': selectedTags.toList(),
                        'comment': reviewCtrl.text.trim(),
                        'tip': selectedTip,
                        'created_at': DateTime.now().toIso8601String(),
                      };

                      final curDesc = (b['item_description'] ?? '').toString();
                      final reviewSummary =
                          'Rating: $starRating★ | Kondisi Barang: $itemCondition${selectedTags.isNotEmpty ? ' (${selectedTags.join(', ')})' : ''}${selectedTip > 0 ? ' | Tip Sopir: ${formatRupiah(selectedTip)}' : ''}';
                      final nextDesc = curDesc.isEmpty
                          ? reviewSummary
                          : '$curDesc | $reviewSummary';
                      final curTotal = (b['total_price'] as num? ?? 0);
                      try {
                        final uid = _supabase.auth.currentUser?.id;
                        final driverId = (b['driver_id'] ?? '').toString();
                        if (uid != null && orderId.isNotEmpty) {
                          if (driverId.isNotEmpty) {
                            try {
                              await _supabase.from('order_ratings').upsert(
                                {
                                  'order_id': orderId,
                                  'customer_id': uid,
                                  'driver_id': driverId,
                                  'rating': starRating,
                                  'review': reviewCtrl.text.trim(),
                                  'tags': selectedTags.toList(),
                                },
                                onConflict: 'order_id,customer_id',
                              );
                            } catch (_) {}
                          }
                          await _supabase
                              .from('orders')
                              .update({
                                'item_description': nextDesc,
                                if (selectedTip > 0)
                                  'total_price': curTotal + selectedTip,
                              })
                              .eq('id', orderId)
                              .eq('customer_id', uid);
                        }
                      } catch (_) {}
                      if (ctx.mounted) Navigator.pop(ctx);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Terima kasih atas rating $starRating★${selectedTip > 0 ? ' & tip ${formatRupiah(selectedTip)}' : ''} untuk $driverName!',
                            ),
                            backgroundColor: AppColors.goGreenDark,
                          ),
                        );
                        setState(() {});
                        _refresh();
                      }
                    },
              child: Text(sending ? 'Mengirim...' : 'Kirim Ulasan'),
            ),
          ],
        ),
      ),
    );
    reviewCtrl.dispose();
    customCtrl.dispose();
  }

  Widget _detailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 105,
            child: Text(
              label,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 13,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _ordersFuture,
      builder: (context, snapshot) {
        final allItems = snapshot.data ?? const <Map<String, dynamic>>[];
        final activeCount = _filterByTab(allItems, 0).length;
        final doneCount = _filterByTab(allItems, 1).length;
        final cancelCount = _filterByTab(allItems, 2).length;

        return Scaffold(
          backgroundColor: AppColors.surfaceBg,
          appBar: AppBar(
            automaticallyImplyLeading: !widget.embedded,
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.white,
            title: const Text('Pesanan Saya'),
            actions: [
              IconButton(
                icon: const Icon(Icons.support_agent_rounded),
                tooltip: 'Refund, Lost & Found & CS',
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const ServiceReturnScreen(initialTab: 1),
                    ),
                  );
                },
              ),
              IconButton(
                icon: const Icon(Icons.refresh_rounded),
                tooltip: 'Muat Ulang',
                onPressed: _refresh,
              ),
            ],
            bottom: TabBar(
              controller: _tabController,
              indicatorWeight: 3,
              tabs: [
                Tab(text: 'Aktif ($activeCount)'),
                Tab(text: 'Selesai ($doneCount)'),
                Tab(text: 'Batal ($cancelCount)'),
              ],
            ),
          ),
          body: AppViewport(
            child: snapshot.connectionState == ConnectionState.waiting
                ? const Center(child: CircularProgressIndicator())
                : snapshot.hasError
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text('Gagal memuat pesanan: ${snapshot.error}'),
                        ),
                      )
                    : Column(
                        children: [
                          Container(
                            width: double.infinity,
                            color: Colors.white,
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                            child: Wrap(
                              spacing: 8,
                              children: const [
                                ('all', 'Semua Riwayat'),
                                ('passenger', 'Penumpang'),
                                ('cargo', 'Barang & Kargo'),
                              ].map((f) {
                                return ChoiceChip(
                                  visualDensity: VisualDensity.compact,
                                  label: Text(
                                    f.$2,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                  selected: _categoryFilter == f.$1,
                                  onSelected: (_) =>
                                      setState(() => _categoryFilter = f.$1),
                                );
                              }).toList(),
                            ),
                          ),
                          Expanded(
                            child: TabBarView(
                        controller: _tabController,
                        children: List.generate(3, (tabIndex) {
                final items = _filterByTab(allItems, tabIndex);
                if (items.isEmpty) {
                  return RefreshIndicator(
                    color: AppColors.goGreen,
                    onRefresh: _refresh,
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        const SizedBox(height: 90),
                        Center(
                          child: Container(
                            padding: const EdgeInsets.all(20),
                            decoration: const BoxDecoration(
                              color: AppColors.goGreenSoft,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.receipt_long_rounded,
                              size: 38,
                              color: AppColors.goGreen,
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        const Center(
                          child: Text(
                            'Belum ada pesanan di tab ini.',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }
                return RefreshIndicator(
                  color: AppColors.goGreen,
                  onRefresh: _refresh,
                  child: ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (context, i) {
                      final b = items[i];
                      final status =
                          (b['status'] ?? 'pending').toString().toLowerCase();
                      final isActive = tabIndex == 0;
                      final bookingId = (b['id'] ?? '').toString();
                      final isCancelling = _cancellingIds.contains(bookingId);
                      final canCancel = _canCancelOrder(b);
                      final driverName =
                          (b['driver_name'] ?? 'Sopir Travel').toString();
                      final driverPhone = b['driver_phone']?.toString();
                      final shortId = bookingId.length > 8
                          ? bookingId.substring(0, 8)
                          : bookingId;
                      final pickupText = cleanPickupAddress(b['pickup_address']);
                      final dropoffText = cleanAddress(b['dropoff_address']);
                      final pickupLatLng =
                          extractLatLngFromAddress(b['pickup_address']);
                      final dropoffLatLng =
                          extractLatLngFromAddress(b['dropoff_address']);
                      final badgeColor = orderStatusColor(status);

                      return Container(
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
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(7),
                                      decoration: BoxDecoration(
                                        color: AppColors.goGreenSoft,
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: const Icon(
                                        Icons.local_taxi_rounded,
                                        size: 16,
                                        color: AppColors.goGreen,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          serviceTypeLabel(b['service_type']),
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w800,
                                            fontSize: 13.5,
                                          ),
                                        ),
                                        Text(
                                          'Order #$shortId',
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                            color: AppColors.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: badgeColor.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    orderStatusLabel(status),
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: badgeColor,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),

                            // Origin -> Destination Timeline
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Column(
                                    children: [
                                      Container(
                                        width: 9,
                                        height: 9,
                                        decoration: const BoxDecoration(
                                          color: AppColors.goGreen,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      Container(
                                        width: 1.5,
                                        height: 18,
                                        margin: const EdgeInsets.symmetric(
                                          vertical: 2,
                                        ),
                                        color: AppColors.cardBorder,
                                      ),
                                      Container(
                                        width: 9,
                                        height: 9,
                                        decoration: const BoxDecoration(
                                          color: AppColors.goOrange,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        pickupText,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13.5,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      const SizedBox(height: 8),
                                      Text(
                                        dropoffText,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13.5,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),

                            const SizedBox(height: 10),
                            if ((b['item_description'] ?? '')
                                .toString()
                                .trim()
                                .isNotEmpty) ...[
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 7,
                                ),
                                margin: const EdgeInsets.only(bottom: 10),
                                decoration: BoxDecoration(
                                  color: AppColors.surfaceBg,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: AppColors.cardBorder,
                                  ),
                                ),
                                child: Text(
                                  (b['item_description'] ?? '')
                                      .toString()
                                      .trim(),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ),
                            ],
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                if (b['departure_time'] != null)
                                  Row(
                                    children: [
                                      const Icon(
                                        Icons.schedule_rounded,
                                        size: 14,
                                        color: AppColors.goBlueDark,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        formatDepartureTime(
                                          b['departure_time'],
                                        ),
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                    ],
                                  )
                                else
                                  const SizedBox.shrink(),
                                Text(
                                  formatRupiah(b['total_price']),
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.goGreenDark,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            Row(
                              children: [
                                Expanded(
                                  child: ValueListenableBuilder<
                                      Map<String, int>>(
                                    valueListenable:
                                        ChatNotifier.instance.unreadByBooking,
                                    builder: (context, unreadMap, _) {
                                      final unread = unreadMap[bookingId] ?? 0;
                                      return FilledButton.icon(
                                        onPressed: bookingId.isEmpty
                                            ? null
                                            : () {
                                                Navigator.push(
                                                  context,
                                                  MaterialPageRoute(
                                                    builder: (_) =>
                                                        OrderChatScreen(
                                                      bookingId: bookingId,
                                                      peerName: driverName,
                                                      peerPhone: driverPhone,
                                                      isOrderActive: isActive,
                                                    ),
                                                  ),
                                                );
                                              },
                                        icon: Badge(
                                          isLabelVisible: unread > 0,
                                          backgroundColor: AppColors.danger,
                                          label: Text('$unread'),
                                          child: const Icon(
                                            Icons.chat_bubble_rounded,
                                            size: 17,
                                          ),
                                        ),
                                        label: Text(
                                          unread > 0
                                              ? 'Chat ($unread)'
                                              : 'Chat Sopir',
                                        ),
                                      );
                                    },
                                  ),
                                ),
                                const SizedBox(width: 8),
                                IconButton.outlined(
                                  tooltip: 'Lacak Live, OTP & Share Link',
                                  style: IconButton.styleFrom(
                                    foregroundColor: AppColors.goGreenDark,
                                    side: const BorderSide(
                                      color: AppColors.goGreen,
                                    ),
                                  ),
                                  onPressed: () {
                                    Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => OrderTrackingScreen(
                                          orderId: bookingId,
                                          initialStatus: status,
                                          routeTitle: b['origin_city'] != null &&
                                                  b['dest_city'] != null
                                              ? '${b['origin_city']} → ${b['dest_city']}'
                                              : '$pickupText → $dropoffText',
                                          pickupAddress: pickupText,
                                          dropoffAddress: dropoffText,
                                          driverName: driverName,
                                          driverPhone: driverPhone,
                                          vehicleType:
                                              (b['vehicle_type'] ?? 'mpv')
                                                  .toString(),
                                          pickupPoint: pickupLatLng,
                                          dropoffPoint: dropoffLatLng,
                                        ),
                                      ),
                                    );
                                  },
                                  icon: const Icon(
                                    Icons.my_location_rounded,
                                    size: 19,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                if (b['service_type'] == 'parcel' ||
                                    b['service_type'] == 'full_cargo') ...[
                                  IconButton.outlined(
                                    tooltip: 'Cetak Label Stiker Koli (PDF)',
                                    style: IconButton.styleFrom(
                                      foregroundColor: AppColors.goPurple,
                                      side: const BorderSide(
                                        color: AppColors.cardBorder,
                                      ),
                                    ),
                                    onPressed: () {
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) =>
                                              ShippingLabelScreen(order: b),
                                        ),
                                      );
                                    },
                                    icon: const Icon(
                                      Icons.print_rounded,
                                      size: 19,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                ],
                                IconButton.outlined(
                                  tooltip: 'Invoice & e-Faktur PDF (B2B)',
                                  style: IconButton.styleFrom(
                                    foregroundColor: AppColors.goBlueDark,
                                    side: const BorderSide(
                                      color: AppColors.cardBorder,
                                    ),
                                  ),
                                  onPressed: () {
                                    Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) =>
                                            InvoiceEfakturScreen(order: b),
                                      ),
                                    );
                                  },
                                  icon: const Icon(
                                    Icons.receipt_long_rounded,
                                    size: 19,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: () => _showBookingDetail(b),
                                    child: const Text('Detail'),
                                  ),
                                ),
                              ],
                            ),
                            if (tabIndex == 1) ...[
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: FilledButton.tonalIcon(
                                      onPressed: () => _showPostOrderTipDialog(b),
                                      icon: const Icon(
                                        Icons.star_rate_rounded,
                                        size: 17,
                                        color: AppColors.goOrange,
                                      ),
                                      label: Text(
                                        CustomerServiceState.instance
                                                .orderReviews
                                                .containsKey(bookingId)
                                            ? 'Dinilai ${CustomerServiceState.instance.orderReviews[bookingId]!['rating']}★'
                                            : 'Nilai & Tip',
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      onPressed: () => _reorderLikeThis(b),
                                      icon: const Icon(
                                        Icons.replay_rounded,
                                        size: 17,
                                      ),
                                      label: const Text('Order Ulang'),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                            if (canCancel) ...[
                              const SizedBox(height: 6),
                              SizedBox(
                                width: double.infinity,
                                child: TextButton(
                                  onPressed: isCancelling
                                      ? null
                                      : () => _cancelOrder(b),
                                  child: Text(
                                    isCancelling
                                        ? 'Membatalkan...'
                                        : 'Batalkan Pesanan',
                                    style: const TextStyle(
                                      color: AppColors.danger,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
                );
                        }),
                            ),
                          ),
                        ],
                      ),
          ),
        );
      },
    );
  }
}
