import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher/url_launcher.dart';
import 'app_theme.dart';
import 'auth_screen.dart';
import 'business_rental_broadcast_screen.dart';
import 'cargo_tender_screen.dart';
import 'chat_notifier.dart';
import 'format_utils.dart';
import 'my_bookings_screen.dart';
import 'service_return_screen.dart';
import 'service_trips_screen.dart';
import 'settings_screen.dart';
import 'tronton_bid_mode_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _supabase = Supabase.instance.client;
  int _navIndex = 0;
  int _ordersRefreshSignal = 0;

  /// Moda utama: 0 = Penumpang, 1 = Barang, 2 = Kendaraan (Sewa Unit Penuh)
  int _selectedMode = 0;

  void _openServiceTrips(
    String serviceType,
    String serviceTitle, {
    String? vehicleFilter,
    bool preferInstant = false,
    bool preferPoolService = false,
    String? initialOrigin,
    String? initialDest,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ServiceTripsScreen(
          serviceType: serviceType,
          serviceTitle: serviceTitle,
          initialVehicleFilter: vehicleFilter,
          preferInstant: preferInstant,
          preferPoolService: preferPoolService,
          initialOrigin: initialOrigin,
          initialDest: initialDest,
        ),
      ),
    );
  }

  void _showDimensionAndPriceCalculator() {
    final lenCtrl = TextEditingController(text: '100');
    final widCtrl = TextEditingController(text: '80');
    final hgtCtrl = TextEditingController(text: '60');
    final koliCtrl = TextEditingController(text: '4');
    final weightCtrl = TextEditingController(text: '350');
    final distCtrl = TextEditingController(text: '25');
    int helperOption = 0; // 0 = tanpa, 1 = 1 helper, 2 = 2 helper

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final p = double.tryParse(lenCtrl.text.replaceAll(',', '.')) ?? 0;
          final l = double.tryParse(widCtrl.text.replaceAll(',', '.')) ?? 0;
          final t = double.tryParse(hgtCtrl.text.replaceAll(',', '.')) ?? 0;
          final koli = (int.tryParse(koliCtrl.text) ?? 1).clamp(1, 999);
          final weightKg =
              double.tryParse(weightCtrl.text.replaceAll(',', '.')) ?? 0;
          final distKm =
              (double.tryParse(distCtrl.text.replaceAll(',', '.')) ?? 10)
                  .clamp(1.0, 2000.0);

          // P(cm) x L(cm) x T(cm) / 1.000.000 * koli = m3
          final volumeM3 = (p * l * t * koli) / 1000000.0;
          final rec = recommendCargoVariant(
            weightKg: weightKg,
            volumeM3: volumeM3,
          );

          final baseByDist = (distKm * rec.ratePerKm).round();
          final tonSurcharge = ((weightKg / 1000.0) * 35000).round();
          final helperFee = helperOption == 1
              ? 50000
              : (helperOption == 2 ? 100000 : 0);
          final estTotal = baseByDist + tonSurcharge + helperFee;

          return Padding(
            padding: EdgeInsets.only(
              left: 20,
              right: 20,
              top: 4,
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Kalkulator Dimensi & Estimasi Harga',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Hitung volume P × L × T → m³ otomatis dan dapatkan rekomendasi kendaraan barang paling pas.',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: lenCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setModalState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Panjang (cm)',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: widCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setModalState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Lebar (cm)',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: hgtCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setModalState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Tinggi (cm)',
                            isDense: true,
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
                          controller: koliCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setModalState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Jumlah Koli',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: weightCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setModalState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Total Berat (Kg)',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: distCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setModalState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Jarak (Km)',
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Jasa Bongkar Muat',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      ChoiceChip(
                        label: const Text('Mandiri (Rp 0)'),
                        selected: helperOption == 0,
                        onSelected: (_) => setModalState(() => helperOption = 0),
                      ),
                      ChoiceChip(
                        label: const Text('1 Helper (+Rp 50rb)'),
                        selected: helperOption == 1,
                        onSelected: (_) => setModalState(() => helperOption = 1),
                      ),
                      ChoiceChip(
                        label: const Text('2 Helper (+Rp 100rb)'),
                        selected: helperOption == 2,
                        onSelected: (_) => setModalState(() => helperOption = 2),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // Hasil Kalkulasi
                  Container(
                    padding: const EdgeInsets.all(15),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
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
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Total Volume ($koli koli)',
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.72),
                                    fontSize: 11.5,
                                  ),
                                ),
                                Text(
                                  '${volumeM3.toStringAsFixed(2)} m³',
                                  style: const TextStyle(
                                    color: AppColors.goGreenGlow,
                                    fontSize: 22,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ],
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.goGreen,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                'Cocok: ${rec.title}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Kapasitas ${rec.title}: ${rec.subtitle}',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.8),
                            fontSize: 12,
                          ),
                        ),
                        const Divider(color: Colors.white24, height: 18),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Estimasi Tarif Real-Time',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              formatRupiah(estTotal),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _openServiceTrips(
                        'full_cargo',
                        rec.title,
                        vehicleFilter: rec.key,
                      );
                    },
                    icon: const Icon(Icons.search_rounded, size: 19),
                    label: Text('Cari Armada ${rec.title} Tersedia'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _showQuickServicePicker() {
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
              const Text(
                'Pilih Moda & Armada',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Penumpang, Barang (Pick Up s.d. Tronton), atau Sewa Kendaraan penuh.',
                style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 16),
              _buildQuickPickerItem(
                ctx,
                id: 'seat',
                title: 'Travel Penumpang (Multi-Stop)',
                subtitle: 'Antarkota MPV / Hiace • bisa banyak titik turun',
                icon: Icons.airline_seat_recline_normal_rounded,
                color: AppColors.goGreen,
                bg: AppColors.goGreenSoft,
              ),
              _buildQuickPickerItem(
                ctx,
                id: 'full_cargo',
                vehicleFilter: 'pickup',
                title: 'Barang: Pick Up',
                subtitle: 'Maks 1,5 Ton • 4 m³ • Pindahan & logistik ringan',
                icon: Icons.airport_shuttle_rounded,
                color: AppColors.goBlue,
                bg: AppColors.goBlueSoft,
              ),
              _buildQuickPickerItem(
                ctx,
                id: 'full_cargo',
                vehicleFilter: 'box_truck',
                title: 'Barang: Truk Sedang (Engkel / Box)',
                subtitle: 'Maks 5 Ton • 14 m³ • Distribusi toko & palet',
                icon: Icons.local_shipping_outlined,
                color: const Color(0xFF0D9488),
                bg: const Color(0xFFE6F7F5),
              ),
              _buildQuickPickerItem(
                ctx,
                id: 'full_cargo',
                vehicleFilter: 'dump_truck',
                title: 'Barang: Truk Besar / Dump Truck',
                subtitle: 'Maks 12 Ton • 22 m³ • Material proyek & hidrolik',
                icon: Icons.fire_truck_rounded,
                color: AppColors.goOrange,
                bg: AppColors.goOrangeSoft,
              ),
              _buildQuickPickerItem(
                ctx,
                id: 'full_cargo',
                vehicleFilter: 'flatbed_truck',
                title: 'Barang: Truk Tronton',
                subtitle: 'Maks 25 Ton • 45 m³ • Muatan berat & jarak jauh',
                icon: Icons.local_shipping_rounded,
                color: AppColors.goPurple,
                bg: AppColors.goPurpleSoft,
              ),
              _buildQuickPickerItem(
                ctx,
                id: 'charter',
                title: 'Kendaraan: Charter Mobil Penuh',
                subtitle: 'Sewa 1 unit MPV/Minibus privat rombongan',
                icon: Icons.directions_car_filled_rounded,
                color: AppColors.goGreenDark,
                bg: AppColors.goGreenSoft,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildQuickPickerItem(
    BuildContext ctx, {
    required String id,
    String? vehicleFilter,
    required String title,
    required String subtitle,
    required IconData icon,
    required Color color,
    required Color bg,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () {
          Navigator.pop(ctx);
          _openServiceTrips(id, title, vehicleFilter: vehicleFilter);
        },
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.surfaceBg,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppColors.cardBorder),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, color: color, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 11.8,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.arrow_forward_ios_rounded,
                size: 15,
                color: color,
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surfaceBg,
      body: IndexedStack(
        index: _navIndex,
        children: [
          _buildHomeTab(),
          MyBookingsScreen(
            embedded: true,
            refreshSignal: _ordersRefreshSignal,
          ),
          const ServiceReturnScreen(embedded: true),
          const SettingsScreen(loginScreen: AuthScreen(), embedded: true),
        ],
      ),
      bottomNavigationBar: _buildFloatingBottomNav(),
    );
  }

  Widget _buildFloatingBottomNav() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        border: const Border(top: BorderSide(color: AppColors.cardBorder)),
        boxShadow: [
          BoxShadow(
            color: AppColors.darkInk.withValues(alpha: 0.06),
            blurRadius: 20,
            offset: const Offset(0, -6),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: AppViewport(
          shrinkHeight: true,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: ValueListenableBuilder<Map<String, int>>(
              valueListenable: ChatNotifier.instance.unreadByBooking,
              builder: (context, unreadMap, _) {
                final totalUnread =
                    unreadMap.values.fold<int>(0, (s, n) => s + n);
                return Row(
                  children: [
                    _buildNavItem(
                      index: 0,
                      icon: Icons.home_outlined,
                      activeIcon: Icons.home_rounded,
                      label: 'Beranda',
                    ),
                    _buildNavItem(
                      index: 1,
                      icon: Icons.receipt_long_outlined,
                      activeIcon: Icons.receipt_long_rounded,
                      label: 'Pesanan',
                      badgeCount: totalUnread,
                    ),
                    _buildNavItem(
                      index: 2,
                      icon: Icons.support_agent_outlined,
                      activeIcon: Icons.support_agent_rounded,
                      label: 'Layanan',
                    ),
                    _buildNavItem(
                      index: 3,
                      icon: Icons.person_outline_rounded,
                      activeIcon: Icons.person_rounded,
                      label: 'Profil',
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildNavItem({
    required int index,
    required IconData icon,
    required IconData activeIcon,
    required String label,
    int badgeCount = 0,
  }) {
    final active = _navIndex == index;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: () => setState(() {
          _navIndex = index;
          if (index == 1) _ordersRefreshSignal++;
        }),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: active ? AppColors.goGreenSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Badge(
                isLabelVisible: badgeCount > 0,
                backgroundColor: AppColors.danger,
                label: Text('$badgeCount'),
                child: Icon(
                  active ? activeIcon : icon,
                  color: active ? AppColors.goGreen : AppColors.textSecondary,
                  size: 23,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                  color: active ? AppColors.goGreenDark : AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHomeTab() {
    final user = _supabase.auth.currentUser;
    final fullName =
        (user?.userMetadata?['full_name'] ?? 'Pelanggan').toString().trim();
    final firstName = fullName.isEmpty ? 'Pelanggan' : fullName.split(' ').first;
    final initial = firstName.isNotEmpty ? firstName[0].toUpperCase() : 'P';

    return ListView(
      padding: EdgeInsets.zero,
      children: [
        // Top Green Header + Search Pill
        Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                AppColors.goGreenDeep,
                AppColors.goGreenDark,
                AppColors.goGreen,
              ],
            ),
            borderRadius: BorderRadius.vertical(bottom: Radius.circular(32)),
          ),
          child: Stack(
            children: [
              Positioned(
                top: -30,
                right: -20,
                child: Container(
                  width: 150,
                  height: 150,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.goGreenGlow.withValues(alpha: 0.14),
                  ),
                ),
              ),
              Positioned(
                bottom: 10,
                left: -30,
                child: Container(
                  width: 110,
                  height: 110,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.goBlue.withValues(alpha: 0.14),
                  ),
                ),
              ),
              SafeArea(
                bottom: false,
                child: AppViewport(
                  shrinkHeight: true,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 12, 18, 36),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.22),
                                ),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.bolt_rounded,
                                    color: AppColors.goGreenGlow,
                                    size: 16,
                                  ),
                                  SizedBox(width: 5),
                                  Text(
                                    'Travel & Kargo',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 13.5,
                                      letterSpacing: -0.2,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Spacer(),
                            GestureDetector(
                              onTap: _showQuickSosDialog,
                              child: Container(
                                margin: const EdgeInsets.only(right: 8),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.danger,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.emergency_rounded,
                                      color: Colors.white,
                                      size: 14,
                                    ),
                                    SizedBox(width: 4),
                                    Text(
                                      'SOS',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            GestureDetector(
                              onTap: () => setState(() => _navIndex = 3),
                              child: Container(
                                padding: const EdgeInsets.fromLTRB(10, 4, 5, 4),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Row(
                                  children: [
                                    Text(
                                      'Halo, $firstName',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    CircleAvatar(
                                      radius: 14,
                                      backgroundColor: Colors.white,
                                      child: Text(
                                        initial,
                                        style: const TextStyle(
                                          color: AppColors.goGreenDark,
                                          fontWeight: FontWeight.w800,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),

                        GestureDetector(
                          onTap: _showQuickServicePicker,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 13,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(999),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.14),
                                  blurRadius: 18,
                                  offset: const Offset(0, 6),
                                ),
                              ],
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.search_rounded,
                                  color: AppColors.goGreen,
                                  size: 22,
                                ),
                                const SizedBox(width: 10),
                                const Expanded(
                                  child: Text(
                                    'Cari Travel, Pick Up, Dump, atau Tronton...',
                                    style: TextStyle(
                                      color: AppColors.textSecondary,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppColors.goGreenSoft,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: const Text(
                                    'Cari',
                                    style: TextStyle(
                                      color: AppColors.goGreenDark,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ],
                            ),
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

        // Main Content Column
        AppViewport(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Floating Quick-Status Bar
                Transform.translate(
                  offset: const Offset(0, -20),
                  child: ValueListenableBuilder<Map<String, int>>(
                    valueListenable: ChatNotifier.instance.unreadByBooking,
                    builder: (context, unreadMap, _) {
                      final total =
                          unreadMap.values.fold<int>(0, (s, n) => s + n);
                      return Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [AppColors.goBlueDark, AppColors.goBlue],
                          ),
                          borderRadius: BorderRadius.circular(24),
                          boxShadow: [
                            BoxShadow(
                              color: AppColors.goBlue.withValues(alpha: 0.28),
                              blurRadius: 18,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              flex: 6,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(16),
                                onTap: () => setState(() {
                                  _navIndex = 1;
                                  _ordersRefreshSignal++;
                                }),
                                child: Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          const Icon(
                                            Icons.chat_bubble_rounded,
                                            size: 16,
                                            color: AppColors.goBlueDark,
                                          ),
                                          const SizedBox(width: 6),
                                          const Expanded(
                                            child: Text(
                                              'Pesanan & Chat',
                                              style: TextStyle(
                                                fontWeight: FontWeight.w800,
                                                fontSize: 13,
                                                color: AppColors.textPrimary,
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          if (total > 0)
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 7,
                                                vertical: 2,
                                              ),
                                              decoration: BoxDecoration(
                                                color: AppColors.danger,
                                                borderRadius:
                                                    BorderRadius.circular(999),
                                              ),
                                              child: Text(
                                                '$total',
                                                style: const TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w800,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 5),
                                      Text(
                                        total > 0
                                            ? '$total pesan baru dari sopir'
                                            : 'Pantau status, peta & chat',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: total > 0
                                              ? AppColors.danger
                                              : AppColors.textSecondary,
                                          fontWeight: total > 0
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            _buildQuickBarAction(
                              icon: Icons.calculate_rounded,
                              label: 'Hitung m³',
                              onTap: _showDimensionAndPriceCalculator,
                            ),
                            const SizedBox(width: 8),
                            _buildQuickBarAction(
                              icon: Icons.bolt_rounded,
                              label: 'Instant',
                              onTap: () => _openServiceTrips(
                                _selectedMode == 0 ? 'seat' : 'full_cargo',
                                _selectedMode == 0
                                    ? 'Travel Instant'
                                    : 'Logistik Instant',
                                preferInstant: true,
                              ),
                            ),
                            const SizedBox(width: 8),
                            _buildQuickBarAction(
                              icon: Icons.event_available_rounded,
                              label: 'Jadwal',
                              onTap: () => _openServiceTrips(
                                _selectedMode == 0 ? 'seat' : 'full_cargo',
                                _selectedMode == 0
                                    ? 'Travel Terjadwal'
                                    : 'Logistik Terjadwal',
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),

                // ===== MODA SELECTOR: PENUMPANG / BARANG / KENDARAAN =====
                const Text(
                  'Pilih Moda Transportasi',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: AppColors.cardBorder),
                    boxShadow: softCardShadow(),
                  ),
                  child: Row(
                    children: [
                      _buildModaTab(
                        index: 0,
                        icon: Icons.people_alt_rounded,
                        label: 'Penumpang',
                      ),
                      _buildModaTab(
                        index: 1,
                        icon: Icons.inventory_2_rounded,
                        label: 'Barang',
                      ),
                      _buildModaTab(
                        index: 2,
                        icon: Icons.local_shipping_rounded,
                        label: 'Kendaraan',
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 16),

                // Konten Dinamis Berdasarkan Moda Terpilih (rapi sesuai kategori)
                if (_selectedMode == 0) _buildPassengerModeSection(),
                if (_selectedMode == 1) _buildCargoModeSection(),
                if (_selectedMode == 2) _buildVehicleUnitModeSection(),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _showQuickSosDialog() async {
    bool sending = false;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.emergency_rounded, color: AppColors.danger),
              SizedBox(width: 8),
              Expanded(child: Text('Panic Button / SOS Darurat')),
            ],
          ),
          content: const Text(
            'Kirim sinyal darurat segera ke Pusat Keamanan 24 Jam atau hubungi layanan darurat nasional.',
            style: TextStyle(fontSize: 13),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Batal'),
            ),
            OutlinedButton(
              onPressed: () => launchUrl(Uri.parse('tel:110')),
              child: const Text('Polisi 110'),
            ),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
              onPressed: sending
                  ? null
                  : () async {
                      setD(() => sending = true);
                      final sosId =
                          'SOS-C-${DateTime.now().millisecondsSinceEpoch.toString().substring(8)}';
                      final uid = _supabase.auth.currentUser?.id ?? 'guest';
                      try {
                        final ch = _supabase.channel('safety-sos-alerts');
                        final ready = Completer<void>();
                        ch.subscribe((status, [_]) {
                          if (status == RealtimeSubscribeStatus.subscribed &&
                              !ready.isCompleted) {
                            ready.complete();
                          }
                        });
                        await ready.future.timeout(
                          const Duration(seconds: 2),
                          onTimeout: () {},
                        );
                        await ch.sendBroadcastMessage(
                          event: 'sos_alert',
                          payload: {
                            'id': sosId,
                            'sender_role': 'customer',
                            'sender_id': uid,
                            'category': 'Panic Button Beranda',
                            'created_at': DateTime.now().toIso8601String(),
                          },
                        );
                        await _supabase.removeChannel(ch);
                      } catch (_) {}
                      if (ctx.mounted) Navigator.pop(ctx);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Sinyal SOS #$sosId dikirim ke Pusat Keamanan 24 Jam!',
                            ),
                            backgroundColor: AppColors.danger,
                          ),
                        );
                      }
                    },
              icon: const Icon(Icons.campaign_rounded, size: 17),
              label: Text(sending ? 'Mengirim...' : 'Kirim SOS'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildModaTab({
    required int index,
    required IconData icon,
    required String label,
  }) {
    final active = _selectedMode == index;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _selectedMode = index),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(vertical: 11),
          decoration: BoxDecoration(
            color: active ? AppColors.goGreen : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
            boxShadow: active
                ? [
                    BoxShadow(
                      color: AppColors.goGreen.withValues(alpha: 0.25),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 16,
                color: active ? Colors.white : AppColors.textSecondary,
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: active ? Colors.white : AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPassengerModeSection() {
    const popularRoutes = [
      (
        origin: 'Palangka Raya',
        dest: 'Banjarmasin',
        tag: 'Pool & Door-to-Door',
        est: '±4 jam'
      ),
      (
        origin: 'Palangka Raya',
        dest: 'Sampit',
        tag: 'Pool & Door-to-Door',
        est: '±4,5 jam'
      ),
      (
        origin: 'Palangka Raya',
        dest: 'Pangkalan Bun',
        tag: 'MPV / HiAce',
        est: '±8 jam'
      ),
      (
        origin: 'Palangka Raya',
        dest: 'Kapuas',
        tag: 'Instant / PP',
        est: '±2,5 jam'
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Promo Group & Return Trip Banner
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: AppColors.goOrangeSoft,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: AppColors.goOrange.withValues(alpha: 0.35),
            ),
          ),
          child: const Row(
            children: [
              Icon(Icons.local_offer_rounded, color: AppColors.goOrange, size: 20),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Promo Group 4–7 Kursi (-10%) • Pulang-Pergi PP (-12%) • Pool-to-Pool lebih hemat!',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                    height: 1.3,
                  ),
                ),
              ),
            ],
          ),
        ),

        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 0.96,
          children: [
            _buildServiceTile(
              id: 'seat',
              title: 'Travel Door-to-Door',
              subtitle: 'Pilih kursi kabin • jemput di rumah & multi-stop',
              tag: 'Denah Kursi',
              icon: Icons.airline_seat_recline_normal_rounded,
              accent: AppColors.goGreen,
              bgTint: AppColors.goGreenSoft,
            ),
            _buildServiceTile(
              id: 'seat',
              preferPoolService: true,
              title: 'Pool-to-Pool Resmi',
              subtitle: 'Berangkat dari pool resmi • hemat Rp 15rb/kursi',
              tag: 'Lebih Hemat',
              icon: Icons.store_mall_directory_rounded,
              accent: AppColors.goBlue,
              bgTint: AppColors.goBlueSoft,
            ),
          ],
        ),
        const SizedBox(height: 12),
        _buildWideFeatureTile(
          title: 'Charter Mobil Rombongan (Privat)',
          subtitle:
              'Sewa 1 mobil MPV / HiAce penuh • bebas titik jemput-antar & opsi Pulang-Pergi (PP).',
          icon: Icons.directions_car_filled_rounded,
          color: AppColors.goGreenDark,
          bg: AppColors.goGreenSoft,
          onTap: () => _openServiceTrips('charter', 'Charter Travel Privat'),
        ),
        const SizedBox(height: 16),

        // Rute Perjalanan Ternama
        const Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Rute Perjalanan Ternama',
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
            Text(
              'Pool vs Door-to-Door',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: AppColors.goBlueDark,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: popularRoutes.map((r) {
              return Container(
                width: 215,
                margin: const EdgeInsets.only(right: 10),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppColors.cardBorder),
                  boxShadow: softCardShadow(),
                ),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () => _openServiceTrips(
                      'seat',
                      '${r.origin} → ${r.dest}',
                      initialOrigin: r.origin,
                      initialDest: r.dest,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(13),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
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
                                  r.tag,
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.goGreenDark,
                                  ),
                                ),
                              ),
                              Text(
                                r.est,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: AppColors.textSecondary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '${r.origin} ↔ ${r.dest}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 13.5,
                              color: AppColors.textPrimary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 3),
                          const Text(
                            'Tap untuk cek jadwal & pilih kursi',
                            style: TextStyle(
                              fontSize: 11,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
      ],
    );
  }

  Widget _buildCargoModeSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(bottom: 10),
          child: Text(
            'Sub-Varian Kendaraan Barang (Berat, Kubikasi m³, Dimensi, Koli)',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: AppColors.textSecondary,
            ),
          ),
        ),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 0.96,
          children: [
            _buildServiceTile(
              id: 'full_cargo',
              vehicleFilter: 'pickup',
              title: 'Pick Up',
              subtitle: 'Maks 1,5 Ton • 4 m³ • Pindahan & logistik cepat',
              tag: 'Ringan',
              icon: Icons.airport_shuttle_rounded,
              accent: AppColors.goBlue,
              bgTint: AppColors.goBlueSoft,
            ),
            _buildServiceTile(
              id: 'full_cargo',
              vehicleFilter: 'box_truck',
              title: 'Truk Sedang',
              subtitle: 'Engkel / Box • Maks 5 Ton • 14 m³ • Palet & koli',
              tag: 'Menengah',
              icon: Icons.local_shipping_outlined,
              accent: const Color(0xFF0D9488),
              bgTint: const Color(0xFFE6F7F5),
            ),
            _buildServiceTile(
              id: 'full_cargo',
              vehicleFilter: 'dump_truck',
              title: 'Truk Besar / Dump',
              subtitle: 'Maks 12 Ton • 22 m³ • Material, sawit, hidrolik',
              tag: 'Dump / Besar',
              icon: Icons.fire_truck_rounded,
              accent: AppColors.goOrange,
              bgTint: AppColors.goOrangeSoft,
            ),
            _buildServiceTile(
              id: 'full_cargo',
              vehicleFilter: 'flatbed_truck',
              title: 'Truk Tronton',
              subtitle: 'Maks 25 Ton • 45 m³ • Alat berat & proyek besar',
              tag: 'Heavy Duty',
              icon: Icons.local_shipping_rounded,
              accent: AppColors.goPurple,
              bgTint: AppColors.goPurpleSoft,
            ),
          ],
        ),
        const SizedBox(height: 12),
        _buildWideFeatureTile(
          title: 'Titip Paket & Koli Eceran (Aktual vs Volumetrik)',
          subtitle:
              'Hitung otomatis 1 m³ = 250 kg, asuransi, fragile & cetak label stiker per koli.',
          icon: Icons.inventory_2_rounded,
          color: const Color(0xFF0D9488),
          bg: const Color(0xFFE6F7F5),
          onTap: () => _openServiceTrips('parcel', 'Titip Paket / Koli'),
        ),
        const SizedBox(height: 12),

        // Kargo Khusus: Material Proyek, Stok Restoran, Hewan/Pet
        const Text(
          'Kargo Khusus',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _buildSpecialCargoChip(
                title: 'Material Proyek',
                subtitle: 'Batu, pasir, semen (Tronton/Dump)',
                icon: Icons.construction_rounded,
                color: AppColors.goOrange,
                bg: AppColors.goOrangeSoft,
                onTap: () => _openServiceTrips(
                  'full_cargo',
                  'Material Proyek',
                  vehicleFilter: 'dump_truck',
                ),
              ),
              _buildSpecialCargoChip(
                title: 'Barang Dapur / Resto',
                subtitle: 'Stok restoran & bahan pangan',
                icon: Icons.restaurant_rounded,
                color: AppColors.goGreenDark,
                bg: AppColors.goGreenSoft,
                onTap: () => _openServiceTrips(
                  'full_cargo',
                  'Barang Dapur / Resto',
                  vehicleFilter: 'box_truck',
                ),
              ),
              _buildSpecialCargoChip(
                title: 'Hewan / Pet Cargo',
                subtitle: 'Kandang berventilasi & aman',
                icon: Icons.pets_rounded,
                color: AppColors.goPurple,
                bg: AppColors.goPurpleSoft,
                onTap: () => _openServiceTrips(
                  'full_cargo',
                  'Hewan / Pet Cargo',
                  vehicleFilter: 'pickup',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Job Tender, Bid Tronton, Broadcast & Kalkulator Dimensi (Khusus Moda Barang)
        _buildWideFeatureTile(
          title: 'Kalkulator Dimensi (P×L×T → m³) & Tarif',
          subtitle:
              'Cek kubikasi muatan, rekomendasi Pick Up s.d. Tronton, dan estimasi harga real-time.',
          icon: Icons.calculate_rounded,
          color: AppColors.goGreenDark,
          bg: AppColors.goGreenSoft,
          onTap: _showDimensionAndPriceCalculator,
        ),
        const SizedBox(height: 10),
        _buildWideFeatureTile(
          title: 'Bid Mode Tronton (Tawar Harga Langsung)',
          subtitle:
              'Ajukan penawaran harga sesuai budget — pengemudi Tronton menerima atau tawar balik real-time.',
          icon: Icons.price_change_rounded,
          color: AppColors.goPurple,
          bg: AppColors.goPurpleSoft,
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const CustomerTrontonBidScreen(),
              ),
            );
          },
        ),
        const SizedBox(height: 10),
        _buildWideFeatureTile(
          title: 'Broadcast Job Pool & Job Tender Kargo',
          subtitle:
              'Sebar order ke semua driver online di area atau kirim brief tender untuk bid harga.',
          icon: Icons.gavel_rounded,
          color: AppColors.goBlueDark,
          bg: AppColors.goBlueSoft,
          onTap: () {
            showModalBottomSheet<void>(
              context: context,
              showDragHandle: true,
              builder: (ctx) => Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 26),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ListTile(
                      leading: const Icon(Icons.sensors_rounded,
                          color: AppColors.goGreen),
                      title: const Text('Broadcast Order ke Driver Online',
                          style: TextStyle(fontWeight: FontWeight.w800)),
                      subtitle: const Text(
                          'Langsung tampil di Job Pool semua driver aktif di area'),
                      onTap: () {
                        Navigator.pop(ctx);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const BusinessRentalBroadcastScreen(
                              initialTab: 0,
                            ),
                          ),
                        );
                      },
                    ),
                    ListTile(
                      leading: const Icon(Icons.gavel_rounded,
                          color: AppColors.goBlueDark),
                      title: const Text('Job Tender Kargo (Bid Supplier)',
                          style: TextStyle(fontWeight: FontWeight.w800)),
                      subtitle: const Text(
                          'Bandingkan penawaran dari beberapa driver-supplier'),
                      onTap: () {
                        Navigator.pop(ctx);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const CargoTenderScreen(),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildSpecialCargoChip({
    required String title,
    required String subtitle,
    required IconData icon,
    required Color color,
    required Color bg,
    required VoidCallback onTap,
  }) {
    return Container(
      width: 196,
      margin: const EdgeInsets.only(right: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.cardBorder),
        boxShadow: softCardShadow(),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, color: color, size: 20),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 12.5,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 10.8,
                          color: AppColors.textSecondary,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildVehicleUnitModeSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(bottom: 10),
          child: Text(
            'Sewa Unit Kendaraan Penuh (Instant atau Terjadwal)',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: AppColors.textSecondary,
            ),
          ),
        ),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 0.98,
          children: [
            _buildServiceTile(
              id: 'charter',
              vehicleFilter: 'mpv',
              title: 'Unit MPV Travel',
              subtitle: 'Charter 1 mobil MPV + sopir (rute fleksibel)',
              tag: 'Full Unit',
              icon: Icons.directions_car_filled_rounded,
              accent: AppColors.goGreen,
              bgTint: AppColors.goGreenSoft,
            ),
            _buildServiceTile(
              id: 'charter',
              vehicleFilter: 'minibus',
              title: 'Unit Minibus / Hiace',
              subtitle: 'Rombongan besar hingga 12–16 penumpang',
              tag: 'Rombongan',
              icon: Icons.directions_bus_filled_rounded,
              accent: AppColors.goBlue,
              bgTint: AppColors.goBlueSoft,
            ),
            _buildServiceTile(
              id: 'full_cargo',
              vehicleFilter: 'dump_truck',
              title: 'Unit Dump Truck',
              subtitle: 'Sewa unit proyek per ritase / kontrak harian',
              tag: 'Per Ritase',
              icon: Icons.fire_truck_rounded,
              accent: AppColors.goOrange,
              bgTint: AppColors.goOrangeSoft,
            ),
            _buildServiceTile(
              id: 'full_cargo',
              vehicleFilter: 'flatbed_truck',
              title: 'Unit Tronton',
              subtitle: 'Sewa penuh tronton bak berat antarkota',
              tag: 'Full Truck',
              icon: Icons.local_shipping_rounded,
              accent: AppColors.goPurple,
              bgTint: AppColors.goPurpleSoft,
            ),
          ],
        ),
        const SizedBox(height: 12),
        _buildWideFeatureTile(
          title: 'Sewa / Kontrak Carteran (Per Jam / Hari / Bulan)',
          subtitle:
              'Carter armada MPV, HiAce, Pick Up, Truk, atau Tronton dengan opsi driver, BBM & diskon durasi.',
          icon: Icons.handshake_rounded,
          color: AppColors.goBlueDark,
          bg: AppColors.goBlueSoft,
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const BusinessRentalBroadcastScreen(
                  initialTab: 1,
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildWideFeatureTile({
    required String title,
    required String subtitle,
    required IconData icon,
    required Color color,
    required Color bg,
    required VoidCallback onTap,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.cardBorder),
        boxShadow: softCardShadow(),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(15),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(icon, color: color, size: 24),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 11.8,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.arrow_forward_ios_rounded, size: 15, color: color),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildQuickBarAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(13),
            ),
            child: Icon(icon, color: Colors.white, size: 19),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildServiceTile({
    required String id,
    String? vehicleFilter,
    bool preferPoolService = false,
    required String title,
    required String subtitle,
    required String tag,
    required IconData icon,
    required Color accent,
    required Color bgTint,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.cardBorder),
        boxShadow: softCardShadow(),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => _openServiceTrips(
            id,
            title,
            vehicleFilter: vehicleFilter,
            preferPoolService: preferPoolService,
          ),
          borderRadius: BorderRadius.circular(22),
          child: Padding(
            padding: const EdgeInsets.all(15),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: bgTint,
                        borderRadius: BorderRadius.circular(15),
                      ),
                      child: Icon(icon, color: accent, size: 24),
                    ),
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: bgTint,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          tag,
                          style: TextStyle(
                            fontSize: 9.8,
                            fontWeight: FontWeight.w800,
                            color: accent,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 14.2,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 11.4,
                        color: AppColors.textSecondary,
                        height: 1.3,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
