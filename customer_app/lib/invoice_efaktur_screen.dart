import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app_theme.dart';
import 'format_utils.dart';

/// Layar Pratinjau & Cetak PDF Invoice + e-Faktur Pajak Otomatis untuk Perusahaan (B2B).
class InvoiceEfakturScreen extends StatefulWidget {
  final Map<String, dynamic> order;

  const InvoiceEfakturScreen({super.key, required this.order});

  @override
  State<InvoiceEfakturScreen> createState() => _InvoiceEfakturScreenState();
}

class _InvoiceEfakturScreenState extends State<InvoiceEfakturScreen> {
  late final TextEditingController _companyCtrl;
  final _npwpCtrl = TextEditingController(text: '01.234.567.8-901.000');
  final _addressCtrl = TextEditingController();
  bool _includePpn11 = true;
  bool _printing = false;

  String get _orderId => (widget.order['id'] ?? '').toString();
  String get _shortId =>
      _orderId.length > 8 ? _orderId.substring(0, 8).toUpperCase() : _orderId;
  String get _desc => (widget.order['item_description'] ?? '').toString();
  num get _baseTotal => (widget.order['total_price'] as num? ?? 0);
  num get _ppnAmount => _includePpn11 ? (_baseTotal * 0.11).round() : 0;
  num get _grandTotal => _baseTotal + _ppnAmount;

  String get _invoiceNumber {
    final now = DateTime.now();
    final ym = '${now.year}${now.month.toString().padLeft(2, '0')}';
    return 'INV/TK/$ym/$_shortId';
  }

  String get _efakturSeries {
    final hash = _orderId.hashCode.abs().toString().padLeft(8, '0');
    return '010.000-26.${hash.substring(0, 8)}';
  }

  String get _detectedPaymentMethod {
    final match = RegExp(r'Bayar:\s*([^|]+)').firstMatch(_desc);
    return match?.group(1)?.trim() ?? 'Cash (Tunai)';
  }

  String? get _detectedDpInfo {
    final match = RegExp(r'DP 30%[^|]+').firstMatch(_desc);
    return match?.group(0)?.trim();
  }

  String? get _detectedSplitInfo {
    final match = RegExp(r'Split:\s*([^|]+)').firstMatch(_desc);
    return match?.group(1)?.trim();
  }

  @override
  void initState() {
    super.initState();
    final meta = Supabase.instance.client.auth.currentUser?.userMetadata ?? {};
    _companyCtrl = TextEditingController(
      text: (meta['full_name'] ?? 'Perusahaan Pelanggan').toString(),
    );
    _addressCtrl.text = cleanAddress(widget.order['pickup_address']);
  }

  @override
  void dispose() {
    _companyCtrl.dispose();
    _npwpCtrl.dispose();
    _addressCtrl.dispose();
    super.dispose();
  }

