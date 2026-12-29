# PRD — Laju & Laju Mitra (Travel & Kargo — Kepatuhan Regulasi)

## 1. Ringkasan Produk & Badan Hukum
**Laju** dan **Laju Mitra** diselenggarakan oleh **PT Laju Teknologi Transportasi** sebagai **penyelenggara aplikasi teknologi (fasilitator / penengah)** yang mempertemukan pelanggan dengan mitra penyedia jasa angkutan independen. Monorepo berbasis **Flutter** (Web & Android), **Admin Web**, **Legal Web**, dan **Supabase**:
- **`customer_app` (Laju)**: Aplikasi pelanggan individu & korporat (B2B) untuk memesan keberangkatan yang dibuka oleh Mitra terverifikasi.
- **`driver_app` (Laju Mitra)**: Aplikasi mitra operator/pengemudi untuk mengunggah dokumen izin, membuka keberangkatan mandiri, menerima pesanan, mencatat status pembayaran langsung, dan mengelola Invoice Komisi 15%.
- **`admin_web`**: Dashboard kepatuhan untuk verifikasi dokumen izin mitra, penerbitan & ekspor Invoice Komisi 15%, ekspor data regulator (CSV/JSON), serta moderasi laporan pelanggaran & suspend mitra.
- **`legal_web`**: Pusat dokumen hukum (Perjanjian Kemitraan Tertulis, Syarat & Ketentuan, Kebijakan Privasi UU PDP 27/2022, Penghapusan Akun).

## 2. Empat Pilar Kepatuhan Arsitektur
1. **Non-Escrow / Penghapusan Alur Dana (PBI 20/6/2018 Pasal 4)**:
   - Seluruh menu top-up manual, verifikasi bukti transfer top-up, saldo dompet, tarik dana (withdraw), dan payout **dihapus**.
   - Pembayaran layanan dilakukan **langsung dari pelanggan ke Mitra** (Tunai, QRIS atas nama Mitra, atau transfer ke rekening Mitra). Aplikasi hanya mencatat status pembayaran (`"dibayar"`).
   - Komisi platform **15%** ditagihkan berkala melalui **Invoice Komisi** (`commission_invoices`) ke rekening resmi **PT Laju Teknologi Transportasi** sebagai penghasilan jasa aplikasi, lengkap dengan ekspor CSV/PDF.
2. **Keberangkatan & Kuota Dikendalikan Mitra**:
   - Aplikasi tidak menerapkan threshold kuota, window akumulasi, cut-off sistem, penundaan jadwal karena kuota, atau penetapan harga oleh sistem.
   - Mitra menginput sendiri rute, `berangkat_at`, `kapasitas`, dan harga pada keberangkatan (`trips.mitra_id`, `kapasitas`, `terisi`, `berangkat_at`, `harga_mitra`).
   - Pesanan diterima hingga kuota Mitra penuh, lalu **ditutup otomatis (`status = 'full'`)** dan aplikasi mengirim notifikasi ke Mitra.
3. **Verifikasi Izin Mitra, Pengingat Kedaluwarsa & Akses Regulator**:
   - Model data `partner_documents` menyimpan dokumen **KIR**, **Izin Trayek / Penyelenggaraan**, **STNK**, **SIM**, dan **Asuransi** beserta **tanggal kedaluwarsa (`expires_at`)**.
   - Alur onboarding: Mitra upload dokumen + tanggal kedaluwarsa → Admin verifikasi → **hanya Mitra dengan dokumen valid & belum kedaluwarsa** yang tampil di `customer_app` (ditegakkan di RLS + RPC).
   - Edge Function cron `check-doc-expiry` + RPC `expire_overdue_partner_documents()` menandai dokumen kedaluwarsa otomatis dan mengirim pengingat FCM (≤ 30 hari).
   - Admin Web menyediakan fitur **Ekspor Data Mitra untuk Regulator (CSV/JSON)** (`admin_export_regulator_partners`).
4. **Kunci Peran "Penengah" di Kontrak, Teks Aplikasi & Moderasi**:
   - **Perjanjian Kemitraan Tertulis** wajib disetujui saat onboarding Mitra (`partnership_agreed_at`), menegaskan tanggung jawab keselamatan/kecelakaan/barang ada pada Mitra dan PT hanya fasilitator verifikasi dokumen.
   - **Disclaimer, Syarat & Ketentuan, Kebijakan Pembatalan/Sengketa, dan Kebijakan Privasi (UU PDP No. 27 Tahun 2022)** terpasang di `legal_web` dan in-app.
   - Fitur **Rating & Laporan Pelanggaran (`partner_reports`)** terhubung langsung ke mekanisme **Suspend Mitra** di Admin Web.
   - Administrasi badan hukum **PT** menjadi dasar akun hosting, pajak, PSE Komdigi, dan penerbitan Invoice Komisi.

## 3. Aturan Main Teknis
- **Branching**: `main` (production via PR), `dev` (integrasi aktif), `feat/*` & `fix/*` (branch kerja).
- **Kriteria Siap Rilis**: `flutter analyze` bebas error & `flutter test` lulus di `customer_app` dan `driver_app`, seluruh tabel dilindungi RLS, dan migrasi `supabase/fase7_regulatory_compliance.sql` diterapkan.
