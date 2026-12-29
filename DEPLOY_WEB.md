# Panduan Deploy Web Gratis — Laju, Laju Mitra, Admin & Legal

Seluruh aset web Laju adalah situs statis (*static site*), sehingga bisa di-deploy **100% GRATIS** dengan HTTPS otomatis di **Cloudflare Pages** (bandwidth unlimited) atau **Vercel**.

## Folder yang Siap Deploy
| Aplikasi | Folder Deploy | Build Command (jika perlu build ulang) |
| :--- | :--- | :--- |
| **Laju Legal** (Privasi, Syarat & Hapus Akun) | `legal_web` | *(Tidak perlu build — langsung deploy)* |
| **Laju Admin Dashboard** | `admin_web` | *(Tidak perlu build — langsung deploy)* |
| **Laju Web** (Customer + Portal B2B) | `customer_app/build/web` | `cd customer_app && flutter build web --release` |
| **Laju Mitra Web** | `driver_app/build/web` | `cd driver_app && flutter build web --release` |

---

## Opsi A — Deploy Instan via CLI (`npx vercel` — 30 detik, Gratis)
Jalankan di PowerShell (login sekali dengan akun GitHub Anda):

```powershell
# 1. Deploy Laju Legal (Privacy Policy, Terms, Account Deletion)
cd D:\Projects\travel_kargo\legal_web
npx vercel --prod

# 2. Deploy Laju Admin Web
cd D:\Projects\travel_kargo\admin_web
npx vercel --prod

# 3. Deploy Laju Customer Web (pastikan build/web terbaru sudah dibuat)
cd D:\Projects\travel_kargo\customer_app\build\web
npx vercel --prod

# 4. Deploy Laju Mitra Web
cd D:\Projects\travel_kargo\driver_app\build\web
npx vercel --prod
```

---

## Opsi B — Deploy Otomatis dari GitHub via Cloudflare Pages (Gratis & Unlimited)
1. Buka https://dash.cloudflare.com → **Workers & Pages → Create → Pages → Connect to Git**.
2. Pilih repository **`galihpanduupribadi-commits/travel_kargo`** (branch `dev` untuk staging, `main` untuk production).
3. Buat project terpisah untuk:
   - **`laju-legal`**: Build command kosong, Build output directory = `legal_web`
   - **`laju-admin`**: Build command kosong, Build output directory = `admin_web`
   *(Hasil: `https://laju-legal.pages.dev` & `https://laju-admin.pages.dev` — otomatis update setiap kali Anda `git push`!)*

---

## Setelah Mendapat URL HTTPS Publik
1. **Supabase → Authentication → URL Configuration → Redirect URLs**:
   Tambahkan URL web Laju & Laju Mitra (mis. `https://laju-web.vercel.app/**`).
2. **Meta for Developers (Facebook Login → App settings → Basic)**:
   - **Privacy Policy URL**: `https://<domain-legal>/privacy.html`
   - **Terms of Service URL**: `https://<domain-legal>/terms.html`
   - **User data deletion URL**: `https://<domain-legal>/delete-account.html`
   *(Setelah diisi, Anda bisa switch Facebook App dari Development ke **Live**!)*
3. **Google Play Console (Data Safety & Store Listing)**:
   - **Privacy Policy URL**: `https://<domain-legal>/privacy.html`
   - **Account deletion URL**: `https://<domain-legal>/delete-account.html`
