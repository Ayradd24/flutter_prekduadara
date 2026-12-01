import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SettingsService {
  static const String _keyDarkMode = 'is_dark_mode';
  static const String _keyPrinterConnected = 'printer_connected';
  static const String _keyLastKasir = 'last_kasir_name';

  // Menyimpan pengaturan tema aplikasi
  static Future<void> setDarkMode(bool isEnabled) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_keyDarkMode, isEnabled);
    } catch (e) {
      debugPrint('SettingsService setDarkMode error: $e');
    }
  }

  // Membaca pengaturan tema aplikasi
  static Future<bool> getDarkMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_keyDarkMode) ?? false;
    } catch (e) {
      debugPrint('SettingsService getDarkMode error: $e');
      return false;
    }
  }

  // Menyimpan koneksi status printer kasir PrekDuaDara
  static Future<void> setPrinterStatus(bool isConnected) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_keyPrinterConnected, isConnected);
    } catch (e) {
      debugPrint('SettingsService setPrinterStatus error: $e');
    }
  }

  // Membaca status printer kasir
  static Future<bool> getPrinterStatus() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_keyPrinterConnected) ?? false;
    } catch (e) {
      debugPrint('SettingsService getPrinterStatus error: $e');
      return false;
    }
  }

  // Menyimpan kasir terakhir yang bertugas
  static Future<void> setLastKasir(String kasirName) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyLastKasir, kasirName);
    } catch (e) {
      debugPrint('SettingsService setLastKasir error: $e');
    }
  }

  // Membaca kasir terakhir
  static Future<String?> getLastKasir() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_keyLastKasir);
    } catch (e) {
      debugPrint('SettingsService getLastKasir error: $e');
      return null;
    }
  }
}
