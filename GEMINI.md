# Aturan Workspace PrekDuaDara Flutter

## Aturan Wajib Update Versi Sebelum Push / Build `main`

1. **Dilarang push, merge, atau menyiapkan build production ke branch `main` tanpa menaikkan versi aplikasi terlebih dahulu.**
2. Sumber kebenaran versi berada di `version.json` (`version` dan `build_number`). Jangan mengedit `lib/config/app_version.dart` atau baris `version:` di `pubspec.yaml` secara manual tanpa menyinkronkan ketiganya.
3. Sebelum melakukan commit/merge/push yang menargetkan branch `main`:
   - Naikkan versi dengan menjalankan salah satu perintah berikut di folder `prekduadara/`:
     - `dart run tool/version.dart patch` (bugfix / rilis kecil)
     - `dart run tool/version.dart minor` (fitur baru)
     - `dart run tool/version.dart major` (perubahan besar)
     - `dart run tool/version.dart build` (hanya naikkan `build_number` / `versionCode`)
   - Pastikan `version.json`, `pubspec.yaml`, dan `lib/config/app_version.dart` ikut ter-commit dan lulus pengecekan:
     - `dart run tool/version.dart check --base-ref origin/main`
4. Perubahan versi otomatis tampil di `AppDrawer` (`lib/widget/app_drawer.dart`) dan `SplashScreen` (`lib/pages/SplashScreen.dart`) serta dipakai oleh workflow CI/CD `.github/workflows/production.yml`.
