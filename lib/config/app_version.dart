// GENERATED FILE - DO NOT EDIT BY HAND.
// Jalankan `dart run tool/version.dart` untuk memperbarui versi aplikasi.

/// Menyimpan informasi versi resmi aplikasi PrekDuaDara.
class AppVersion {
  AppVersion._();

  static const String _defaultVersion = '1.1.16';
  static const int _defaultBuildNumber = 30;

  static const String _envVersion = String.fromEnvironment('APP_VERSION');
  static const int _envBuildNumber = int.fromEnvironment(
    'APP_BUILD_NUMBER',
    defaultValue: _defaultBuildNumber,
  );

  /// Versi semantik aktif (contoh: `1.0.0`).
  static String get version =>
      _envVersion.isNotEmpty ? _envVersion : _defaultVersion;

  /// Nomor build aktif (contoh: `1`).
  static int get buildNumber => _envBuildNumber;

  /// Format lengkap versi dan nomor build (contoh: `1.0.0+1`).
  static String get full => '$version+$buildNumber';

  /// Format label untuk UI (contoh: `v1.0.0 (Build 1)`).
  static String get display => 'v$version (Build $buildNumber)';
}
