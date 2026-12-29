# PRD — Travel & Kargo (MVP)

## 1. Ringkasan Produk
**Travel & Kargo** adalah platform pemesanan transportasi antarkota dan angkutan barang berbasis **Flutter** (Web & Android) dan **Supabase**, terdiri dari dua aplikasi dalam satu monorepo:
- **`customer_app`**: Aplikasi untuk pelanggan individu & korporat (B2B).
- **`driver_app`**: Aplikasi untuk mitra pengemudi (travel penumpang & angkutan kargo).

## 2. Target Pengguna & Layanan Inti (MVP)
| Pengguna | Kebutuhan Utama |
| :--- | :--- |
| **Pelanggan Individu** | Pesan kursi travel (MPV/Minibus), charter mobil penuh, titip paket (per Kg), atau sewa penuh Pikap/Truk/Tronton dengan jadwal fleksibel. |
| **Pelanggan Korporat (B2B)** | Portal pengiriman rutin, billing/PO, dan cetak label/invoice PDF. |
| **Mitra Pengemudi** | Daftarkan armada + verifikasi STNK/SIM/KTP, terbitkan jadwal rute, kelola pesanan masuk, navigasi titik jemput Google Maps, bukti e-POD, dan kelola dompet deposit komisi. |

## 3. Ruang Lingkup MVP (Fokus Rilis Pertama)
**Masuk MVP (Wajib stabil sebelum rilis publik):**
1. **Autentikasi & Keamanan**: Daftar/masuk dengan validasi email asli, verifikasi email (Confirm Email / OTP), sandi kuat, lupa kata sandi, dan pemisahan role (`customer` vs `driver`).
2. **Alur Order End-to-End**:
   - Mitra mendaftarkan armada (wajib upload foto STNK) dan menerbitkan jadwal (validasi saldo deposit komisi ≥ 10%).
   - Pelanggan mencari jadwal (asal, tujuan, tanggal), menentukan alamat + titik GPS Google Maps, lalu membuat pesanan (`create_booking_and_hold_fee`).
   - Mitra menerima/menolak pesanan, menyesuaikan jadwal kesepakatan (khusus Pikap/Truk), chat realtime + notifikasi, membuka titik jemput di Google Maps, mengisi bukti e-POD, dan menyelesaikan pesanan.
3. **Dompet Komisi & Top-Up**: Saldo tersedia, komisi tertahan (`held_balance`), penalti batal sepihak, dan pengajuan top-up manual (verifikasi admin).
4. **Keamanan Database (Supabase)**: RLS aktif di seluruh tabel, bucket dokumen sensitif (KTP/SIM/STNK/e-POD) aman, dan pemisahan environment **Staging** vs **Production**.

**Di Luar MVP (Ditunda ke Fase Pasca-Rilis / Fase 8):**
- Integrasi payment gateway otomatis (Midtrans/Xendit) & withdraw bank otomatis (MVP memakai pembayaran tunai ke sopir + top-up transfer manual).
- Aplikasi iOS (App Store) & pembelian domain kustom (ditunda sampai uji coba staging matang).
- Ekspansi fitur lanjutan (lelang tender besar, laporan insentif otomatis, integrasi ERP/WMS eksternal).

## 4. Aturan Main Teknis (Fase 0)
- **Monorepo**: `D:\Projects\travel_kargo` (`customer_app/` & `driver_app/`).
- **Branching**:
  - `main` → kode stabil siap rilis (**production**). Tidak boleh commit/push langsung; semua perubahan wajib lewat Pull Request (PR).
  - `dev` → branch integrasi pengembangan aktif.
  - `feat/<nama-fitur>` atau `fix/<nama-bug>` → branch kerja harian yang di-PR ke `dev`.
- **Environment**: Gunakan 2 project Supabase gratis (**Staging** untuk testing, **Production** untuk rilis).

## 5. Kriteria Siap Rilis (Definition of Done MVP)
- `dart analyze` bebas error/warning & `flutter test` lulus di kedua aplikasi.
- Alur lengkap 2 akun (pelanggan + mitra) teruji di perangkat Android nyata dan Web.
- Seluruh tabel Supabase dilindungi RLS dan Confirm Email aktif.
- Build rilis Web (`build/web`) dan Android (`.apk` / `.aab`) berjalan tanpa crash.
