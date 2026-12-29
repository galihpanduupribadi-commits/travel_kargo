# Peta Arsitektur & Koneksi Layanan — Ekosistem Laju

Dokumen ini merangkum seluruh layanan, URL, database, autentikasi, hosting, dan alur koneksi yang dipakai oleh ekosistem **Laju** (Customer App, Laju Mitra App, Admin Web, dan Legal Web).

---

## 1. Ringkasan Koneksi Utama (Siapa Terhubung ke Mana)

| Kebutuhan | Layanan / Platform | Identitas / URL Aktif | Biaya |
| :--- | :--- | :--- | :--- |
| **Database Utama (PostgreSQL)** | **Supabase** | Project: `travel-kargo-db` (`vjvvobgqzktuuvqubtvs`)<br>`https://vjvvobgqzktuuvqubtvs.supabase.co` | Gratis (Free Tier) |
| **Autentikasi (Email, Google, Facebook, Phone OTP)** | **Supabase Auth** | Terhubung ke OAuth Google & Meta | Gratis |
| **Storage File Privat (STNK, Foto e-POD)** | **Supabase Storage** | Bucket private `stnk_documents` & `order_proofs` (akses via Signed URL) | Gratis |
| **Realtime Chat & Update Status Order** | **Supabase Realtime** | Tabel `order_messages`, `orders`, `order_proofs` | Gratis |
| **Logika Backend Sensitif (Hitung Harga, Tarik Saldo, Kirim Push)** | **Supabase Edge Functions** | `calculate-price`, `process-withdrawal`, `send-push` | Gratis |
| **Login dengan Google (Gmail)** | **Google Cloud Console** | Project: `laju-519206` → Redirect ke Supabase Auth callback | Gratis |
| **Login dengan Facebook** | **Meta for Developers** | App Meta → Redirect ke `https://vjvvobgqzktuuvqubtvs.supabase.co/auth/v1/callback` | Gratis |
| **Hosting Dashboard Admin Web** | **Cloudflare Workers (Static Assets)** | `https://muddy-river-c322.galihpanduupribadi.workers.dev/`<br>Akun: `galihpanduupribadi@gmail.com` | Gratis |
| **Hosting Halaman Legal (Privacy, Terms, Hapus Akun)** | **Cloudflare Workers (Static Assets)** | `https://nameless-tree-954d.galihpanduupribadi.workers.dev/`<br>(`/privacy`, `/terms`, `/delete-account`) | Gratis |
| **Penyimpanan Kode Sumber (Git Monorepo)** | **GitHub** | `https://github.com/galihpanduupribadi-commits/travel_kargo`<br>Branch: `main` (prod) & `dev` (pengembangan aktif) | Gratis |
| **Push Notification (Aplikasi Ditutup)** | **Firebase Cloud Messaging (FCM)** | Tabel token di Supabase `user_device_tokens` + Edge Function `send-push` *(siap aktif begitu `google-services.json` & secret Firebase dipasang)* | Gratis (Spark Plan) |
| **Error & Crash Monitoring** | **Sentry** | SDK `sentry_flutter` di kedua app *(siap aktif begitu `--dart-define=SENTRY_DSN=...` diisi)* | Gratis (Developer Plan) |
| **Peta & Navigasi Jemput-Antar** | **OpenStreetMap (`flutter_map`) + Google Maps Intent** | Tampil peta in-app via OSM; buka navigasi belokan ke Google Maps via URL `https://maps.google.com/?q=...` | Gratis |
| **Pembayaran** | **Tunai & Top-Up Manual (Admin Approve)** | Diverifikasi di Laju Admin Web → nanti bisa ditingkatkan ke **Midtrans / Xendit** | Gratis |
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
│  • PostgreSQL + RLS (users, trips, orders, wallets,       │
│    order_messages, order_proofs, order_ratings,           │
│    admin_users, user_device_tokens)                       │
│  • Private Storage (stnk_documents, order_proofs)         │
│  • Edge Functions (calculate-price, process-withdrawal,   │
│    send-push)                                             │
└─────────────────────────────▲─────────────────────────────┘
                              │ HTTPS (Supabase JS SDK)
┌─────────────────────────────┴─────────────────────────────┐
│               CLOUDFLARE WORKERS (HOSTING)                │
│                                                           │
│  • Admin Web:                                             │
│    https://muddy-river-c322.galihpanduupribadi.workers.dev│
│  • Legal Web (Privacy, Terms, Hapus Akun):                │
│    https://nameless-tree-954d.galihpanduupribadi.workers.dev
└───────────────────────────────────────────────────────────┘
```

---

## 3. Cara Mengaktifkan FCM & Sentry (Langkah Gratis 5 Menit)

### A. Mengaktifkan Push Notification (Firebase FCM — Gratis)
Kode Flutter, tabel `user_device_tokens`, dan Edge Function `send-push` **sudah terpasang**. Untuk menyalakannya:
1. Jalankan SQL [`supabase/fase6_fcm_push.sql`](supabase/fase6_fcm_push.sql) di **Supabase SQL Editor**.
2. Buka https://console.firebase.google.com → buat project gratis **`laju-app`** → tambahkan 2 Android App:
   - Package 1: `com.travelkargo.customer_app` → download `google-services.json` → taruh di `customer_app/android/app/google-services.json`
   - Package 2: `com.travelkargo.driver_app` → download `google-services.json` → taruh di `driver_app/android/app/google-services.json`
3. Di Firebase Console → **Project Settings → Service Accounts** → klik **Generate new private key** (dapat file JSON).
4. Set secret & deploy Edge Function `send-push` ke Supabase:
   ```powershell
   npx supabase secrets set FIREBASE_SERVICE_ACCOUNT_JSON='<isi-json-service-account>'
   npx supabase functions deploy send-push
   ```
5. Rebuild APK/AAB — Gradle otomatis mendeteksi `google-services.json` dan mengaktifkan FCM!

### B. Mengaktifkan Error Monitoring (Sentry — Gratis)
Kode `sentry_flutter` **sudah terpasang** di kedua app. Untuk menyalakannya:
1. Daftar gratis di https://sentry.io → buat project platform **Flutter** → salin **DSN** (`https://...@o....ingest.sentry.io/...`).
2. Saat build APK/AAB, cukup tambahkan `--dart-define`:
   ```powershell
   flutter build appbundle --release --no-pub --dart-define=SENTRY_DSN=https://DSN_ANDA
   ```

### C. File Rilis Android (`.aab`) & Backup Keystore
- Keystore tersimpan lokal di `D:\Projects\travel_kargo\keystore\laju-upload-keystore.jks` (otomatis diabaikan Git agar aman).
- **WAJIB:** Salin folder `D:\Projects\travel_kargo\keystore\` ke Google Drive pribadi / flashdisk. Jika file ini hilang setelah aplikasi terbit di Play Store, Anda tidak bisa meng-update aplikasi tersebut.
- Lokasi hasil build App Bundle siap upload ke Google Play Console:
  - Customer (`Laju`): `customer_app/build/app/outputs/bundle/release/app-release.aab`
  - Driver (`Laju Mitra`): `driver_app/build/app/outputs/bundle/release/app-release.aab`
