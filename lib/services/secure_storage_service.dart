import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class SecureStorageService {
  // Inisialisasi secure storage
  final _storage = const FlutterSecureStorage();

  static const _keyAuthToken = 'user_auth_token';
  static const _keyCurrentKasir = 'current_kasir';
  static const _keyCurrentShift = 'current_shift';
  static const _keyPasskeyVersion = 'current_passkey_version';

  Future<void> _writeSafe(String key, String value) async {
    try {
      await _storage.write(key: key, value: value);
    } catch (e) {
      debugPrint('SecureStorage write error ($key): $e');
      try {
        // Pulihkan jika kunci keystore Android korup pasca-reinstall / update APK
        await _storage.deleteAll();
        await _storage.write(key: key, value: value);
      } catch (retryError) {
        debugPrint('SecureStorage write retry failed ($key): $retryError');
      }
    }
  }

  Future<String?> _readSafe(String key) async {
    try {
      return await _storage.read(key: key);
    } catch (e) {
      debugPrint('SecureStorage read error ($key): $e');
      return null;
    }
  }

  // Menyimpan Token Login dengan aman dan terenkripsi
  Future<void> saveAuthToken(String token) async {
    await _writeSafe(_keyAuthToken, token);
  }

  // Membaca Token Login yang tersimpan
  Future<String?> getAuthToken() async {
    return _readSafe(_keyAuthToken);
  }

  // Menyimpan info sesi kasir aktif
  Future<void> saveSession({
    required String kasir,
    required String shift,
    int? passkeyVersion,
  }) async {
    await _writeSafe(_keyCurrentKasir, kasir);
    await _writeSafe(_keyCurrentShift, shift);
    if (passkeyVersion != null && passkeyVersion > 0) {
      await _writeSafe(_keyPasskeyVersion, passkeyVersion.toString());
    } else {
      try {
        await _storage.delete(key: _keyPasskeyVersion);
      } catch (_) {}
    }
    await _writeSafe(
      _keyAuthToken,
      'token_${kasir.toLowerCase()}_${DateTime.now().millisecondsSinceEpoch}',
    );
  }

  // Membaca versi passkey saat sesi dimulai
  Future<int?> getPasskeyVersion() async {
    final raw = await _readSafe(_keyPasskeyVersion);
    if (raw == null || raw.trim().isEmpty) return null;
    return int.tryParse(raw.trim());
  }

  // Membaca kasir aktif
  Future<String?> getCurrentKasir() async {
    return _readSafe(_keyCurrentKasir);
  }

  // Membaca shift aktif
  Future<String?> getCurrentShift() async {
    return _readSafe(_keyCurrentShift);
  }

  /// Membaca sesi kasir aktif yang tersimpan (token, nama kasir, dan shift).
  /// Mengembalikan null jika kasir belum login atau sudah Tutup Shift.
  Future<({String token, String kasir, String shift})?> getSavedSession() async {
    final token = await getAuthToken();
    final kasir = await getCurrentKasir();
    final shift = await getCurrentShift();

    if (token == null ||
        token.trim().isEmpty ||
        kasir == null ||
        kasir.trim().isEmpty ||
        kasir.trim() == 'Pilih Kasir') {
      return null;
    }

    return (
      token: token.trim(),
      kasir: kasir.trim(),
      shift: (shift != null && shift.trim().isNotEmpty)
          ? shift.trim()
          : 'Shift Pagi',
    );
  }

  // Menghapus Sesi/Token saat kasir menutup shift / logout
  Future<void> deleteAuthToken() async {
    try {
      await _storage.delete(key: _keyAuthToken);
      await _storage.delete(key: _keyCurrentKasir);
      await _storage.delete(key: _keyCurrentShift);
      await _storage.delete(key: _keyPasskeyVersion);
    } catch (e) {
      debugPrint('SecureStorage delete error: $e');
    }
  }
}
