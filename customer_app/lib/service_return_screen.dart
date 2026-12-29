import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher/url_launcher.dart';
import 'app_theme.dart';
import 'format_utils.dart';

/// State bersama untuk Alamat Favorit (Rumah, Gudang, Toko), Ulasan Pesanan,
/// Tiket Refund/Komplain, dan Laporan Lost & Found agar terhubung ke Booking & Riwayat.
class CustomerServiceState {
  CustomerServiceState._();
  static final CustomerServiceState instance = CustomerServiceState._();

  final List<Map<String, dynamic>> favoriteAddresses = [
    {
      'id': 'FAV-1',
      'category': 'Rumah',
      'label': 'Rumah Utama',
      'address': 'Jl. RTA Milono Km 3,5 No. 18, Palangka Raya',
      'note': 'Pagar hijau, dekat masjid',
    },
    {
      'id': 'FAV-2',
      'category': 'Gudang',
      'label': 'Gudang Distribusi Km 8',
      'address': 'Jl. Tjilik Riwut Km 8, Kawasan Pergudangan Blok B2',
      'note': 'PIC Gudang: Pak Agus (Buka 07:00–17:00)',
    },
    {
      'id': 'FAV-3',
      'category': 'Toko',
      'label': 'Toko Cabang Pasar Kahayan',
      'address': 'Jl. A. Yani No. 42, Dekat Pasar Kahayan, Palangka Raya',
      'note': 'Bongkar muat lewat pintu belakang',
    },
  ];

  /// Map orderId -> {rating, tags, comment, tip, created_at}
  final Map<String, Map<String, dynamic>> orderReviews = {};

  /// Tiket Refund & Komplain
  final List<Map<String, dynamic>> supportTickets = [];

  /// Laporan Lost & Found
  final List<Map<String, dynamic>> lostFoundReports = [];

  void addFavoriteAddress({
    required String category,
    required String label,
    required String address,
    String note = '',
  }) {
    favoriteAddresses.insert(0, {
      'id': 'FAV-${DateTime.now().millisecondsSinceEpoch.toString().substring(8)}',
      'category': category,
      'label': label,
      'address': address,
      'note': note,
    });
  }
}

/// Pusat Layanan & Return (Tahap 8):
/// 1. Alamat Favorit (Rumah, Gudang, Toko)
/// 2. Refund & Komplain Terintegrasi
/// 3. Lost & Found (Barang Tertinggal di Travel / Truk + WhatsApp)
/// 4. Customer Support In-App Chat & WhatsApp CS
class ServiceReturnScreen extends StatefulWidget {
  final int initialTab;
  final Map<String, dynamic>? prefilledOrder;
  final bool embedded;

  const ServiceReturnScreen({
    super.key,
    this.initialTab = 0,
    this.prefilledOrder,
    this.embedded = false,
  });

  @override
  State<ServiceReturnScreen> createState() => _ServiceReturnScreenState();
}

