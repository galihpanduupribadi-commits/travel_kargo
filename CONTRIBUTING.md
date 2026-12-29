# Aturan Main Branch & Pull Request

1. **`main` (Production)**:
   - Selalu dalam kondisi stabil dan siap deploy.
   - **Dilarang push langsung ke `main`**. Semua perubahan ke `main` harus melalui Pull Request dari `dev` setelah lolos `dart analyze`, `flutter test`, dan pengujian di staging.

2. **`dev` (Development / Staging)**:
   - Branch utama untuk menggabungkan fitur & perbaikan harian.
   - Setiap tugas baru dibuat dari `dev`:
     ```bash
     git checkout dev
     git checkout -b feat/nama-fitur
     ```
   - Setelah selesai, buka Pull Request ke `dev`.

3. **Kebersihan Commit & Rahasia**:
   - Jangan pernah commit file `.env`, keystore (`*.jks`), `key.properties`, atau API secret key.
   - Pastikan `dart analyze` dan `flutter test` lulus sebelum membuka PR.
