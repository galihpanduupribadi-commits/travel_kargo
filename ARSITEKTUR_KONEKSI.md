# Peta Arsitektur & Koneksi Layanan — Ekosistem Laju (Fase 7)

Dokumen ini merangkum seluruh layanan, URL produksi, database, autentikasi, hosting, dan kepatuhan regulasi yang dipakai oleh ekosistem **Laju** (`customer_app`, `driver_app`, `admin_web`, dan `legal_web`).

---

## 1. Ringkasan Koneksi Utama (Siapa Terhubung ke Mana)

| Kebutuhan | Layanan / Platform | Identitas / URL Aktif | Biaya |
| :--- | :--- | :--- | :--- |
| **Database Utama (PostgreSQL + RLS + pg_cron)** | **Supabase** | Project: `travel-kargo-db` (`vjvvobgqzktuuvqubtvs`)<br>`https://vjvvobgqzktuuvqubtvs.supabase.co` | Gratis (Free Tier) |
| **Autentikasi (Email, Google, Facebook, Phone OTP)** | **Supabase Auth** | Terhubung ke OAuth Google & Meta + Android Deep Links | Gratis |
| **Storage File Privat (STNK, KIR, Izin Trayek, SIM, Asuransi, e-POD)** | **Supabase Storage** | Bucket private `stnk_documents` & `order_proofs` (akses via Signed URL) | Gratis |
| **Realtime Chat & Update Status Order** | **Supabase Realtime** | Tabel `order_messages`, `orders`, `order_proofs` | Gratis |
| **Logika Backend & Cron Reminder** | **Supabase Edge Functions** | `calculate-price`, `check-doc-expiry`, `send-push` | Gratis |
| **Login dengan Google (Gmail)** | **Google Cloud Console** | Project: `laju-519206` → Redirect ke Supabase Auth callback | Gratis |
| **Login dengan Facebook** | **Meta for Developers** | App Meta → Redirect ke `https://vjvvobgqzktuuvqubtvs.supabase.co/auth/v1/callback` | Gratis |
| **Hosting Dashboard Admin Web** | **Vercel** (`Pandu's team`) | `https://laju-admin.vercel.app`<br>*(Invoice Komisi 15%, Verifikasi Izin, Laporan Pelanggaran, Ekspor Regulator)* | Gratis (Hobby) |
| **Hosting Halaman Legal** | **Vercel** (`Pandu's team`) | `https://laju-legal.vercel.app`<br>(`/privacy.html`, `/terms.html`, `/delete-account.html`, `/partnership-agreement.html`) | Gratis (Hobby) |
| **Penyimpanan Kode Sumber (Git Monorepo)** | **GitHub** | `https://github.com/galihpanduupribadi-commits/travel_kargo`<br>Branch: `main` (prod) & `dev` (pengembangan aktif) | Gratis |
| **Push Notification (Aplikasi Ditutup)** | **Firebase Cloud Messaging (FCM)** | Tabel `user_device_tokens` + Edge Function `send-push` *(siap aktif setelah pasang `google-services.json` & secret Firebase)* | Gratis (Spark Plan) |
| **Error & Crash Monitoring** | **Sentry** | SDK `sentry_flutter` di kedua app *(aktif saat build pakai `--dart-define=SENTRY_DSN=...`)* | Gratis (Developer Plan) |
| **Peta & Navigasi Jemput-Antar** | **OpenStreetMap (`flutter_map`) + Google Maps Intent** | Peta in-app via OSM; navigasi belokan ke Google Maps via URL `https://maps.google.com/?q=...` | Gratis |
| **Model Pembayaran & Kepatuhan (PBI 20/6/2018)** | **Non-Escrow (Bayar Langsung ke Mitra + Invoice Komisi 15%)** | Tidak ada dompet/saldo/top-up; tagihan komisi 15% dicatat di `commission_invoices` & dikelola lewat Laju Admin Web | Gratis |
| **Signing Rilis Android (Play Store)** | **Local Upload Keystore (`.jks`)** | `D:\Projects\travel_kargo\keystore\laju-upload-keystore.jks` *(ter-gitignore, wajib backup pribadi)* | Gratis |

---

## 2. Diagram Alur Koneksi

```text
┌─────────────────────────┐       ┌─────────────────────────┐
│    Laju (Customer)      │       │   Laju Mitra (Driver)   │
│  com.travelkargo.       │       │  com.travelkargo.       │
│  customer_app           │       │  driver_app             │
└───────────┬─────────────┘       └───────────┬─────────────┘
            │                                 │
            ├──────────┬──────────────────────┤
            ▼          ▼                      ▼
   [Google / Meta] [Sentry]         [Firebase FCM]
    OAuth Login    Error Log     Push Notif (HP mati)
            │                                 ▲
            ▼                                 │
┌─────────────────────────────────────────────┴─────────────┐
│                   SUPABASE BACKEND                        │
│         https://vjvvobgqzktuuvqubtvs.supabase.co          │
│                                                           │
│  • Auth (Email, OAuth, Deep Link)                         │
│  • PostgreSQL + RLS + pg_cron (users, trips, orders,      │
│    commission_invoices, partner_permits, partner_reports, │
│    order_messages, order_proofs, order_ratings,           │
│    admin_users, user_device_tokens)                       │
│  • Private Storage (stnk_documents, order_proofs)         │
│  • Edge Functions (calculate-price, check-doc-expiry,     │
│    send-push)                                             │
└─────────────────────────────▲─────────────────────────────┘
                              │ HTTPS (Supabase JS SDK)
┌─────────────────────────────┴─────────────────────────────┐
│                    VERCEL (HOSTING WEB)                   │
│                                                           │
│  • Admin Web:  https://laju-admin.vercel.app              │
│  • Legal Web:  https://laju-legal.vercel.app              │
│    (/privacy.html, /terms.html, /delete-account.html,     │
│     /partnership-agreement.html)                          │
└───────────────────────────────────────────────────────────┘
```

---

## 3. File Rilis Android (`.aab`) & Backup Keystore
- **Keystore rilis:** `D:\Projects\travel_kargo\keystore\laju-upload-keystore.jks` *(otomatis diabaikan Git — WAJIB backup ke Google Drive pribadi / flashdisk)*.
- **Hasil build App Bundle siap upload ke Google Play Console:**
  - Customer (`Laju`): `customer_app/build/app/outputs/bundle/release/app-release.aab`
  - Driver (`Laju Mitra`): `driver_app/build/app/outputs/bundle/release/app-release.aab`