class _ServiceReturnScreenState extends State<ServiceReturnScreen>
    with SingleTickerProviderStateMixin {
  final _supabase = Supabase.instance.client;
  final _svc = CustomerServiceState.instance;
  late final TabController _tabController;

  // Refund & Komplain form
  String _complaintCategory = 'Barang Rusak / Kurang';
  final _refundOrderCtrl = TextEditingController();
  final _refundAmountCtrl = TextEditingController();
  final _complaintDescCtrl = TextEditingController();
  Uint8List? _complaintPhotoBytes;
  String? _complaintPhotoName;
  bool _submittingTicket = false;

  // Lost & Found form
  final _lfOrderCtrl = TextEditingController();
  final _lfItemCtrl = TextEditingController();
  final _lfSpotCtrl = TextEditingController(text: 'Bagasi belakang / Bak truk');
  Uint8List? _lfPhotoBytes;
  String? _lfPhotoName;
  bool _submittingLf = false;

  // In-app CS Chat
  final _csInputCtrl = TextEditingController();
  final List<Map<String, dynamic>> _csMessages = [
    {
      'from': 'cs',
      'text':
          'Halo! Selamat datang di Layanan Bantuan Travel & Kargo. Ada kendala pesanan, pengajuan refund, atau barang tertinggal (Lost & Found)?',
      'time': 'Sekarang',
    },
  ];

  static const String _csWhatsAppNumber = '6281200008899';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 4,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 3),
    );
    final o = widget.prefilledOrder;
    if (o != null) {
      final oid = (o['id'] ?? '').toString();
      final shortId = oid.length > 8 ? oid.substring(0, 8) : oid;
      _refundOrderCtrl.text = '#$shortId';
      _lfOrderCtrl.text = '#$shortId';
      final price = (o['total_price'] as num?)?.round();
      if (price != null && price > 0) {
        _refundAmountCtrl.text = price.toString();
      }
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _refundOrderCtrl.dispose();
    _refundAmountCtrl.dispose();
    _complaintDescCtrl.dispose();
    _lfOrderCtrl.dispose();
    _lfItemCtrl.dispose();
    _lfSpotCtrl.dispose();
    _csInputCtrl.dispose();
    super.dispose();
  }

  Future<void> _openWhatsApp(String message, {String? customPhone}) async {
    final phone = normalizeWhatsAppPhone(customPhone ?? _csWhatsAppNumber);
    final url =
        'https://wa.me/${phone.isNotEmpty ? phone : _csWhatsAppNumber}?text=${Uri.encodeComponent(message)}';
    final uri = Uri.parse(url);
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tidak dapat membuka WhatsApp.')),
      );
    }
  }

  Future<void> _pickPhoto({required bool isLostFound}) async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1400,
        imageQuality: 78,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      setState(() {
        if (isLostFound) {
          _lfPhotoBytes = bytes;
          _lfPhotoName = picked.name;
        } else {
          _complaintPhotoBytes = bytes;
          _complaintPhotoName = picked.name;
        }
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memilih foto: $e')),
      );
    }
  }

  Future<void> _showAddFavoriteDialog() async {
    String category = 'Rumah';
    final labelCtrl = TextEditingController();
    final addressCtrl = TextEditingController();
    final noteCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Simpan Alamat Favorit'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  children: const ['Rumah', 'Gudang', 'Toko', 'Proyek'].map((c) {
                    return ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(c),
                      selected: category == c,
                      onSelected: (_) => setD(() => category = c),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: labelCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nama Tempat',
                    hintText: 'Contoh: Gudang Utama / Rumah Ibu',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: addressCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Alamat Lengkap',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: noteCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Patokan / PIC (Opsional)',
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
                if (labelCtrl.text.trim().isEmpty ||
                    addressCtrl.text.trim().isEmpty) {
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: const Text('Simpan'),
            ),
          ],
        ),
      ),
    );

    if (ok == true && mounted) {
      setState(() {
        _svc.addFavoriteAddress(
          category: category,
          label: labelCtrl.text.trim(),
          address: addressCtrl.text.trim(),
          note: noteCtrl.text.trim(),
        );
      });
    }
    labelCtrl.dispose();
    addressCtrl.dispose();
    noteCtrl.dispose();
  }

  Future<void> _submitRefundComplaint() async {
    final desc = _complaintDescCtrl.text.trim();
    if (desc.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Jelaskan kendala atau alasan pengajuan refund.'),
        ),
      );
      return;
    }

    setState(() => _submittingTicket = true);
    final ticketId =
        'RFD-${DateTime.now().millisecondsSinceEpoch.toString().substring(8)}';
    final amount =
        int.tryParse(_refundAmountCtrl.text.replaceAll(RegExp(r'[^0-9]'), '')) ??
            0;
    final uid = _supabase.auth.currentUser?.id;

    final record = {
      'id': ticketId,
      'order_ref': _refundOrderCtrl.text.trim().isEmpty
          ? 'Umum'
          : _refundOrderCtrl.text.trim(),
      'category': _complaintCategory,
      'refund_amount': amount,
      'description': desc,
      'photo_name': _complaintPhotoName,
      'status': 'Investigasi CS',
      'created_at': formatDepartureTime(DateTime.now().toIso8601String()),
    };

    try {
      if (uid != null) {
        await _supabase.from('support_tickets').insert({
          'customer_id': uid,
          'ticket_code': ticketId,
          'ticket_type': 'refund_complaint',
          'order_ref': record['order_ref'],
          'category': _complaintCategory,
          'refund_amount': amount,
          'description': desc,
          'status': 'open',
        });
      }
    } catch (_) {}

    if (!mounted) return;
    setState(() {
      _submittingTicket = false;
      _svc.supportTickets.insert(0, record);
      _complaintDescCtrl.clear();
      _complaintPhotoBytes = null;
      _complaintPhotoName = null;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Tiket Komplain/Refund #$ticketId terkirim! Tim CS akan memverifikasi maksimal 1×24 jam.',
        ),
        backgroundColor: AppColors.goGreenDark,
      ),
    );
  }

  Future<void> _submitLostFound() async {
    final item = _lfItemCtrl.text.trim();
    if (item.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Tuliskan barang yang tertinggal (contoh: 2 bungkus kerupuk ikan di bak truk).',
          ),
        ),
      );
      return;
    }

    setState(() => _submittingLf = true);
    final lfId =
        'LF-${DateTime.now().millisecondsSinceEpoch.toString().substring(8)}';
    final orderRef = _lfOrderCtrl.text.trim().isEmpty
        ? 'Terakhir'
        : _lfOrderCtrl.text.trim();
    final spot = _lfSpotCtrl.text.trim();
    final uid = _supabase.auth.currentUser?.id;

    final report = {
      'id': lfId,
      'order_ref': orderRef,
      'item': item,
      'spot': spot,
      'photo_name': _lfPhotoName,
      'status': 'Menghubungi Sopir',
      'created_at': formatDepartureTime(DateTime.now().toIso8601String()),
    };

    try {
      if (uid != null) {
        await _supabase.from('support_tickets').insert({
          'customer_id': uid,
          'ticket_code': lfId,
          'ticket_type': 'lost_and_found',
          'order_ref': orderRef,
          'category': 'Lost & Found',
          'description': '$item (Lokasi: $spot)',
          'status': 'open',
        });
      }
    } catch (_) {}

    if (!mounted) return;
    setState(() {
      _submittingLf = false;
      _svc.lostFoundReports.insert(0, report);
      _lfItemCtrl.clear();
      _lfPhotoBytes = null;
      _lfPhotoName = null;
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Laporan Lost & Found #$lfId tercatat! Anda juga bisa langsung kirim WA ke tim Lost & Found.',
        ),
        backgroundColor: AppColors.goGreenDark,
      ),
    );
  }

  void _sendCsMessage(String text) {
    final msg = text.trim();
    if (msg.isEmpty) return;
    _csInputCtrl.clear();
    final lower = msg.toLowerCase();
    String reply;
    if (lower.contains('refund') || lower.contains('komplain')) {
      reply =
          'Untuk pengajuan refund/komplain, buka tab "Refund & Komplain" di layar ini dan lampirkan foto bukti. Dana refund diproses ke rekening/e-wallet maksimal 1×24 jam setelah verifikasi.';
    } else if (lower.contains('kerupuk') ||
        lower.contains('ketinggalan') ||
        lower.contains('tertinggal') ||
        lower.contains('lost')) {
      reply =
          'Tenang! Segera isi tab "Lost & Found" dan tekan tombol WhatsApp Lost & Found. Kami langsung menghubungi sopir armada agar barang Anda diamankan di pool terdekat.';
    } else if (lower.contains('invoice') || lower.contains('resi')) {
      reply =
          'Invoice e-Faktur PDF dan Resi Pengiriman bisa diunduh kapan saja dari tab "Pesanan Saya" (ikon struk & cetak label di setiap riwayat).';
    } else {
      reply =
          'Terima kasih atas pesan Anda. Agen CS kami telah menerima tiket ini. Untuk respon darurat < 2 menit, klik tombol "Chat WhatsApp CS" di atas ya!';
    }

    setState(() {
      _csMessages.add({'from': 'user', 'text': msg, 'time': 'Baru saja'});
      _csMessages.add({'from': 'cs', 'text': reply, 'time': 'Baru saja'});
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surfaceBg,
      appBar: AppBar(
        automaticallyImplyLeading: !widget.embedded,
        title: const Text('Layanan, Alamat & Return'),
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabs: const [
            Tab(text: 'Alamat Favorit'),
            Tab(text: 'Refund & Komplain'),
            Tab(text: 'Lost & Found'),
            Tab(text: 'CS In-App & WA'),
          ],
        ),
      ),
      body: AppViewport(
        child: TabBarView(
          controller: _tabController,
          children: [
            _buildFavoriteAddressesTab(),
            _buildRefundComplaintTab(),
            _buildLostFoundTab(),
            _buildCsSupportTab(),
          ],
        ),
      ),
    );
  }

  // ==================== TAB 1: ALAMAT FAVORIT (RUMAH, GUDANG, TOKO) ====================
  Widget _buildFavoriteAddressesTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [AppColors.goGreenDeep, AppColors.goGreenDark],
            ),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            children: [
              const Icon(Icons.bookmarks_rounded,
                  color: AppColors.goGreenGlow, size: 24),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Alamat Favorit (1-Tap saat Booking)',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                      ),
                    ),
                    Text(
                      'Simpan alamat Rumah, Gudang, Toko & Proyek agar order ulang lebih cepat.',
                      style: TextStyle(color: Colors.white70, fontSize: 11.8),
                    ),
                  ],
                ),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: AppColors.goGreenDark,
                  minimumSize: const Size(0, 38),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                onPressed: _showAddFavoriteDialog,
                child: const Text('+ Tambah'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        ..._svc.favoriteAddresses.map((fav) {
          final cat = (fav['category'] ?? 'Rumah').toString();
          final icon = cat == 'Gudang'
              ? Icons.warehouse_rounded
              : (cat == 'Toko'
                  ? Icons.storefront_rounded
                  : (cat == 'Proyek'
                      ? Icons.construction_rounded
                      : Icons.home_rounded));
          final color = cat == 'Gudang'
              ? AppColors.goBlueDark
              : (cat == 'Toko'
                  ? AppColors.goOrange
                  : (cat == 'Proyek' ? AppColors.goPurple : AppColors.goGreen));

          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppColors.cardBorder),
              boxShadow: softCardShadow(),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(icon, color: color, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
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
                              cat,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: color,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              fav['label']?.toString() ?? '-',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13.8,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        fav['address']?.toString() ?? '-',
                        style: const TextStyle(fontSize: 12.2),
                      ),
                      if ((fav['note'] ?? '').toString().isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          'Catatan: ${fav['note']}',
                          style: const TextStyle(
                            fontSize: 11.2,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline_rounded, size: 19),
                  onPressed: () {
                    setState(() => _svc.favoriteAddresses.remove(fav));
                  },
                ),
              ],
            ),
          );
        }),
      ],
    );
  }

  // ==================== TAB 2: REFUND & KOMPLAIN TERINTEGRASI ====================
  Widget _buildRefundComplaintTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: AppColors.cardBorder),
            boxShadow: softCardShadow(),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Row(
                children: [
                  Icon(Icons.assignment_return_rounded,
                      color: AppColors.danger, size: 21),
                  SizedBox(width: 8),
                  Text(
                    'Ajukan Refund & Komplain Order',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _complaintCategory,
                decoration: const InputDecoration(labelText: 'Kategori Kendala'),
                items: const [
                  DropdownMenuItem(
                    value: 'Barang Rusak / Kurang',
                    child: Text('Barang Rusak / Kurang (Klaim Asuransi)'),
                  ),
                  DropdownMenuItem(
                    value: 'Keterlambatan Pengiriman',
                    child: Text('Keterlambatan Pengiriman'),
                  ),
                  DropdownMenuItem(
                    value: 'Salah Tagihan / Overcharge',
                    child: Text('Salah Tagihan / Overcharge'),
                  ),
                  DropdownMenuItem(
                    value: 'Pembatalan / Refund DP 30%',
                    child: Text('Pembatalan / Refund DP 30%'),
                  ),
                  DropdownMenuItem(
                    value: 'Pelayanan Armada / Sopir',
                    child: Text('Pelayanan Armada / Sopir'),
                  ),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _complaintCategory = v);
                },
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _refundOrderCtrl,
                      decoration: const InputDecoration(
                        labelText: 'ID Pesanan',
                        hintText: '#A1B2C3D4',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _refundAmountCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Nominal Refund (Rp)',
                        hintText: 'Opsional',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _complaintDescCtrl,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Kronologi / Detail Komplain',
                  hintText:
                      'Jelaskan kondisi barang, jadwal, atau bukti yang perlu ditindaklanjuti...',
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () => _pickPhoto(isLostFound: false),
                icon: const Icon(Icons.add_a_photo_outlined, size: 18),
                label: Text(
                  _complaintPhotoName != null
                      ? 'Foto Bukti: $_complaintPhotoName'
                      : 'Lampirkan Foto Bukti (Opsional)',
                ),
              ),
              if (_complaintPhotoBytes != null) ...[
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Image.memory(
                    _complaintPhotoBytes!,
                    height: 120,
                    fit: BoxFit.cover,
                  ),
                ),
              ],
              const SizedBox(height: 14),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
                onPressed: _submittingTicket ? null : _submitRefundComplaint,
                icon: const Icon(Icons.send_rounded, size: 18),
                label: Text(
                  _submittingTicket
                      ? 'Mengirim Pengajuan...'
                      : 'Kirim Tiket Refund / Komplain',
                ),
              ),
            ],
          ),
        ),
        if (_svc.supportTickets.isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text(
            'Riwayat Tiket Komplain & Refund',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
          ),
          const SizedBox(height: 8),
          ..._svc.supportTickets.map((t) {
            final amt = (t['refund_amount'] as num? ?? 0);
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(13),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.cardBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '${t['id']} • Order ${t['order_ref']}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.goOrangeSoft,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          t['status'].toString(),
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: AppColors.goOrange,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${t['category']}${amt > 0 ? ' • Pengajuan ${formatRupiah(amt)}' : ''}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppColors.goBlueDark,
                    ),
                  ),
                  Text(
                    t['description'].toString(),
                    style: const TextStyle(
                      fontSize: 11.8,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ],
    );
  }

  // ==================== TAB 3: LOST & FOUND (BARANG TERTINGGAL) ====================
  Widget _buildLostFoundTab() {
    final driverPhone = widget.prefilledOrder?['driver_phone']?.toString();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [AppColors.goOrange, Color(0xFFEA580C)],
            ),
            borderRadius: BorderRadius.circular(20),
          ),
          child: const Row(
            children: [
              Icon(Icons.luggage_rounded, color: Colors.white, size: 28),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Lost & Found — Barang Tertinggal',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                        fontSize: 14.5,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Kerupuk oleh-oleh ketinggalan di truk, HP di kursi travel, atau kardus terselip? Laporkan segera!',
                      style: TextStyle(color: Colors.white, fontSize: 11.8),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: AppColors.cardBorder),
            boxShadow: softCardShadow(),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Pilih Contoh Cepat atau Tulis Sendiri:',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.2),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: const [
                  'Kerupuk / oleh-oleh tertinggal di truk',
                  'HP / Dompet di kursi travel',
                  '1 Koli / Kardus tersisa di bak',
                  'Tas / Jaket di bagasi kabin',
                ].map((ex) {
                  return ActionChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(ex, style: const TextStyle(fontSize: 11.2)),
                    onPressed: () => setState(() => _lfItemCtrl.text = ex),
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _lfOrderCtrl,
                decoration: const InputDecoration(
                  labelText: 'Nomor Pesanan / Plat Armada',
                  hintText: 'Contoh: #A1B2C3D4 atau KH 1234 AB',
                  prefixIcon: Icon(Icons.confirmation_number_outlined),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _lfItemCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Ciri-ciri Barang yang Tertinggal',
                  hintText:
                      'Contoh: 2 bungkus besar kerupuk ikan warna kuning dalam plastik merah',
                  prefixIcon: Icon(Icons.inventory_2_outlined),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _lfSpotCtrl,
                decoration: const InputDecoration(
                  labelText: 'Perkiraan Lokasi di Kendaraan',
                  prefixIcon: Icon(Icons.event_seat_outlined),
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () => _pickPhoto(isLostFound: true),
                icon: const Icon(Icons.photo_camera_outlined, size: 18),
                label: Text(
                  _lfPhotoName != null
                      ? 'Foto Barang: $_lfPhotoName'
                      : 'Foto Contoh Barang (Opsional)',
                ),
              ),
              if (_lfPhotoBytes != null) ...[
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Image.memory(
                    _lfPhotoBytes!,
                    height: 110,
                    fit: BoxFit.cover,
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _submittingLf ? null : _submitLostFound,
                      icon: const Icon(Icons.search_rounded, size: 18),
                      label: Text(
                        _submittingLf ? 'Mengirim...' : 'Laporkan Lost & Found',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF15803D),
                  side: const BorderSide(color: Color(0xFF22C55E)),
                ),
                onPressed: () {
                  final item = _lfItemCtrl.text.trim().isEmpty
                      ? 'Barang tertinggal di armada'
                      : _lfItemCtrl.text.trim();
                  final ref = _lfOrderCtrl.text.trim().isEmpty
                      ? '-'
                      : _lfOrderCtrl.text.trim();
                  _openWhatsApp(
                    'Halo Tim Lost & Found Travel & Kargo!\n'
                    'Order/Armada: $ref\n'
                    'Barang Tertinggal: $item\n'
                    'Perkiraan Posisi: ${_lfSpotCtrl.text.trim()}\n'
                    'Mohon bantu cek dengan sopir ya, terima kasih!',
                    customPhone: driverPhone,
                  );
                },
                icon: const Icon(Icons.chat_rounded, size: 18),
                label: Text(
                  driverPhone != null && driverPhone.isNotEmpty
                      ? 'Hubungi WA Lost & Found / Sopir'
                      : 'Kirim WhatsApp Lost & Found (Cepat)',
                ),
              ),
            ],
          ),
        ),
        if (_svc.lostFoundReports.isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text(
            'Laporan Lost & Found Anda',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
          ),
          const SizedBox(height: 8),
          ..._svc.lostFoundReports.map((r) {
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(13),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.goOrange.withValues(alpha: 0.4)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '${r['id']} • Order ${r['order_ref']}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                        ),
                      ),
                      Text(
                        r['status'].toString(),
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: AppColors.goOrange,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    r['item'].toString(),
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
                    ),
                  ),
                  Text(
                    'Posisi: ${r['spot']} • ${r['created_at']}',
                    style: const TextStyle(
                      fontSize: 11.2,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ],
    );
  }

  // ==================== TAB 4: CUSTOMER SUPPORT IN-APP & WHATSAPP ====================
  Widget _buildCsSupportTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF16A34A),
                  ),
                  onPressed: () => _openWhatsApp(
                    'Halo CS Travel & Kargo, saya butuh bantuan terkait pesanan saya.',
                  ),
                  icon: const Icon(Icons.support_agent_rounded, size: 18),
                  label: const Text('Chat WhatsApp CS 24 Jam'),
                ),
              ),
            ],
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: const [
              'Cara ajukan refund?',
              'Kerupuk ketinggalan di truk',
              'Cetak ulang invoice & resi',
              'Hubungkan ke CS manusia',
            ].map((q) {
              return Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ActionChip(
                  visualDensity: VisualDensity.compact,
                  label: Text(q, style: const TextStyle(fontSize: 11.5)),
                  onPressed: () => _sendCsMessage(q),
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            itemCount: _csMessages.length,
            itemBuilder: (context, i) {
              final m = _csMessages[i];
              final isUser = m['from'] == 'user';
              return Align(
                alignment:
                    isUser ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 10,
                  ),
                  constraints: const BoxConstraints(maxWidth: 320),
                  decoration: BoxDecoration(
                    color: isUser ? AppColors.goGreen : Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    border: isUser
                        ? null
                        : Border.all(color: AppColors.cardBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        m['text'].toString(),
                        style: TextStyle(
                          color: isUser ? Colors.white : AppColors.textPrimary,
                          fontSize: 13,
                          height: 1.35,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        m['time'].toString(),
                        style: TextStyle(
                          color: isUser
                              ? Colors.white70
                              : AppColors.textSecondary,
                          fontSize: 10,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 14),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: AppColors.cardBorder)),
          ),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _csInputCtrl,
                  onSubmitted: _sendCsMessage,
                  decoration: const InputDecoration(
                    hintText: 'Tulis pertanyaan ke Customer Support...',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                style: IconButton.styleFrom(backgroundColor: AppColors.goGreen),
                onPressed: () => _sendCsMessage(_csInputCtrl.text),
                icon: const Icon(Icons.send_rounded, color: Colors.white),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
