import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher/url_launcher.dart';
import 'app_theme.dart';
import 'chat_notifier.dart';
import 'driver_live_tracking_screen.dart';
import 'driver_route_map_screen.dart';
import 'format_utils.dart';
import 'order_chat_screen.dart';

class MyBookingsScreen extends StatefulWidget {
  final int initialTab;

  const MyBookingsScreen({super.key, this.initialTab = 0});

  @override
  State<MyBookingsScreen> createState() => _MyBookingsScreenState();
}

class _MyBookingsScreenState extends State<MyBookingsScreen>
    with SingleTickerProviderStateMixin {
  final _supabase = Supabase.instance.client;
  late final TabController _tabController;
  Future<List<Map<String, dynamic>>>? _bookingsFuture;
  RealtimeChannel? _ordersChannel;
  final Set<String> _updatingIds = <String>{};

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 2),
    );
    _bookingsFuture = _loadBookings();
    _subscribeOrdersRealtime();
  }

  void _subscribeOrdersRealtime() {
    final uid = _supabase.auth.currentUser?.id;
    if (uid == null) return;
    _ordersChannel = _supabase
        .channel('driver-orders-sync-$uid')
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

  static const _cargoVehicleTypes = {
    'pickup',
    'box_truck',
    'dump_truck',
    'flatbed_truck',
  };

  bool _isCargoOrder(Map<String, dynamic> b) {
    final vType = (b['vehicle_type'] ?? '').toString();
    final sType = (b['service_type'] ?? '').toString();
    return _cargoVehicleTypes.contains(vType) || sType == 'full_cargo';
  }

  Future<List<Map<String, dynamic>>> _loadBookings() async {
    final uid = _supabase.auth.currentUser?.id;
    if (uid == null) return const [];

    final tripsRes = await _supabase
        .from('trips')
        .select('id, origin_city, dest_city, departure_time, vehicles(vehicle_type)')
        .eq('driver_id', uid);

    final tripMap = <String, Map<String, dynamic>>{};
    for (final t in (tripsRes as List<dynamic>)) {
      final tMap = Map<String, dynamic>.from(t as Map);
      final tid = tMap['id']?.toString() ?? '';
      if (tid.isNotEmpty) tripMap[tid] = tMap;
    }

    if (tripMap.isEmpty) return const [];

    final rows = await _supabase
        .from('orders')
        .select()
        .inFilter('trip_id', tripMap.keys.toList())
        .order('id', ascending: false);

    final orders = (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    final customerIds = orders
        .map((o) => o['customer_id']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();

    final customerMap = <String, Map<String, dynamic>>{};
    if (customerIds.isNotEmpty) {
      try {
        final usersRes = await _supabase
            .from('users')
            .select('id, full_name, phone')
            .inFilter('id', customerIds);
        for (final u in (usersRes as List<dynamic>)) {
          final uMap = Map<String, dynamic>.from(u as Map);
          final cid = uMap['id']?.toString() ?? '';
          if (cid.isNotEmpty) customerMap[cid] = uMap;
        }
      } catch (_) {}
    }

    for (final o in orders) {
      final cid = o['customer_id']?.toString() ?? '';
      final user = customerMap[cid];
      if (user != null) {
        o['customer_name'] ??= user['full_name'];
        o['customer_phone'] ??= user['phone'];
      }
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
      }
    }

    return orders;
  }

  Future<void> _refresh() async {
    final next = _loadBookings();
    setState(() {
      _bookingsFuture = next;
    });
    await next;
  }

  List<Map<String, dynamic>> _filterByTab(
    List<Map<String, dynamic>> items,
    int tabIndex,
  ) {
    final filtered = items.where((e) {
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

    if (tabIndex == 0) {
      filtered.sort((a, b) {
        final sa = (a['status'] ?? 'pending').toString().toLowerCase();
        final sb = (b['status'] ?? 'pending').toString().toLowerCase();
        final aPending = sa == 'pending' || sa == 'waiting' || sa == 'menunggu';
        final bPending = sb == 'pending' || sb == 'waiting' || sb == 'menunggu';
        if (aPending != bPending) return aPending ? -1 : 1;
        return 0;
      });
    }
    return filtered;
  }

  Future<void> _updateOrderStatus(
    Map<String, dynamic> order,
    String newStatus,
    String actionTitle,
    String confirmMessage,
  ) async {
    final orderId = (order['id'] ?? '').toString();
    if (orderId.isEmpty || _updatingIds.contains(orderId)) return;

    final shortId = orderId.length > 8 ? orderId.substring(0, 8) : orderId;
    final isDestructive = newStatus == 'cancelled';
    if (newStatus == 'completed') {
      final expectedOtp = generateDeliveryOtp(orderId);
      final otpCtrl = TextEditingController();
      bool cashOk = false;
      String? err;
      final ok = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: const Text('Verifikasi OTP Delivery'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Masukkan 4 digit Kode OTP Delivery dari pelanggan/PIC untuk menyelesaikan Order #$shortId.',
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: otpCtrl,
                  keyboardType: TextInputType.number,
                  maxLength: 4,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 8,
                  ),
                  decoration: InputDecoration(
                    labelText: '4 Digit OTP Delivery',
                    errorText: err,
                  ),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: cashOk,
                  onChanged: (v) => setDialogState(() => cashOk = v ?? false),
                  title: Text(
                    'Pembayaran tunai ${formatRupiah(order['total_price'])} sudah diterima.',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Batal'),
              ),
              FilledButton(
                onPressed: () {
                  if (otpCtrl.text.trim() != expectedOtp) {
                    setDialogState(
                      () => err = 'OTP Delivery tidak cocok! Cek di Customer App.',
                    );
                    return;
                  }
                  if (!cashOk) {
                    setDialogState(
                      () => err = 'Centang konfirmasi pembayaran tunai.',
                    );
                    return;
                  }
                  Navigator.pop(ctx, true);
                },
                child: const Text('Verifikasi & Selesaikan'),
              ),
            ],
          ),
        ),
      );
      if (ok != true || !mounted) return;
    } else {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('$actionTitle?'),
          content: Text('Order #$shortId: $confirmMessage'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              style: isDestructive
                  ? FilledButton.styleFrom(backgroundColor: AppColors.danger)
                  : null,
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('Ya, $actionTitle'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    setState(() => _updatingIds.add(orderId));
    try {
      final updated = await _supabase
          .from('orders')
          .update({'status': newStatus})
          .eq('id', orderId)
          .select('id, status');

      if ((updated as List).isEmpty) {
        throw 'Perubahan status tidak tersimpan di database (0 baris ter-update — cek RLS policy UPDATE tabel orders untuk driver).';
      }

      if (newStatus == 'completed') {
        final tripId = (order['trip_id'] ?? '').toString();
        final uid = _supabase.auth.currentUser?.id;
        if (tripId.isNotEmpty && uid != null) {
          try {
            final tripOrders = await _supabase
                .from('orders')
                .select('id, status')
                .eq('trip_id', tripId);
            final list = (tripOrders as List<dynamic>)
                .map((e) => Map<String, dynamic>.from(e as Map))
                .toList();
            final hasActive = list.any((o) {
              final s =
                  (o['status'] ?? 'pending').toString().trim().toLowerCase();
              return s != 'completed' &&
                  s != 'finished' &&
                  s != 'done' &&
                  s != 'selesai' &&
                  s != 'cancelled' &&
                  s != 'canceled' &&
                  s != 'dibatalkan';
            });
            if (!hasActive && list.isNotEmpty) {
              await _supabase
                  .from('trips')
                  .update({'status': 'completed'})
                  .eq('id', tripId)
                  .eq('driver_id', uid);
            }
          } catch (_) {}
        }
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Order #$shortId berhasil diubah menjadi ${orderStatusLabel(newStatus)}.',
          ),
          backgroundColor: AppColors.goGreenDark,
        ),
      );
      await _refresh();
      if (!mounted) return;
      if (newStatus == 'completed') {
        _tabController.animateTo(1);
      } else if (newStatus == 'cancelled') {
        _tabController.animateTo(2);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal memperbarui status pesanan: $e'),
          backgroundColor: AppColors.danger,
          duration: const Duration(seconds: 6),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _updatingIds.remove(orderId));
      } else {
        _updatingIds.remove(orderId);
      }
    }
  }

  Future<void> _showEditScheduleDialog(Map<String, dynamic> order) async {
    final tripId = (order['trip_id'] ?? '').toString();
    final uid = _supabase.auth.currentUser?.id;
    if (tripId.isEmpty || uid == null) return;

    DateTime selectedTime =
        DateTime.tryParse(order['departure_time']?.toString() ?? '')?.toLocal() ??
            DateTime.now().add(const Duration(hours: 2));
    bool isSaving = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return AlertDialog(
            title: const Text('Atur Tanggal & Jam Kesepakatan'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Sesuaikan tanggal & jam jemput armada pikap/truk sesuai kesepakatan dengan ${order['customer_name'] ?? 'pelanggan'}.',
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 14),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      vertical: 12,
                      horizontal: 14,
                    ),
                    alignment: Alignment.centerLeft,
                  ),
                  onPressed: isSaving
                      ? null
                      : () async {
                          final now = DateTime.now();
                          final date = await showDatePicker(
                            context: ctx,
                            initialDate: selectedTime,
                            firstDate: DateTime(now.year, now.month, now.day),
                            lastDate: now.add(const Duration(days: 90)),
                          );
                          if (date == null) return;
                          setDialogState(() {
                            selectedTime = DateTime(
                              date.year,
                              date.month,
                              date.day,
                              selectedTime.hour,
                              selectedTime.minute,
                            );
                          });
                        },
                  icon: const Icon(Icons.calendar_today_rounded, size: 18),
                  label: Text(
                    'Tanggal: ${selectedTime.day.toString().padLeft(2, '0')}/'
                    '${selectedTime.month.toString().padLeft(2, '0')}/'
                    '${selectedTime.year}',
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      vertical: 12,
                      horizontal: 14,
                    ),
                    alignment: Alignment.centerLeft,
                  ),
                  onPressed: isSaving
                      ? null
                      : () async {
                          final time = await showTimePicker(
                            context: ctx,
                            initialTime: TimeOfDay.fromDateTime(selectedTime),
                          );
                          if (time == null) return;
                          setDialogState(() {
                            selectedTime = DateTime(
                              selectedTime.year,
                              selectedTime.month,
                              selectedTime.day,
                              time.hour,
                              time.minute,
                            );
                          });
                        },
                  icon: const Icon(Icons.access_time_rounded, size: 18),
                  label: Text(
                    'Jam: ${selectedTime.hour.toString().padLeft(2, '0')}:'
                    '${selectedTime.minute.toString().padLeft(2, '0')} WIB',
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: isSaving ? null : () => Navigator.pop(ctx),
                child: const Text('Batal'),
              ),
              FilledButton(
                onPressed: isSaving
                    ? null
                    : () async {
                        setDialogState(() => isSaving = true);
                        try {
                          await _supabase
                              .from('trips')
                              .update({
                                'departure_time':
                                    selectedTime.toUtc().toIso8601String(),
                              })
                              .eq('id', tripId)
                              .eq('driver_id', uid);
                          if (!ctx.mounted) return;
                          Navigator.pop(ctx);
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Tanggal & jam kesepakatan berhasil diperbarui.',
                              ),
                              backgroundColor: AppColors.goGreenDark,
                            ),
                          );
                          await _refresh();
                        } catch (e) {
                          setDialogState(() => isSaving = false);
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Gagal mengubah jadwal: $e'),
                            ),
                          );
                        }
                      },
                child: Text(isSaving ? 'Menyimpan...' : 'Simpan Jadwal'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _openPickupInMaps(dynamic rawPickupAddress) async {
    final url = extractPickupMapsUrl(rawPickupAddress);
    if (url == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Alamat/titik jemput tidak tersedia.')),
      );
      return;
    }
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Tidak dapat membuka Google Maps: $url')),
      );
    }
  }

  void _showOrderDetail(Map<String, dynamic> b) {
    final bookingId = (b['id'] ?? '').toString();
    final status = (b['status'] ?? 'pending').toString().toLowerCase();
    final customerName = (b['customer_name'] ?? 'Pelanggan').toString();
    final customerPhone = (b['customer_phone'] ?? '-').toString();
    final cityRoute = b['origin_city'] != null && b['dest_city'] != null
        ? '${b['origin_city']} → ${b['dest_city']}'
        : '-';
    final seatsBooked = (b['seats_booked'] as num? ?? 0).toInt();
    final cargoKg = (b['cargo_weight_kg'] as num? ?? 0).toDouble();
    final itemDesc = (b['item_description'] ?? '').toString().trim();

    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Detail Order #${bookingId.length > 8 ? bookingId.substring(0, 8) : bookingId}',
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 12),
              Text('Pelanggan: $customerName ($customerPhone)'),
              Text('Status: ${orderStatusLabel(status)}'),
              Text('Rute: $cityRoute'),
              if (b['departure_time'] != null)
                Text('Jadwal Berangkat: ${formatDepartureTime(b['departure_time'])}'),
              Text('Layanan: ${serviceTypeLabel(b['service_type'])}'),
              if (seatsBooked > 0) Text('Jumlah Kursi: $seatsBooked'),
              if (cargoKg > 0)
                Text('Kapasitas / Berat Muatan: ${formatCargoCapacity(cargoKg)}'),
              if (itemDesc.isNotEmpty) Text('Detail Muatan / Catatan: $itemDesc'),
              const Divider(height: 22),
              Text('Alamat Jemput / Muat: ${cleanPickupAddress(b['pickup_address'])}'),
              const SizedBox(height: 4),
              Text('Alamat Tujuan / Bongkar: ${cleanAddress(b['dropoff_address'])}'),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Total Pembayaran Tunai',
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
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _openPickupInMaps(b['pickup_address']);
                  },
                  icon: const Icon(Icons.map_rounded, size: 18),
                  label: Text(
                    hasExplicitMapsPoint(b['pickup_address'])
                        ? 'Buka Titik Jemput / Muat di Maps'
                        : 'Cari Lokasi Jemput / Muat di Maps',
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _openPickupInMaps(b['dropoff_address']);
                  },
                  icon: const Icon(Icons.location_on_rounded, size: 18),
                  label: const Text('Cek Lokasi Tujuan / Bongkar di Maps'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _bookingsFuture,
      builder: (context, snapshot) {
        final allItems = snapshot.data ?? const <Map<String, dynamic>>[];
        final activeItems = _filterByTab(allItems, 0);
        final completedItems = _filterByTab(allItems, 1);
        final cancelledItems = _filterByTab(allItems, 2);

        return Scaffold(
          backgroundColor: AppColors.surfaceBg,
          appBar: AppBar(
            title: const Text('Pesanan Sopir'),
            actions: [
              IconButton(
                icon: const Icon(Icons.alt_route_rounded),
                tooltip: 'Peta & Rute Optimal',
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => DriverRouteMapScreen(
                        activeOrders: activeItems,
                      ),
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
                Tab(text: 'Aktif (${activeItems.length})'),
                Tab(text: 'Selesai (${completedItems.length})'),
                Tab(text: 'Batal (${cancelledItems.length})'),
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
                    : TabBarView(
                        controller: _tabController,
                        children: [
                          _buildOrderList(activeItems, isActiveTab: true),
                          _buildOrderList(completedItems, isActiveTab: false),
                          _buildOrderList(cancelledItems, isActiveTab: false),
                        ],
                      ),
          ),
        );
      },
    );
  }

  Widget _buildOrderList(
    List<Map<String, dynamic>> items, {
    required bool isActiveTab,
  }) {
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
      child: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: items.length,
        itemBuilder: (context, i) =>
            _buildOrderCard(items[i], isActiveTab: isActiveTab),
      ),
    );
  }

  Widget _buildOrderCard(
    Map<String, dynamic> b, {
    required bool isActiveTab,
  }) {
    final status = (b['status'] ?? 'pending').toString().toLowerCase();
    final isPending =
        status == 'pending' || status == 'waiting' || status == 'menunggu';
    final isConfirmed = status == 'confirmed' ||
        status == 'loading' ||
        status == 'ongoing' ||
        status == 'in_progress' ||
        status == 'arrived';
    final bookingId = (b['id'] ?? '').toString();
    final isUpdating = _updatingIds.contains(bookingId);
    final customerName = (b['customer_name'] ?? 'Pelanggan').toString();
    final initial =
        customerName.isNotEmpty ? customerName[0].toUpperCase() : 'P';
    final customerPhone = b['customer_phone']?.toString();
    final shortId = bookingId.length > 8 ? bookingId.substring(0, 8) : bookingId;
    final pickup = cleanPickupAddress(b['pickup_address']);
    final hasPin = hasExplicitMapsPoint(b['pickup_address']);
    final dropoff = cleanAddress(b['dropoff_address']);
    final seatsBooked = (b['seats_booked'] as num? ?? 0).toInt();
    final cargoKg = (b['cargo_weight_kg'] as num? ?? 0).toDouble();
    final itemDesc = (b['item_description'] ?? '').toString().trim();
    final cityRoute = b['origin_city'] != null && b['dest_city'] != null
        ? '${b['origin_city']} → ${b['dest_city']}'
        : null;
    final badgeColor = orderStatusColor(status);

    final capacitySummary = <String>[
      serviceTypeLabel(b['service_type']),
      if (seatsBooked > 0) '$seatsBooked Kursi',
      if (cargoKg > 0) formatCargoCapacity(cargoKg),
    ].join(' • ');

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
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
              CircleAvatar(
                radius: 18,
                backgroundColor: AppColors.goGreenSoft,
                child: Text(
                  initial,
                  style: const TextStyle(
                    color: AppColors.goGreenDark,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      customerName,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14.5,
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
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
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
          if (cityRoute != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.surfaceBg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.route_rounded,
                    size: 15,
                    color: AppColors.goBlueDark,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      b['departure_time'] != null
                          ? '$cityRoute • ${formatDepartureTime(b['departure_time'])}'
                          : cityRoute,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),

          // Pickup -> Dropoff Timeline
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Column(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: const BoxDecoration(
                        color: AppColors.goGreen,
                        shape: BoxShape.circle,
                      ),
                    ),
                    Container(
                      width: 1.5,
                      height: 16,
                      margin: const EdgeInsets.symmetric(vertical: 2),
                      color: AppColors.cardBorder,
                    ),
                    Container(
                      width: 8,
                      height: 8,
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
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      pickup,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      dropoff,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),

          if (itemDesc.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: AppColors.goOrangeSoft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                itemDesc,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  capacitySummary,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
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
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ValueListenableBuilder<Map<String, int>>(
                valueListenable: ChatNotifier.instance.unreadByBooking,
                builder: (context, unreadMap, _) {
                  final unread = unreadMap[bookingId] ?? 0;
                  return FilledButton.tonalIcon(
                    onPressed: bookingId.isEmpty
                        ? null
                        : () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => OrderChatScreen(
                                  bookingId: bookingId,
                                  peerName: customerName,
                                  peerPhone: customerPhone,
                                  isOrderActive: isActiveTab,
                                ),
                              ),
                            );
                          },
                    icon: Badge(
                      isLabelVisible: unread > 0,
                      backgroundColor: AppColors.danger,
                      label: Text('$unread'),
                      child: const Icon(Icons.chat_bubble_rounded, size: 17),
                    ),
                    label: Text(unread > 0 ? 'Chat ($unread)' : 'Chat'),
                  );
                },
              ),
              if (isActiveTab)
                FilledButton.tonalIcon(
                  onPressed: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => DriverLiveTrackingScreen(order: b),
                      ),
                    );
                    _refresh();
                  },
                  icon: const Icon(Icons.radar_rounded, size: 17),
                  label: const Text('Live & OTP'),
                ),
              OutlinedButton.icon(
                onPressed: () => _openPickupInMaps(b['pickup_address']),
                icon: const Icon(Icons.map_rounded, size: 17),
                label: Text(hasPin ? 'Titik Maps' : 'Cari Maps'),
              ),
              OutlinedButton(
                onPressed: () => _showOrderDetail(b),
                child: const Text('Detail'),
              ),
              if (isActiveTab && _isCargoOrder(b))
                OutlinedButton.icon(
                  onPressed:
                      isUpdating ? null : () => _showEditScheduleDialog(b),
                  icon: const Icon(Icons.edit_calendar_rounded, size: 17),
                  label: const Text('Atur Jadwal'),
                ),
              if (isActiveTab && isPending) ...[
                FilledButton.icon(
                  onPressed: isUpdating
                      ? null
                      : () => _updateOrderStatus(
                            b,
                            'confirmed',
                            'Terima Pesanan',
                            'Konfirmasi pesanan ini agar pelanggan tahu Anda siap menjemput.',
                          ),
                  icon: const Icon(Icons.check_rounded, size: 18),
                  label: const Text('Terima'),
                ),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.danger,
                    side: BorderSide(
                      color: AppColors.danger.withValues(alpha: 0.4),
                    ),
                  ),
                  onPressed: isUpdating
                      ? null
                      : () => _updateOrderStatus(
                            b,
                            'cancelled',
                            'Tolak Pesanan',
                            'Pesanan akan dibatalkan dan dipindahkan ke tab Batal.',
                          ),
                  child: const Text('Tolak'),
                ),
              ] else if (isActiveTab && isConfirmed) ...[
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.goGreenDark,
                  ),
                  onPressed: isUpdating
                      ? null
                      : () => _updateOrderStatus(
                            b,
                            'completed',
                            'Selesaikan Pesanan',
                            'Pastikan penumpang/barang sudah diantar dan pembayaran tunai diterima.',
                          ),
                  icon: const Icon(Icons.done_all_rounded, size: 18),
                  label: const Text('Selesaikan'),
                ),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.danger,
                    side: BorderSide(
                      color: AppColors.danger.withValues(alpha: 0.4),
                    ),
                  ),
                  onPressed: isUpdating
                      ? null
                      : () => _updateOrderStatus(
                            b,
                            'cancelled',
                            'Batalkan Pesanan',
                            'Pesanan yang sudah dikonfirmasi akan dibatalkan.',
                          ),
                  child: const Text('Batalkan'),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