  Future<Uint8List> _buildInvoicePdf(PdfPageFormat format) async {
    final doc = pw.Document();
    final now = DateTime.now();
    final dateStr =
        '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}';
    final route = widget.order['origin_city'] != null &&
            widget.order['dest_city'] != null
        ? '${widget.order['origin_city']} -> ${widget.order['dest_city']}'
        : '${cleanAddress(widget.order['pickup_address'])} -> ${cleanAddress(widget.order['dropoff_address'])}';

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (_) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              // Header
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'PT TRAVEL & KARGO NUSANTARA',
                        style: pw.TextStyle(
                          fontSize: 16,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColor.fromHex('#00810F'),
                        ),
                      ),
                      pw.SizedBox(height: 2),
                      pw.Text(
                        'NPWP PKP: 09.881.234.5-711.000',
                        style: const pw.TextStyle(fontSize: 9.5),
                      ),
                      pw.Text(
                        'Layanan Travel Penumpang, Dump Truck & Logistik Tronton',
                        style: const pw.TextStyle(
                          fontSize: 9,
                          color: PdfColors.grey700,
                        ),
                      ),
                    ],
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Text(
                        _includePpn11
                            ? 'INVOICE & e-FAKTUR PAJAK'
                            : 'INVOICE RESMI',
                        style: pw.TextStyle(
                          fontSize: 14,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.SizedBox(height: 3),
                      pw.Text(
                        'No: $_invoiceNumber',
                        style: const pw.TextStyle(fontSize: 9.5),
                      ),
                      if (_includePpn11)
                        pw.Text(
                          'NSFP: $_efakturSeries',
                          style: const pw.TextStyle(fontSize: 9.5),
                        ),
                      pw.Text(
                        'Tanggal: $dateStr',
                        style: const pw.TextStyle(fontSize: 9.5),
                      ),
                    ],
                  ),
                ],
              ),
              pw.Divider(thickness: 1.4, height: 22),

              // Info Wajib Pajak / Pelanggan
              pw.Container(
                padding: const pw.EdgeInsets.all(10),
                decoration: pw.BoxDecoration(
                  color: PdfColors.grey100,
                  borderRadius: pw.BorderRadius.circular(6),
                ),
                child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            'DITAGIHKAN KEPADA:',
                            style: pw.TextStyle(
                              fontSize: 8.5,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColors.grey700,
                            ),
                          ),
                          pw.SizedBox(height: 3),
                          pw.Text(
                            _companyCtrl.text.trim().isEmpty
                                ? 'Pelanggan'
                                : _companyCtrl.text.trim(),
                            style: pw.TextStyle(
                              fontSize: 11,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                          if (_includePpn11 &&
                              _npwpCtrl.text.trim().isNotEmpty)
                            pw.Text(
                              'NPWP: ${_npwpCtrl.text.trim()}',
                              style: const pw.TextStyle(fontSize: 9.5),
                            ),
                          pw.Text(
                            _addressCtrl.text.trim(),
                            style: const pw.TextStyle(fontSize: 9),
                          ),
                        ],
                      ),
                    ),
                    pw.SizedBox(width: 12),
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.end,
                      children: [
                        pw.Text(
                          'METODE PEMBAYARAN',
                          style: pw.TextStyle(
                            fontSize: 8.5,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.grey700,
                          ),
                        ),
                        pw.SizedBox(height: 3),
                        pw.Text(
                          _detectedPaymentMethod,
                          style: pw.TextStyle(
                            fontSize: 10.5,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                        pw.Text(
                          'Status: ${orderStatusLabel((widget.order['status'] ?? 'pending').toString())}',
                          style: const pw.TextStyle(fontSize: 9.5),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              pw.SizedBox(height: 16),

              // Tabel Item Layanan
              pw.Table(
                border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.7),
                columnWidths: const {
                  0: pw.FlexColumnWidth(3.6),
                  1: pw.FlexColumnWidth(1.4),
                  2: pw.FlexColumnWidth(1.5),
                },
                children: [
                  pw.TableRow(
                    decoration: const pw.BoxDecoration(
                      color: PdfColors.grey200,
                    ),
                    children: [
                      _pdfCell('Deskripsi Jasa & Rute', bold: true),
                      _pdfCell('Kapasitas', bold: true),
                      _pdfCell('Jumlah (IDR)', bold: true, alignRight: true),
                    ],
                  ),
                  pw.TableRow(
                    children: [
                      _pdfCell(
                        '${serviceTypeLabel(widget.order['service_type'])} ($route)\n'
                        'Muat: ${cleanAddress(widget.order['pickup_address'])}\n'
                        'Bongkar: ${cleanAddress(widget.order['dropoff_address'])}'
                        '${_desc.isNotEmpty ? '\nRincian: $_desc' : ''}',
                      ),
                      _pdfCell(
                        (widget.order['seats_booked'] as num? ?? 0) > 0
                            ? '${widget.order['seats_booked']} Kursi'
                            : formatCargoCapacity(
                                widget.order['cargo_weight_kg'] ?? 0,
                              ),
                      ),
                      _pdfCell(formatRupiah(_baseTotal), alignRight: true),
                    ],
                  ),
                ],
              ),
              pw.SizedBox(height: 14),

              // Rincian Pajak & Total
              pw.Align(
                alignment: pw.Alignment.centerRight,
                child: pw.Container(
                  width: 250,
                  child: pw.Column(
                    children: [
                      _pdfSumRow('Dasar Pengenaan Pajak (DPP)', formatRupiah(_baseTotal)),
                      if (_includePpn11)
                        _pdfSumRow('PPN (11%)', formatRupiah(_ppnAmount)),
                      pw.Divider(thickness: 1.2),
                      _pdfSumRow(
                        'TOTAL TAGIHAN',
                        formatRupiah(_grandTotal),
                        bold: true,
                      ),
                    ],
                  ),
                ),
              ),

              if (_detectedDpInfo != null || _detectedSplitInfo != null) ...[
                pw.SizedBox(height: 12),
                pw.Container(
                  padding: const pw.EdgeInsets.all(10),
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(color: PdfColors.grey400),
                    borderRadius: pw.BorderRadius.circular(6),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'SKEMA PEMBAYARAN B2B:',
                        style: pw.TextStyle(
                          fontSize: 9,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      if (_detectedDpInfo != null)
                        pw.Text(
                          '- $_detectedDpInfo',
                          style: const pw.TextStyle(fontSize: 9),
                        ),
                      if (_detectedSplitInfo != null)
                        pw.Text(
                          '- Split Payment: $_detectedSplitInfo',
                          style: const pw.TextStyle(fontSize: 9),
                        ),
                    ],
                  ),
                ),
              ],

              pw.Spacer(),
              pw.Divider(),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Expanded(
                    child: pw.Text(
                      'Dokumen ini diterbitkan secara elektronik oleh sistem Travel & Kargo dan sah sebagai bukti penagihan serta lampiran e-Faktur Pajak.',
                      style: const pw.TextStyle(
                        fontSize: 8.5,
                        color: PdfColors.grey700,
                      ),
                    ),
                  ),
                  pw.SizedBox(width: 14),
                  pw.BarcodeWidget(
                    barcode: pw.Barcode.qrCode(),
                    data: '$_invoiceNumber|$_efakturSeries|$_grandTotal',
                    width: 62,
                    height: 62,
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );

    return doc.save();
  }

  pw.Widget _pdfCell(String text, {bool bold = false, bool alignRight = false}) {
    return pw.Padding(
      padding: const pw.EdgeInsets.all(7),
      child: pw.Text(
        text,
        textAlign: alignRight ? pw.TextAlign.right : pw.TextAlign.left,
        style: pw.TextStyle(
          fontSize: 9,
          fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
        ),
      ),
    );
  }

  pw.Widget _pdfSumRow(String label, String val, {bool bold = false}) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(
            label,
            style: pw.TextStyle(
              fontSize: bold ? 10.5 : 9.5,
              fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
            ),
          ),
          pw.Text(
            val,
            style: pw.TextStyle(
              fontSize: bold ? 11 : 9.5,
              fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _printInvoice() async {
    setState(() => _printing = true);
    try {
      await Printing.layoutPdf(
        name: 'Invoice_eFaktur_$_shortId.pdf',
        onLayout: _buildInvoicePdf,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal membuat PDF Invoice: $e'),
          backgroundColor: AppColors.danger,
        ),
      );
    } finally {
      if (mounted) setState(() => _printing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surfaceBg,
      appBar: AppBar(title: Text('Invoice & e-Faktur #$_shortId')),
      bottomNavigationBar: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: AppColors.cardBorder)),
        ),
        child: SafeArea(
          top: false,
          child: AppViewport(
            shrinkHeight: true,
            child: FilledButton.icon(
              onPressed: _printing ? null : _printInvoice,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 15),
              ),
              icon: _printing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.picture_as_pdf_rounded, size: 20),
              label: const Text(
                'Download / Cetak PDF Invoice & e-Faktur',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ),
      ),
      body: AppViewport(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Data Perusahaan / NPWP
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
                    'Identitas Perusahaan / Wajib Pajak (B2B)',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _companyCtrl,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Nama Perusahaan / Penerima Invoice',
                      prefixIcon: Icon(Icons.business_rounded),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _npwpCtrl,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'NPWP Perusahaan (untuk e-Faktur)',
                      prefixIcon: Icon(Icons.receipt_long_rounded),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _addressCtrl,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Alamat Penagihan',
                      prefixIcon: Icon(Icons.location_on_outlined),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 6),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    activeThumbColor: AppColors.goGreen,
                    title: const Text(
                      'Terbitkan e-Faktur Pajak (PPN 11%)',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                      ),
                    ),
                    subtitle: Text(
                      'Nomor Seri Faktur: $_efakturSeries',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    value: _includePpn11,
                    onChanged: (v) => setState(() => _includePpn11 = v),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 14),

            // Pratinjau Ringkas Invoice
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: AppColors.goGreen.withValues(alpha: 0.4)),
                boxShadow: softCardShadow(),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        _invoiceNumber,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          color: AppColors.goGreenDark,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.goBlueSoft,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          _detectedPaymentMethod,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: AppColors.goBlueDark,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 20),
                  _row('Subtotal / DPP', formatRupiah(_baseTotal)),
                  if (_includePpn11)
                    _row('PPN 11% (e-Faktur)', formatRupiah(_ppnAmount)),
                  const Divider(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Total Tagihan',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                        ),
                      ),
                      Text(
                        formatRupiah(_grandTotal),
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 19,
                          color: AppColors.goGreenDeep,
                        ),
                      ),
                    ],
                  ),
                  if (_detectedDpInfo != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      '• $_detectedDpInfo',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.goPurple,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                  if (_detectedSplitInfo != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      '• Split Payment: $_detectedSplitInfo',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.goBlueDark,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(String k, String v) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            k,
            style: const TextStyle(
              fontSize: 13,
              color: AppColors.textSecondary,
            ),
          ),
          Text(
            v,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}
