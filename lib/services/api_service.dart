import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'secure_storage_service.dart';

class ApiService {
  static const String _configuredApiUrl = String.fromEnvironment(
    'API_URL',
    defaultValue: 'https://prekduadara.ayradtermux.my.id/api',
  );

  static String _normalizeApiBaseUrl(String rawUrl) {
    final trimmed = rawUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.isEmpty) return '';
    return trimmed.toLowerCase().endsWith('/api') ? trimmed : '$trimmed/api';
  }

  static List<String> _buildStaticCandidates() {
    final configured = _normalizeApiBaseUrl(_configuredApiUrl);
    return <String>{
      if (configured.isNotEmpty) configured,
      'https://prekduadara.ayradtermux.my.id/api',
      'http://127.0.0.1:5000/api',
      'http://192.168.100.53:5000/api',
      'http://10.0.2.2:5000/api',
      'http://localhost:5000/api',
    }.toList();
  }

  // Daftar kandidat endpoint backend statis (urutan prioritas):
  // 1. Server produksi HTTPS (atau override via --dart-define=API_URL=...)
  // 2. 127.0.0.1:5000 (Untuk USB adb reverse HP fisik Android, Windows Desktop, dan Chrome - bebas DNS lookup error)
  // 3. IP Wi-Fi Laptop aktif (untuk koneksi HP nirkabel / tanpa kabel USB)
  // 4. 10.0.2.2:5000 (Untuk Android Emulator)
  // 5. localhost:5000
  static final List<String> _staticCandidates = _buildStaticCandidates();

  static String? _workingBaseUrl;

  /// Resolusikan URL gambar (jika relatif seperti /uploads/products/xxx) ke URL absolut aktif
  static String resolveImageUrl(String? rawUrl, [String? activeBaseUrl]) {
    if (rawUrl == null || rawUrl.trim().isEmpty) return '';
    final url = rawUrl.trim();
    if (url.startsWith('assets/') ||
        url.startsWith('http://') ||
        url.startsWith('https://') ||
        url.startsWith('data:image/')) {
      return url;
    }
    final base = activeBaseUrl ?? baseUrl;
    final origin = base
        .trim()
        .replaceAll(RegExp(r'/+$'), '')
        .replaceAll(RegExp(r'/api/?$', caseSensitive: false), '')
        .replaceAll(RegExp(r'/+$'), '');
    final cleanPath = url.replaceFirst(RegExp(r'^/+'), '');
    return '$origin/$cleanPath';
  }

  /// Cek apakah sebuah kandidat base URL merespons valid pada endpoint publik /products
  static Future<bool> _isBackendReachable(String apiBaseUrl) async {
    final timeout = apiBaseUrl.startsWith('https://')
        ? const Duration(seconds: 3)
        : const Duration(milliseconds: 1200);
    try {
      final res = await http
          .get(Uri.parse('$apiBaseUrl/products'))
          .timeout(timeout);
      if (res.statusCode != 200) return false;
      final decoded = jsonDecode(res.body);
      return decoded is Map && decoded['success'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Dapatkan base URL yang aktif.
  /// Memprioritaskan server online HTTPS, lalu fallback ke IP lokal/Wi-Fi.
  static Future<String> getBaseUrl() async {
    // 1. Cek apakah URL yang di-cache masih aktif
    if (_workingBaseUrl != null) {
      if (await _isBackendReachable(_workingBaseUrl!)) {
        return _workingBaseUrl!;
      }
      debugPrint('⚠️ Cached URL $_workingBaseUrl tidak responsif, mencari ulang...');
      _workingBaseUrl = null;
    }

    // 2. Coba kandidat statis (server produksi HTTPS -> localhost / emulator)
    for (final candidate in _staticCandidates) {
      if (await _isBackendReachable(candidate)) {
        _workingBaseUrl = candidate;
        debugPrint('✅ ApiService terhubung ke: $candidate');
        return candidate;
      }
    }

    // 3. Auto-discovery: scan subnet Wi-Fi untuk menemukan backend
    final discovered = await _discoverBackendOnSubnet();
    if (discovered != null) {
      _workingBaseUrl = discovered;
      debugPrint('✅ ApiService auto-discovered backend: $discovered');
      return discovered;
    }

    debugPrint('❌ Tidak dapat menemukan backend di jaringan manapun');
    return _staticCandidates.first;
  }

  static String get baseUrl => _workingBaseUrl ?? _staticCandidates.first;

  /// Reset cache URL agar discovery dijalankan ulang (panggil saat ganti Wi-Fi)
  static void resetConnection() {
    _workingBaseUrl = null;
    debugPrint('🔄 Koneksi backend di-reset, akan auto-discover saat request berikutnya');
  }

  /// Scan seluruh subnet Wi-Fi untuk menemukan server backend pada port 5000.
  /// Menggunakan TCP port scan paralel (cepat, ~300ms) lalu verifikasi HTTP.
  static Future<String?> _discoverBackendOnSubnet() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      );

      final Set<String> subnets = {};
      for (var iface in interfaces) {
        for (var addr in iface.addresses) {
          final ip = addr.address;
          if (ip.startsWith('127.')) continue; // Skip loopback
          final parts = ip.split('.');
          if (parts.length == 4) {
            subnets.add('${parts[0]}.${parts[1]}.${parts[2]}');
          }
        }
      }

      if (subnets.isEmpty) return null;

      debugPrint('🔍 Scanning ${subnets.length} subnet(s) untuk backend: $subnets');

      for (var subnet in subnets) {
        // Scan port 5000 pada semua 254 host secara paralel
        final futures = <Future<String?>>[];
        for (int i = 1; i <= 254; i++) {
          futures.add(_checkPort('$subnet.$i', 5000));
        }

        final results = await Future.wait(futures);
        final openHosts = results.where((ip) => ip != null).toList();

        debugPrint('🔍 Subnet $subnet.* → ${openHosts.length} host dengan port 5000 terbuka');

        // Verifikasi mana yang benar-benar backend PrekDuaDara
        for (var ip in openHosts) {
          if (ip == null) continue;
          final url = 'http://$ip:5000/api';
          if (await _isBackendReachable(url)) {
            return url;
          }
        }
      }
    } catch (e) {
      debugPrint('⚠️ Subnet discovery error: $e');
    }
    return null;
  }

  /// Cek apakah sebuah IP membuka port tertentu (TCP connect test)
  static Future<String?> _checkPort(String ip, int port) async {
    try {
      final socket = await Socket.connect(
        ip,
        port,
        timeout: const Duration(milliseconds: 400),
      );
      socket.destroy();
      return ip;
    } catch (_) {
      return null;
    }
  }

  /// Kirim transaksi pemesanan baru ke database MariaDB
  static Future<Map<String, dynamic>> kirimPesanan({
    required int total,
    required String paymentMethod,
    String? cashier,
    String orderType = 'dine_in',
    int? subtotal,
    int packagingFee = 0,
    int roundingAmount = 0,
    String? notes,
    int? cashReceived,
    int? changeAmount,
    required List<Map<String, dynamic>> items,
  }) async {
    final activeBase = await getBaseUrl();

    String lastError = 'Koneksi ke backend gagal';

    final isQris = paymentMethod.toUpperCase().contains('QRIS');
    final String normalizedOrderType =
        orderType.toLowerCase().trim() == 'takeaway' ? 'takeaway' : 'dine_in';
    final int effectivePackagingFee =
        normalizedOrderType == 'takeaway' && packagingFee > 0 ? packagingFee : 0;
    final int effectiveRoundingAmount = isQris ? 0 : roundingAmount;
    final int effectiveSubtotal = subtotal ??
        (total - effectivePackagingFee - effectiveRoundingAmount).clamp(0, total);
    final String? cleanNotes =
        (notes != null && notes.trim().isNotEmpty) ? notes.trim() : null;

    final int effectiveCashReceived = isQris ? total : (cashReceived ?? total);
    final int effectiveChangeAmount = isQris
        ? 0
        : (changeAmount ??
            (effectiveCashReceived > total ? effectiveCashReceived - total : 0));

    try {
      final url = Uri.parse('$activeBase/transactions');
      final Map<String, dynamic> bodyMap = {
        'order_type': normalizedOrderType,
        'subtotal': effectiveSubtotal,
        'packaging_fee': effectivePackagingFee,
        'rounding_amount': effectiveRoundingAmount,
        'total_amount': total,
        'total': total,
        'paymentMethod': paymentMethod,
        'cashier': cashier ?? 'Kasir Prek Dua Dara',
        'cash_received': effectiveCashReceived,
        'amount_paid': effectiveCashReceived,
        'change_amount': effectiveChangeAmount,
        'notes': cleanNotes,
        'items': items,
      };
      if (cashReceived != null) {
        bodyMap['cashReceived'] = cashReceived;
      }
      if (changeAmount != null) {
        bodyMap['changeAmount'] = changeAmount;
      }
      final payload = jsonEncode(bodyMap);

      final response = await http
          .post(
            url,
            headers: {'Content-Type': 'application/json'},
            body: payload,
          )
          .timeout(const Duration(seconds: 5));

      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(response.body);
        debugPrint('✅ Berhasil kirim pesanan via $activeBase');
        return {
          'success': true,
          'message': data['message'] ?? 'Transaksi berhasil disimpan ke MariaDB',
          'data': data['data'],
          'activeUrl': activeBase,
        };
      } else {
        lastError = 'HTTP ${response.statusCode}: ${response.body}';
      }
    } catch (e) {
      lastError = '$e';
      debugPrint('Gagal kirim pesanan via $activeBase: $e');
      // Reset agar discovery ulang di request berikutnya
      _workingBaseUrl = null;
    }

    return {
      'success': false,
      'message': 'Gagal menyimpan transaksi: $lastError',
    };
  }

  /// Ambil seluruh riwayat transaksi dari backend MariaDB
  static Future<List<dynamic>> ambilRiwayatTransaksi() async {
    final activeBase = await getBaseUrl();

    try {
      final url = Uri.parse('$activeBase/transactions');
      final response = await http.get(url).timeout(const Duration(seconds: 4));

      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        if (json['success'] == true && json['data'] is List) {
          debugPrint('✅ Ambil transaksi sukses dari $activeBase: ${(json['data'] as List).length} item');
          return json['data'];
        }
      }
    } catch (e) {
      debugPrint('Gagal ambil riwayat dari $activeBase: $e');
      _workingBaseUrl = null;
    }

    return [];
  }

  /// Ambil daftar produk resmi dari endpoint publik backend MariaDB (/api/products).
  /// Mengembalikan null jika koneksi/server gagal, atau List (bisa kosong) jika server merespons sukses.
  static Future<List<Map<String, dynamic>>?> fetchProductsResult() async {
    final activeBase = await getBaseUrl();

    try {
      final url = Uri.parse('$activeBase/products');
      final response = await http.get(url).timeout(const Duration(seconds: 4));

      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        if (json['success'] == true && json['data'] is List) {
          debugPrint('✅ Ambil produk sukses dari $activeBase: ${(json['data'] as List).length} menu');
          return List<Map<String, dynamic>>.from(json['data']);
        }
      }
    } catch (e) {
      debugPrint('Gagal ambil daftar produk dari $activeBase: $e');
    }

    return null;
  }

  /// Ambil seluruh daftar produk resmi dari endpoint publik backend MariaDB (/api/products)
  static Future<List<Map<String, dynamic>>> ambilDaftarProduk() async {
    return await fetchProductsResult() ?? [];
  }

  /// Ambil ringkasan omset shift dari database MariaDB (secara default hanya hari ini)
  static Future<OmsetSummary> ambilOmsetSummary({
    bool todayOnly = true,
    String? shift,
    String? cashier,
  }) async {
    final list = await ambilRiwayatTransaksi();
    return OmsetSummary.fromTransactions(
      list,
      todayOnly: todayOnly,
      shift: shift,
      cashier: cashier,
    );
  }

  /// Ambil daftar staf kasir dari database MariaDB
  static Future<List<KasirModel>> ambilDaftarKasir() async {
    final activeBase = await getBaseUrl();

    try {
      final url = Uri.parse('$activeBase/cashiers');
      final response = await http.get(url).timeout(const Duration(seconds: 4));

      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        if (json['success'] == true && json['data'] is List) {
          final list = (json['data'] as List)
              .map((item) => KasirModel.fromJson(item as Map<String, dynamic>))
              .toList();
          return list;
        }
      }
    } catch (e) {
      debugPrint('Gagal ambil daftar kasir: $e');
      _workingBaseUrl = null;
    }

    return [];
  }

  /// Perbarui nama kasir di database MariaDB (sinkron dengan web)
  static Future<Map<String, dynamic>> updateNamaKasir({
    required String idOrCode,
    required String newName,
    String? shift,
  }) async {
    final activeBase = await getBaseUrl();

    try {
      final encodedId = Uri.encodeComponent(idOrCode);
      final url = Uri.parse('$activeBase/cashiers/$encodedId');
      final Map<String, dynamic> bodyData = {'name': newName.trim()};
      if (shift != null) bodyData['shift'] = shift;
      final payload = jsonEncode(bodyData);

      final response = await http
          .put(
            url,
            headers: {'Content-Type': 'application/json'},
            body: payload,
          )
          .timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        return {
          'success': true,
          'message': json['message'] ?? 'Nama kasir berhasil diperbarui',
          'data': json['data'],
        };
      } else {
        return {
          'success': false,
          'message': 'HTTP ${response.statusCode}: ${response.body}',
        };
      }
    } catch (e) {
      debugPrint('Gagal update nama kasir: $e');
      _workingBaseUrl = null;
      return {
        'success': false,
        'message': 'Gagal memperbarui nama kasir: $e',
      };
    }
  }

  /// Tambah staf kasir baru ke database MariaDB
  static Future<Map<String, dynamic>> tambahKasir({
    required String name,
    required String shift,
  }) async {
    final activeBase = await getBaseUrl();

    try {
      final url = Uri.parse('$activeBase/cashiers');
      final payload = jsonEncode({
        'name': name.trim(),
        'shift': shift,
      });

      final response = await http
          .post(
            url,
            headers: {'Content-Type': 'application/json'},
            body: payload,
          )
          .timeout(const Duration(seconds: 5));

      if (response.statusCode == 200 || response.statusCode == 201) {
        final json = jsonDecode(response.body);
        return {
          'success': true,
          'message': json['message'] ?? 'Kasir baru berhasil didaftarkan',
          'data': json['data'],
        };
      } else {
        return {
          'success': false,
          'message': 'HTTP ${response.statusCode}: ${response.body}',
        };
      }
    } catch (e) {
      debugPrint('Gagal tambah kasir: $e');
      _workingBaseUrl = null;
      return {
        'success': false,
        'message': 'Gagal menambahkan kasir: $e',
      };
    }
  }

  /// Verifikasi passkey kasir & tandai sedang aktif melayani (login shift) di backend MariaDB
  static Future<Map<String, dynamic>> loginKasir(
    String cashierNameOrId, {
    String? cashierId,
    required String passkey,
  }) async {
    for (int attempt = 0; attempt < 2; attempt++) {
      final activeBase = await getBaseUrl();
      try {
        final url = Uri.parse('$activeBase/cashiers/login');
        final response = await http
            .post(
              url,
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'cashier': cashierNameOrId,
                if (cashierId != null && cashierId.isNotEmpty) 'id': cashierId,
                'passkey': passkey,
              }),
            )
            .timeout(const Duration(seconds: 6));

        Map<String, dynamic>? decoded;
        try {
          final parsed = jsonDecode(response.body);
          if (parsed is Map<String, dynamic>) {
            decoded = parsed;
          }
        } catch (_) {}

        if (response.statusCode == 200 &&
            (decoded == null || decoded['success'] != false)) {
          debugPrint('✅ Kasir $cashierNameOrId berhasil login aktif di backend MariaDB ($activeBase)');
          return {
            'success': true,
            'message':
                decoded?['message']?.toString() ?? 'Login kasir berhasil.',
            'data': decoded?['data'],
          };
        }

        debugPrint('⚠️ loginKasir HTTP ${response.statusCode}: ${response.body}');
        if (response.statusCode >= 400 &&
            response.statusCode < 500 &&
            decoded != null) {
          return {
            'success': false,
            'message': decoded['message']?.toString() ??
                'Passkey tidak sesuai atau akun kasir tidak aktif.',
          };
        }
      } catch (e) {
        debugPrint('⚠️ Gagal login kasir (attempt ${attempt + 1}) via $activeBase: $e');
      }
      _workingBaseUrl = null;
    }
    return {
      'success': false,
      'message':
          'Tidak dapat terhubung ke server untuk memverifikasi passkey.',
    };
  }

  /// Tandai kasir selesai shift / standby di backend MariaDB
  static Future<bool> logoutKasir([String? cashierNameOrId]) async {
    for (int attempt = 0; attempt < 2; attempt++) {
      final activeBase = await getBaseUrl();
      try {
        final url = Uri.parse('$activeBase/cashiers/logout');
        final bodyData = cashierNameOrId != null
            ? {'cashier': cashierNameOrId}
            : <String, dynamic>{};
        final response = await http
            .post(
              url,
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode(bodyData),
            )
            .timeout(const Duration(seconds: 5));
        if (response.statusCode == 200) {
          debugPrint('✅ Logout kasir berhasil di backend MariaDB ($activeBase)');
          return true;
        }
        debugPrint('⚠️ logoutKasir HTTP ${response.statusCode}: ${response.body}');
      } catch (e) {
        debugPrint('⚠️ Gagal logout kasir (attempt ${attempt + 1}) via $activeBase: $e');
      }
      _workingBaseUrl = null;
    }
    return false;
  }

  /// Evaluasi validitas status aktif & versi passkey untuk satu entri kasir
  static bool isMatchedKasirSessionValid(
    KasirModel kasir, {
    int? expectedPasskeyVersion,
  }) {
    if (!kasir.isActive || kasir.statusLive != 'Aktif Melayani') {
      return false;
    }
    if (expectedPasskeyVersion != null &&
        kasir.passkeyVersion != expectedPasskeyVersion) {
      return false;
    }
    return true;
  }

  /// Cek apakah kasir tertentu masih berstatus 'Aktif Melayani' dan versi passkey cocok di database
  static Future<bool> isKasirActive(
    String? cashierNameOrId, {
    int? expectedPasskeyVersion,
  }) async {
    if (cashierNameOrId == null || cashierNameOrId.trim().isEmpty) return true;
    try {
      final list = await ambilDaftarKasir();
      if (list.isEmpty) return true; // Fail-safe saat offline/reconnect

      final clean = cashierNameOrId
          .replaceAll(RegExp(r'\s*\(.*?\)'), '')
          .trim()
          .toLowerCase();

      KasirModel? matched;
      for (final c in list) {
        if (c.name.toLowerCase() == clean ||
            c.shortName.toLowerCase() == clean ||
            c.id.toLowerCase() == clean) {
          matched = c;
          break;
        }
      }

      // Jika kasir ini ditemukan di database, cek status aktif & versi passkey-nya;
      // jika daftar kasir dari server berhasil dimuat tapi kasir tidak ada lagi, anggap nonaktif.
      if (matched != null) {
        return isMatchedKasirSessionValid(
          matched,
          expectedPasskeyVersion: expectedPasskeyVersion,
        );
      }
      return false;
    } catch (_) {}
    return true;
  }

  static StoreSettingsConfig? _cachedStoreSettings;
  static OperationalSettingsStatus? _cachedOperationalStatus;

  /// Reset cache pengaturan toko & operasional (berguna untuk testing)
  static void clearOperationalStatusCache() {
    _cachedOperationalStatus = null;
    _cachedStoreSettings = null;
  }

  /// Ambil konfigurasi toko (tarif biaya bungkus, aturan pembulatan, info struk) dari /api/settings.
  /// Menggunakan nilai default (Rp 2.000/porsi & kelipatan Rp 500 terdekat) jika offline/belum tersedia.
  static Future<StoreSettingsConfig> ambilPengaturanToko({
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh && _cachedStoreSettings != null) {
      return _cachedStoreSettings!;
    }

    final activeBase = await getBaseUrl();
    try {
      final url = Uri.parse('$activeBase/settings');
      final response = await http.get(url).timeout(const Duration(seconds: 4));

      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        if (json is Map && json['success'] == true && json['data'] is Map) {
          final dataMap = Map<String, dynamic>.from(json['data'] as Map);
          final parsed = StoreSettingsConfig.fromJson(dataMap);
          _cachedStoreSettings = parsed;
          _cachedOperationalStatus = OperationalSettingsStatus.fromJson(
            dataMap,
            fetchedAt: DateTime.now(),
          );
          debugPrint(
            '✅ Ambil pengaturan toko sukses: bungkus=Rp ${parsed.packagingFeePerPortion}, pembulatan=${parsed.aturanPembulatan} (step=${parsed.roundingStep})',
          );
          return parsed;
        }
      }
    } catch (e) {
      debugPrint('⚠️ Gagal ambil pengaturan toko (pakai default): $e');
    }

    return _cachedStoreSettings ?? const StoreSettingsConfig();
  }

  /// Ambil status jam operasional & Auto-Close Kasir dari /api/settings/operational
  /// dengan fallback otomatis ke /api/settings serta evaluasi jam lokal WIB saat offline.
  static Future<OperationalSettingsStatus> ambilStatusOperasional({
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh && _cachedOperationalStatus != null) {
      return _cachedOperationalStatus!;
    }

    final activeBase = await getBaseUrl();
    final now = DateTime.now();

    // 1. Prioritaskan endpoint khusus /api/settings/operational
    try {
      final url = Uri.parse('$activeBase/settings/operational');
      final response = await http.get(url).timeout(const Duration(seconds: 4));
      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        if (json is Map && json['success'] == true && json['data'] is Map) {
          final parsed = OperationalSettingsStatus.fromJson(
            Map<String, dynamic>.from(json['data'] as Map),
            fetchedAt: now,
          );
          _cachedOperationalStatus = parsed;
          debugPrint(
            '✅ Status operasional (/settings/operational): autoClose=${parsed.autoCloseCashier}, locked=${parsed.isCashierLocked}, jam=${parsed.openTime}-${parsed.closeTime}',
          );
          return parsed;
        }
      }
    } catch (e) {
      debugPrint('⚠️ Endpoint /settings/operational gagal, coba /settings: $e');
    }

    // 2. Fallback ke /api/settings (kompatibel dengan server lama maupun baru)
    try {
      final url = Uri.parse('$activeBase/settings');
      final response = await http.get(url).timeout(const Duration(seconds: 4));
      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        if (json is Map && json['success'] == true && json['data'] is Map) {
          final dataMap = Map<String, dynamic>.from(json['data'] as Map);
          _cachedStoreSettings = StoreSettingsConfig.fromJson(dataMap);
          final parsed = OperationalSettingsStatus.fromJson(
            dataMap,
            fetchedAt: now,
          );
          _cachedOperationalStatus = parsed;
          debugPrint(
            '✅ Status operasional (/settings): autoClose=${parsed.autoCloseCashier}, locked=${parsed.isCashierLocked}, jam=${parsed.openTime}-${parsed.closeTime}',
          );
          return parsed;
        }
      }
    } catch (e) {
      debugPrint('⚠️ Gagal ambil status operasional dari /settings: $e');
    }

    // 3. Fallback offline: gunakan konfigurasi terakhir (dievaluasi ulang secara lokal terhadap jam WIB)
    return _cachedOperationalStatus ?? const OperationalSettingsStatus();
  }

  /// Helper header HTTP standar dengan Authorization Bearer token sesi aktif (opsional)
  static Future<Map<String, String>> _buildAuthHeaders() async {
    final headers = <String, String>{
      'Content-Type': 'application/json',
    };
    try {
      final token = await SecureStorageService().getAuthToken();
      if (token != null && token.trim().isNotEmpty) {
        headers['Authorization'] = 'Bearer ${token.trim()}';
      }
    } catch (_) {}
    return headers;
  }

  /// Ambil daftar pengeluaran laci & total pengeluaran dari GET /api/drawer-expenses?period=today
  static Future<DrawerExpenseListResult> ambilPengeluaranLaci({
    String period = 'today',
  }) async {
    final activeBase = await getBaseUrl();
    final headers = await _buildAuthHeaders();

    try {
      final url = Uri.parse('$activeBase/drawer-expenses?period=$period');
      final response =
          await http.get(url, headers: headers).timeout(const Duration(seconds: 5));

      Map<String, dynamic>? decoded;
      try {
        final parsed = jsonDecode(response.body);
        if (parsed is Map<String, dynamic>) decoded = parsed;
      } catch (_) {}

      if (response.statusCode == 200 && decoded != null && decoded['success'] == true) {
        final rawList = decoded['data'] is List ? decoded['data'] as List : const [];
        final items = rawList
            .whereType<Map>()
            .map((m) => DrawerExpenseItem.fromJson(Map<String, dynamic>.from(m)))
            .toList();

        final rawTotal = decoded['total_amount'] ?? decoded['totalAmount'];
        int totalAmount;
        if (rawTotal is num) {
          totalAmount = rawTotal.round();
        } else {
          final parsedNum = num.tryParse(rawTotal?.toString() ?? '');
          totalAmount = parsedNum != null
              ? parsedNum.round()
              : items.fold<int>(0, (sum, e) => sum + e.amount);
        }

        return DrawerExpenseListResult(
          success: true,
          items: items,
          totalAmount: totalAmount,
          message: decoded['message']?.toString(),
        );
      }

      final errMsg = decoded?['message']?.toString() ??
          'Gagal memuat catatan kas (HTTP ${response.statusCode})';
      return DrawerExpenseListResult(
        success: false,
        items: const [],
        totalAmount: 0,
        message: errMsg,
      );
    } catch (e) {
      debugPrint('⚠️ Gagal ambil pengeluaran laci via $activeBase: $e');
      _workingBaseUrl = null;
      return DrawerExpenseListResult(
        success: false,
        items: const [],
        totalAmount: 0,
        message: 'Gagal terhubung ke server. Periksa koneksi internet Anda.',
      );
    }
  }

  /// Catat pengeluaran laci baru via POST /api/drawer-expenses
  static Future<Map<String, dynamic>> simpanPengeluaranLaci({
    required String description,
    required int amount,
    String? cashierName,
  }) async {
    final activeBase = await getBaseUrl();
    final headers = await _buildAuthHeaders();

    try {
      final url = Uri.parse('$activeBase/drawer-expenses');
      final body = <String, dynamic>{
        'description': description.trim(),
        'amount': amount,
        if (cashierName != null && cashierName.trim().isNotEmpty)
          'cashier_name': cashierName.trim(),
      };

      final response = await http
          .post(url, headers: headers, body: jsonEncode(body))
          .timeout(const Duration(seconds: 6));

      Map<String, dynamic>? decoded;
      try {
        final parsed = jsonDecode(response.body);
        if (parsed is Map<String, dynamic>) decoded = parsed;
      } catch (_) {}

      if ((response.statusCode == 200 || response.statusCode == 201) &&
          decoded != null &&
          decoded['success'] == true) {
        final item = decoded['data'] is Map
            ? DrawerExpenseItem.fromJson(
                Map<String, dynamic>.from(decoded['data'] as Map),
              )
            : null;
        return {
          'success': true,
          'message': decoded['message']?.toString() ??
              'Pengeluaran laci berhasil dicatat',
          'item': item,
        };
      }

      return {
        'success': false,
        'message': decoded?['message']?.toString() ??
            'Gagal menyimpan catatan kas (HTTP ${response.statusCode})',
      };
    } catch (e) {
      debugPrint('⚠️ Gagal simpan pengeluaran laci via $activeBase: $e');
      _workingBaseUrl = null;
      return {
        'success': false,
        'message': 'Koneksi ke server gagal. Catatan belum tersimpan.',
      };
    }
  }

  /// Hapus catatan pengeluaran laci via DELETE /api/drawer-expenses/:id
  static Future<Map<String, dynamic>> hapusPengeluaranLaci(int id) async {
    final activeBase = await getBaseUrl();
    final headers = await _buildAuthHeaders();

    try {
      final url = Uri.parse('$activeBase/drawer-expenses/$id');
      final response = await http
          .delete(url, headers: headers)
          .timeout(const Duration(seconds: 6));

      Map<String, dynamic>? decoded;
      try {
        final parsed = jsonDecode(response.body);
        if (parsed is Map<String, dynamic>) decoded = parsed;
      } catch (_) {}

      if (response.statusCode == 200 &&
          (decoded == null || decoded['success'] != false)) {
        return {
          'success': true,
          'message': decoded?['message']?.toString() ??
              'Catatan pengeluaran laci berhasil dihapus',
        };
      }

      return {
        'success': false,
        'message': decoded?['message']?.toString() ??
            'Gagal menghapus catatan kas (HTTP ${response.statusCode})',
      };
    } catch (e) {
      debugPrint('⚠️ Gagal hapus pengeluaran laci #$id via $activeBase: $e');
      _workingBaseUrl = null;
      return {
        'success': false,
        'message': 'Koneksi ke server gagal. Catatan belum terhapus.',
      };
    }
  }

  /// Cek koneksi ke server backend
  static Future<bool> cekKoneksi() async {
    final activeBase = await getBaseUrl();
    return _isBackendReachable(activeBase);
  }
}

/// Model satu catatan pengeluaran laci (/api/drawer-expenses)
class DrawerExpenseItem {
  final int id;
  final String description;
  final int amount;
  final String? cashierName;
  final DateTime? createdAt;
  final String? createdAtWib;

  const DrawerExpenseItem({
    required this.id,
    required this.description,
    required this.amount,
    this.cashierName,
    this.createdAt,
    this.createdAtWib,
  });

  factory DrawerExpenseItem.fromJson(Map<String, dynamic> json) {
    final rawId = json['id'];
    final parsedId = rawId is int ? rawId : int.tryParse(rawId?.toString() ?? '') ?? 0;

    final rawAmount = json['amount'] ?? json['nominal'];
    int parsedAmount = 0;
    if (rawAmount is num) {
      parsedAmount = rawAmount.round();
    } else if (rawAmount != null) {
      parsedAmount = num.tryParse(rawAmount.toString())?.round() ?? 0;
    }

    final rawCashier =
        (json['cashier_name'] ?? json['cashierName'] ?? json['cashier'])
            ?.toString()
            .trim();
    final rawCreatedAt = json['created_at'] ?? json['createdAt'];
    final parsedCreatedAt = rawCreatedAt != null
        ? DateTime.tryParse(rawCreatedAt.toString())
        : null;
    final rawCreatedAtWib =
        (json['created_at_wib'] ?? json['createdAtWib'])?.toString().trim();

    return DrawerExpenseItem(
      id: parsedId,
      description: (json['description'] ?? json['keterangan'] ?? '').toString().trim(),
      amount: parsedAmount,
      cashierName: (rawCashier != null && rawCashier.isNotEmpty) ? rawCashier : null,
      createdAt: parsedCreatedAt,
      createdAtWib:
          (rawCreatedAtWib != null && rawCreatedAtWib.isNotEmpty) ? rawCreatedAtWib : null,
    );
  }

  /// Format jam input WIB ringkas (contoh: `15:30 WIB`)
  String get formattedTimeWib {
    if (createdAtWib != null && createdAtWib!.isNotEmpty) {
      final match = RegExp(r'(\d{2}:\d{2})(?::\d{2})?\s*WIB').firstMatch(createdAtWib!);
      if (match != null) {
        return '${match.group(1)} WIB';
      }
      return createdAtWib!;
    }
    if (createdAt != null) {
      final wib = createdAt!.toUtc().add(const Duration(hours: 7));
      final hh = wib.hour.toString().padLeft(2, '0');
      final mm = wib.minute.toString().padLeft(2, '0');
      return '$hh:$mm WIB';
    }
    return '-';
  }
}

/// Hasil pengambilan daftar pengeluaran laci dari backend
class DrawerExpenseListResult {
  final bool success;
  final List<DrawerExpenseItem> items;
  final int totalAmount;
  final String? message;

  const DrawerExpenseListResult({
    required this.success,
    required this.items,
    required this.totalAmount,
    this.message,
  });
}

/// Model status Jam Operasional & Auto-Close Kasir dari /api/settings/operational atau /api/settings
class OperationalSettingsStatus {
  static const List<int> defaultActiveDays = [1, 2, 3, 4, 5, 6, 7];

  static const Map<String, int> _dayNameToIso = {
    '1': 1, 'sen': 1, 'senin': 1, 'mon': 1, 'monday': 1,
    '2': 2, 'sel': 2, 'selasa': 2, 'tue': 2, 'tuesday': 2,
    '3': 3, 'rab': 3, 'rabu': 3, 'wed': 3, 'wednesday': 3,
    '4': 4, 'kam': 4, 'kamis': 4, 'thu': 4, 'thursday': 4,
    '5': 5, 'jum': 5, 'jumat': 5, "jum'at": 5, 'fri': 5, 'friday': 5,
    '6': 6, 'sab': 6, 'sabtu': 6, 'sat': 6, 'saturday': 6,
    '7': 7, '0': 7, 'min': 7, 'mgg': 7, 'minggu': 7, 'ahad': 7, 'sun': 7, 'sunday': 7,
  };

  static const Map<int, String> _isoToDayName = {
    1: 'Senin',
    2: 'Selasa',
    3: 'Rabu',
    4: 'Kamis',
    5: 'Jumat',
    6: 'Sabtu',
    7: 'Minggu',
  };

  final bool autoCloseCashier;
  final bool? serverIsCashierLocked;
  final bool? serverIsWithinHours;
  final String openTime;
  final String closeTime;
  final String weekdayOpenTime;
  final String weekdayCloseTime;
  final String weekendOpenTime;
  final String weekendCloseTime;
  final List<int> activeDays;
  final String? lockMessage;
  final String? serverTimeWib;
  final DateTime? fetchedAt;

  const OperationalSettingsStatus({
    this.autoCloseCashier = false,
    this.serverIsCashierLocked,
    this.serverIsWithinHours,
    this.openTime = '09:30',
    this.closeTime = '22:00',
    this.weekdayOpenTime = '09:30',
    this.weekdayCloseTime = '22:00',
    this.weekendOpenTime = '09:00',
    this.weekendCloseTime = '23:00',
    this.activeDays = defaultActiveDays,
    this.lockMessage,
    this.serverTimeWib,
    this.fetchedAt,
  });

  static String normalizeTimeHHMM(dynamic rawValue, {String fallback = '09:30'}) {
    if (rawValue == null) return fallback;
    final match = RegExp(r'(\d{1,2})[:.](\d{2})').firstMatch(rawValue.toString().trim());
    if (match == null) return fallback;
    final h = int.tryParse(match.group(1)!);
    final m = int.tryParse(match.group(2)!);
    if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) {
      return fallback;
    }
    return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
  }

  static int _timeHHMMToMinutes(String hhmm) {
    final parts = hhmm.split(':');
    if (parts.length != 2) return 0;
    final h = int.tryParse(parts[0]) ?? 0;
    final m = int.tryParse(parts[1]) ?? 0;
    return h * 60 + m;
  }

  static bool? _parseOptionalBool(dynamic val) {
    if (val == null) return null;
    if (val is bool) return val;
    if (val is num) return val != 0;
    final str = val.toString().trim().toLowerCase();
    if (str == 'true' || str == '1' || str == 'yes') return true;
    if (str == 'false' || str == '0' || str == 'no') return false;
    return null;
  }

  static List<int> parseActiveDays(
    dynamic raw, {
    List<int> fallback = defaultActiveDays,
  }) {
    if (raw == null) return List<int>.from(fallback);

    final tokens = <dynamic>[];
    if (raw is List) {
      tokens.addAll(raw);
    } else if (raw is Map) {
      raw.forEach((key, val) {
        if (_parseOptionalBool(val) == true) {
          tokens.add(key);
        }
      });
    } else if (raw is String) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) return <int>[];
      if (trimmed.startsWith('[') || trimmed.startsWith('{')) {
        try {
          return parseActiveDays(jsonDecode(trimmed), fallback: fallback);
        } catch (_) {}
      }
      tokens.addAll(
        trimmed.split(RegExp(r'[\s,;]+')).where((t) => t.trim().isNotEmpty),
      );
    } else {
      return List<int>.from(fallback);
    }

    final parsed = <int>{};
    for (final token in tokens) {
      final iso = _dayNameToIso[token.toString().trim().toLowerCase()];
      if (iso != null) parsed.add(iso);
    }
    final list = parsed.toList()..sort();
    return list;
  }

  factory OperationalSettingsStatus.fromJson(
    Map<String, dynamic> json, {
    DateTime? fetchedAt,
  }) {
    final Map<String, dynamic> source = json['operational'] is Map
        ? Map<String, dynamic>.from(json['operational'] as Map)
        : json;

    final autoClose = _parseOptionalBool(
          source['auto_close_cashier'] ??
              source['auto_close_kasir'] ??
              source['autoCloseKasir'] ??
              source['autoCloseCashier'] ??
              json['auto_close_cashier'] ??
              json['autoCloseKasir'],
        ) ??
        false;

    final serverLocked = _parseOptionalBool(
      source['is_cashier_locked'] ??
          source['isCashierLocked'] ??
          json['is_cashier_locked'] ??
          json['isCashierLocked'],
    );

    final serverWithin = _parseOptionalBool(
      source['is_within_hours'] ??
          source['isWithinHours'] ??
          json['is_within_hours'] ??
          json['isWithinHours'],
    );

    final weekdayOpen = normalizeTimeHHMM(
      source['weekday_open_time'] ??
          source['jam_buka_weekday'] ??
          json['jamBukaWeekday'] ??
          source['open_time'] ??
          json['open_time'],
      fallback: '09:30',
    );
    final weekdayClose = normalizeTimeHHMM(
      source['weekday_close_time'] ??
          source['jam_tutup_weekday'] ??
          json['jamTutupWeekday'] ??
          source['close_time'] ??
          json['close_time'],
      fallback: '22:00',
    );
    final weekendOpen = normalizeTimeHHMM(
      source['weekend_open_time'] ??
          source['jam_buka_weekend'] ??
          json['jamBukaWeekend'] ??
          source['open_time'] ??
          json['open_time'],
      fallback: weekdayOpen,
    );
    final weekendClose = normalizeTimeHHMM(
      source['weekend_close_time'] ??
          source['jam_tutup_weekend'] ??
          json['jamTutupWeekend'] ??
          source['close_time'] ??
          json['close_time'],
      fallback: weekdayClose,
    );

    final nowWib = (fetchedAt ?? DateTime.now()).toUtc().add(const Duration(hours: 7));
    final isWeekendNow =
        nowWib.weekday == DateTime.saturday || nowWib.weekday == DateTime.sunday;

    final openTime = normalizeTimeHHMM(
      source['open_time'] ?? json['open_time'],
      fallback: isWeekendNow ? weekendOpen : weekdayOpen,
    );
    final closeTime = normalizeTimeHHMM(
      source['close_time'] ?? json['close_time'],
      fallback: isWeekendNow ? weekendClose : weekdayClose,
    );

    final rawActiveDays = source['active_days'] ??
        source['activeDays'] ??
        json['active_days'] ??
        json['activeDays'];
    final activeDays = parseActiveDays(rawActiveDays);

    final rawLockMsg =
        (source['lock_message'] ?? source['lockMessage'] ?? json['lock_message'])
            ?.toString()
            .trim();
    final rawServerTime =
        (source['server_time_wib'] ?? source['server_time'])?.toString().trim();

    return OperationalSettingsStatus(
      autoCloseCashier: autoClose,
      serverIsCashierLocked: serverLocked,
      serverIsWithinHours: serverWithin,
      openTime: openTime,
      closeTime: closeTime,
      weekdayOpenTime: weekdayOpen,
      weekdayCloseTime: weekdayClose,
      weekendOpenTime: weekendOpen,
      weekendCloseTime: weekendClose,
      activeDays: activeDays,
      lockMessage: (rawLockMsg != null && rawLockMsg.isNotEmpty) ? rawLockMsg : null,
      serverTimeWib:
          (rawServerTime != null && rawServerTime.isNotEmpty) ? rawServerTime : null,
      fetchedAt: fetchedAt,
    );
  }

  /// Konversi DateTime lokal/UTC ke komponen waktu WIB (UTC+7 / Asia/Jakarta)
  static DateTime toWib(DateTime dt) => dt.toUtc().add(const Duration(hours: 7));

  String openTimeForWeekday(int isoWeekday) {
    final isWeekend =
        isoWeekday == DateTime.saturday || isoWeekday == DateTime.sunday;
    return isWeekend ? weekendOpenTime : weekdayOpenTime;
  }

  String closeTimeForWeekday(int isoWeekday) {
    final isWeekend =
        isoWeekday == DateTime.saturday || isoWeekday == DateTime.sunday;
    return isWeekend ? weekendCloseTime : weekdayCloseTime;
  }

  /// Evaluasi lokal apakah waktu [now] (dalam WIB) berada di dalam jam operasional aktif
  bool isWithinOperatingHoursAt(DateTime now) {
    final wib = toWib(now);
    if (!activeDays.contains(wib.weekday)) {
      return false;
    }

    final todayOpen = openTimeForWeekday(wib.weekday);
    final todayClose = closeTimeForWeekday(wib.weekday);

    final openMinutes = _timeHHMMToMinutes(todayOpen);
    final closeMinutes = _timeHHMMToMinutes(todayClose);
    final nowMinutes = wib.hour * 60 + wib.minute;

    if (closeMinutes > openMinutes) {
      return nowMinutes >= openMinutes && nowMinutes < closeMinutes;
    } else if (closeMinutes < openMinutes) {
      // Jadwal lewat tengah malam (contoh 18:00 - 02:00)
      return nowMinutes >= openMinutes || nowMinutes < closeMinutes;
    }
    return false;
  }

  /// Evaluasi status kunci kasir:
  /// - Jika [autoCloseCashier] nonaktif -> selalu terbuka (false).
  /// - Jika status `is_cashier_locked` dari server baru saja diambil (< 55 detik) -> ikuti server.
  /// - Jika offline / respons lama / server belum menyediakan `is_cashier_locked` -> evaluasi ulang jam lokal WIB.
  bool isCashierLockedAt({DateTime? now, bool preferServer = true}) {
    if (!autoCloseCashier) return false;

    final referenceNow = now ?? DateTime.now();
    if (preferServer && serverIsCashierLocked != null) {
      if (fetchedAt == null ||
          referenceNow.difference(fetchedAt!).abs() < const Duration(seconds: 55)) {
        return serverIsCashierLocked!;
      }
    }

    return !isWithinOperatingHoursAt(referenceNow);
  }

  bool get isCashierLocked => isCashierLockedAt();

  /// Teks jadwal operasional hari ini dalam WIB (misal: `09:30 – 22:00 WIB`)
  String scheduleRangeText({DateTime? now}) {
    final wib = toWib(now ?? DateTime.now());
    final todayOpen = openTimeForWeekday(wib.weekday);
    final todayClose = closeTimeForWeekday(wib.weekday);
    return '$todayOpen – $todayClose WIB';
  }

  /// Teks informasi jam buka kembali berikutnya (misal: `Buka pukul 09:30 WIB`)
  String reopenInfoText({DateTime? now}) {
    final wib = toWib(now ?? DateTime.now());
    final todayOpen = openTimeForWeekday(wib.weekday);
    final openMinutes = _timeHHMMToMinutes(todayOpen);
    final nowMinutes = wib.hour * 60 + wib.minute;

    if (activeDays.contains(wib.weekday) && nowMinutes < openMinutes) {
      return 'Buka pukul $todayOpen WIB';
    }

    for (int offset = 1; offset <= 7; offset++) {
      final nextDay = ((wib.weekday - 1 + offset) % 7) + 1;
      if (activeDays.contains(nextDay)) {
        final nextOpen = openTimeForWeekday(nextDay);
        if (offset == 1) {
          return 'Buka pukul $nextOpen WIB';
        }
        final dayName = _isoToDayName[nextDay] ?? 'besok';
        return 'Buka $dayName pukul $nextOpen WIB';
      }
    }

    return 'Buka pukul $openTime WIB';
  }
}

/// Model konfigurasi toko dari endpoint /api/settings (dengan fallback default offline)
class StoreSettingsConfig {
  final String namaWarung;
  final String slogan;
  final String alamat;
  final int packagingFeePerPortion;
  final String aturanPembulatan;
  final int roundingStep;
  final String roundingMode; // 'nearest' | 'up' | 'down' | 'none'
  final String pesanFooter;
  final bool channelTunai;
  final bool channelQris;

  const StoreSettingsConfig({
    this.namaWarung = 'PREK DUA DARA',
    this.slogan = 'Spesial Ayam Geprek & Geprek Bakar',
    this.alamat = '',
    this.packagingFeePerPortion = 2000,
    this.aturanPembulatan = 'Kelipatan Rp 500 terdekat',
    this.roundingStep = 500,
    this.roundingMode = 'nearest',
    this.pesanFooter = '',
    this.channelTunai = true,
    this.channelQris = true,
  });

  bool isPaymentMethodEnabled(String method) {
    final upper = method.trim().toUpperCase();
    if (upper.contains('QRIS')) return channelQris;
    if (upper.contains('TUNAI') || upper.contains('CASH')) {
      return channelTunai;
    }
    return true;
  }

  String get preferredPaymentMethod => channelTunai ? 'Tunai' : 'QRIS';

  factory StoreSettingsConfig.fromJson(Map<String, dynamic> json) {
    final rawBiaya =
        (json['biayaKemasan'] ?? json['biaya_kemasan'] ?? '2000').toString();
    final cleanedBiaya = rawBiaya.replaceAll(RegExp(r'[^0-9]'), '');
    final parsedBiaya = int.tryParse(cleanedBiaya) ?? 2000;

    final rawAturan =
        (json['aturanPembulatan'] ??
                json['aturan_pembulatan'] ??
                'Kelipatan Rp 500 terdekat')
            .toString()
            .trim();
    final lowerAturan = rawAturan.toLowerCase();

    int parsedStep = 500;
    String parsedMode = 'nearest';
    if (lowerAturan.contains('tanpa') ||
        lowerAturan.contains('tidak') ||
        lowerAturan.contains('nonaktif') ||
        lowerAturan.contains('none') ||
        lowerAturan == '0') {
      parsedStep = 0;
      parsedMode = 'none';
    } else {
      final numMatch = RegExp(r'(\d[\d.]*)').firstMatch(rawAturan);
      if (numMatch != null) {
        final digits = numMatch.group(1)!.replaceAll('.', '');
        final val = int.tryParse(digits);
        if (val != null && val > 0) {
          parsedStep = val;
        }
      }
      if (lowerAturan.contains('atas') || lowerAturan.contains('up')) {
        parsedMode = 'up';
      } else if (lowerAturan.contains('bawah') || lowerAturan.contains('down')) {
        parsedMode = 'down';
      } else {
        parsedMode = 'nearest';
      }
    }

    final rawNama = (json['namaWarung'] ?? json['nama_warung'] ?? '').toString().trim();

    bool parsedTunai = OperationalSettingsStatus._parseOptionalBool(
          json['channelTunai'] ?? json['channel_tunai'],
        ) ??
        true;
    final bool parsedQris = OperationalSettingsStatus._parseOptionalBool(
          json['channelQris'] ?? json['channel_qris'],
        ) ??
        true;
    if (!parsedTunai && !parsedQris) {
      parsedTunai = true; // Minimal 1 channel aktif sebagai pengaman
    }

    return StoreSettingsConfig(
      namaWarung: rawNama.isNotEmpty ? rawNama : 'PREK DUA DARA',
      slogan: (json['slogan'] ?? 'Spesial Ayam Geprek & Geprek Bakar').toString().trim(),
      alamat: (json['alamat'] ?? '').toString().trim(),
      packagingFeePerPortion: parsedBiaya >= 0 ? parsedBiaya : 2000,
      aturanPembulatan:
          rawAturan.isNotEmpty ? rawAturan : 'Kelipatan Rp 500 terdekat',
      roundingStep: parsedStep,
      roundingMode: parsedMode,
      pesanFooter: (json['pesanFooter'] ?? json['pesan_footer'] ?? '').toString().trim(),
      channelTunai: parsedTunai,
      channelQris: parsedQris,
    );
  }

  /// Hitung selisih pembulatan untuk pembayaran tunai berdasarkan aturan toko.
  /// Mengembalikan 0 jika non-tunai (QRIS) atau aturan pembulatan nonaktif.
  int calculateCashRounding(int baseAmount, {required bool isCash}) {
    if (!isCash || baseAmount <= 0 || roundingStep <= 0 || roundingMode == 'none') {
      return 0;
    }

    int rounded;
    switch (roundingMode) {
      case 'up':
        rounded = ((baseAmount + roundingStep - 1) ~/ roundingStep) * roundingStep;
        break;
      case 'down':
        rounded = (baseAmount ~/ roundingStep) * roundingStep;
        break;
      case 'nearest':
      default:
        rounded = ((baseAmount / roundingStep).round()) * roundingStep;
        break;
    }

    return rounded - baseAmount;
  }
}

/// Model rekapitulasi omset sinkron dengan web / MariaDB
class OmsetSummary {
  final int totalOmset;
  final int totalCount;
  final int tunaiOmset;
  final int tunaiCount;
  final int qrisOmset;
  final int qrisCount;

  const OmsetSummary({
    this.totalOmset = 0,
    this.totalCount = 0,
    this.tunaiOmset = 0,
    this.tunaiCount = 0,
    this.qrisOmset = 0,
    this.qrisCount = 0,
  });

  /// Helper untuk mengecek apakah transaksi terjadi pada hari ini
  static bool isToday(dynamic rawCreated) {
    if (rawCreated == null) return false;
    final dt = DateTime.tryParse(rawCreated.toString())?.toLocal();
    if (dt == null) return false;
    final now = DateTime.now();
    return dt.year == now.year && dt.month == now.month && dt.day == now.day;
  }

  /// Helper untuk memeriksa apakah nama kasir bersifat generik / tidak spesifik
  static bool _isGenericCashier(String? name) {
    if (name == null) return true;
    final clean = name.toLowerCase().trim();
    return clean.isEmpty ||
        clean == '-' ||
        clean == 'kasir' ||
        clean == 'pilih kasir' ||
        clean == 'kasir prek dua dara' ||
        clean == 'kasir prekduadara';
  }

  /// Helper untuk mencocokkan apakah transaksi dilayani oleh kasir tertentu
  static bool isCashierMatch(String? txCashier, String? targetCashier) {
    if (_isGenericCashier(txCashier) || _isGenericCashier(targetCashier)) {
      return false;
    }
    final tx = txCashier!.toLowerCase().replaceAll(RegExp(r'\s*\(.*?\)'), '').trim();
    final target = targetCashier!.toLowerCase().replaceAll(RegExp(r'\s*\(.*?\)'), '').trim();
    if (tx.isEmpty || target.isEmpty) return false;

    if (tx == target) return true;

    // Cek kecocokan nama depan (misal "Rian" dengan "Rian Pratama")
    final txParts = tx.split(RegExp(r'\s+'));
    final targetParts = target.split(RegExp(r'\s+'));
    if (txParts.isNotEmpty && targetParts.isNotEmpty && txParts.first == targetParts.first) {
      if (txParts.length > 1 && targetParts.length > 1) {
        return tx == target;
      }
      return true;
    }

    return false;
  }

  /// Helper untuk mendeteksi apakah transaksi jelas-jelas milik kasir staf lain (dinamis untuk semua kasir)
  static bool isDifferentCashier(String? txCashier, String? currentCashier) {
    if (_isGenericCashier(txCashier) || _isGenericCashier(currentCashier)) {
      return false;
    }
    return !isCashierMatch(txCashier, currentCashier);
  }

  /// Helper untuk mendeteksi nama shift dari keterangan shift atau jam transaksi
  static String getShiftName(dynamic rawCreated, {String? timeStr, String? cashier}) {
    // 1. Jika string kasir menyertakan nama shift secara eksplisit (mis. "Nama (Shift Pagi)")
    if (cashier != null && cashier.trim().isNotEmpty) {
      final c = cashier.toLowerCase();
      if (c.contains('shift pagi')) return 'Shift Pagi';
      if (c.contains('shift siang')) return 'Shift Siang';
      if (c.contains('shift malam')) return 'Shift Malam';
    }

    // 2. Deteksi berdasarkan jam transaksi
    int? hour;
    if (rawCreated != null) {
      final dt = DateTime.tryParse(rawCreated.toString())?.toLocal();
      if (dt != null) hour = dt.hour;
    }
    if (hour == null && timeStr != null && timeStr.contains(':')) {
      final parts = timeStr.split(':');
      hour = int.tryParse(parts[0].trim());
    }

    if (hour != null) {
      if (hour >= 8 && hour < 12) return 'Shift Pagi';
      if (hour >= 12 && hour < 17) return 'Shift Siang';
      return 'Shift Malam';
    }

    return 'Shift Pagi';
  }

  /// Helper untuk mencocokkan shift
  static bool isShiftMatch(String shiftA, String shiftB) {
    final a = shiftA.toLowerCase();
    final b = shiftB.toLowerCase();
    if (a.contains('pagi') && b.contains('pagi')) return true;
    if (a.contains('siang') && b.contains('siang')) return true;
    if (a.contains('malam') && b.contains('malam')) return true;
    return false;
  }

  /// Hitung omset dari list transaksi. Secara default [todayOnly = true] hanya menghitung transaksi hari ini.
  factory OmsetSummary.fromTransactions(
    List<dynamic> list, {
    bool todayOnly = true,
    String? shift,
    String? cashier,
  }) {
    int total = 0;
    int count = 0;
    int tunai = 0;
    int tunaiC = 0;
    int qris = 0;
    int qrisC = 0;

    for (var tx in list) {
      if (tx is Map) {
        // Jika todayOnly aktif, lewati transaksi yang tanggalnya bukan hari ini
        if (todayOnly) {
          final isTxToday = isToday(tx['created_at']);
          if (!isTxToday) continue;
        }

        // Cek kepemilikan kasir / shift
        final txCashier = tx['cashier']?.toString();
        final hasCashier = cashier != null && cashier.isNotEmpty && cashier != 'Pilih Kasir';
        final hasShift = shift != null && shift.isNotEmpty && shift != '-';

        if (hasCashier) {
          if (isCashierMatch(txCashier, cashier)) {
            // Cocok langsung dengan kasir aktif!
          } else if (isDifferentCashier(txCashier, cashier)) {
            // Jelas milik kasir staf lain (misal Rian vs Budi), lewati!
            continue;
          } else if (hasShift) {
            // Kasir generic/tidak dikenal, cocokkan berdasarkan shift
            final txShift = getShiftName(
              tx['created_at'],
              timeStr: tx['time']?.toString(),
              cashier: txCashier,
            );
            if (!isShiftMatch(txShift, shift)) continue;
          }
        } else if (hasShift) {
          final txShift = getShiftName(
            tx['created_at'],
            timeStr: tx['time']?.toString(),
            cashier: txCashier,
          );
          if (!isShiftMatch(txShift, shift)) continue;
        }

        final amount = int.tryParse(tx['total']?.toString() ?? '0') ?? 0;
        final rawMethod = (tx['paymentMethod'] ?? '').toString().toUpperCase();

        total += amount;
        count++;

        if (rawMethod.contains('QRIS')) {
          qris += amount;
          qrisC++;
        } else {
          tunai += amount;
          tunaiC++;
        }
      }
    }

    return OmsetSummary(
      totalOmset: total,
      totalCount: count,
      tunaiOmset: tunai,
      tunaiCount: tunaiC,
      qrisOmset: qris,
      qrisCount: qrisC,
    );
  }
}

/// Model kasir sinkron dengan tabel MariaDB `kasir` & Web Dashboard
class KasirModel {
  final String id; // e.g. '#KSR-001'
  final int? dbId;
  final String name;
  final String roleTitle;
  final String shift;
  final String statusLive;
  final bool isActive;
  final int passkeyVersion;

  KasirModel({
    required this.id,
    this.dbId,
    required this.name,
    this.roleTitle = 'Kasir',
    required this.shift,
    this.statusLive = 'Standby / Rehat',
    this.isActive = true,
    this.passkeyVersion = 1,
  });

  factory KasirModel.fromJson(Map<String, dynamic> json) {
    final rawPv = json['passkeyVersion'] ?? json['passkey_version'];
    final parsedPv = rawPv is int ? rawPv : int.tryParse(rawPv?.toString() ?? '');
    return KasirModel(
      id: json['id']?.toString() ?? '',
      dbId: json['dbId'] is int
          ? json['dbId']
          : int.tryParse(json['dbId']?.toString() ?? ''),
      name: json['name']?.toString() ?? 'Kasir',
      roleTitle: json['roleTitle']?.toString() ?? 'Kasir',
      shift: json['shift']?.toString() ?? 'Shift Pagi (08:00 - 12:00)',
      statusLive: json['statusLive']?.toString() ?? 'Standby / Rehat',
      isActive: json['isActive'] == true ||
          json['isActive'] == 1 ||
          json['isActive'] == '1',
      passkeyVersion: (parsedPv != null && parsedPv > 0) ? parsedPv : 1,
    );
  }

  /// Nama bersih tanpa tanda kurung
  String get shortName => name.replaceAll(RegExp(r'\s*\(.*?\)'), '').trim();

  /// Nama shift ringkas (Shift Pagi / Shift Siang / Shift Malam / Shift Kustom)
  String get shiftName {
    final s = shift.toLowerCase();
    if (s.contains('siang')) return 'Shift Siang';
    if (s.contains('malam')) return 'Shift Malam';
    if (s.contains('kustom')) return 'Shift Kustom';
    return 'Shift Pagi';
  }

  /// Jam operasional shift
  String get shiftHours {
    final match = RegExp(r'(\d{1,2}[:.]\d{2}\s*[-–]\s*\d{1,2}[:.]\d{2})').firstMatch(shift);
    if (match != null) {
      return '${match.group(1)} WIB';
    }
    final s = shift.toLowerCase();
    if (s.contains('siang')) return '12:00 – 17:00 WIB';
    if (s.contains('malam')) return '17:00 – 22:00 WIB';
    return '08:00 – 12:00 WIB';
  }

  /// Cek apakah jam [now] masuk dalam rentang jam kerja shift kasir ini (termasuk jam kustom & lintas tengah malam)
  bool isWorkingAt(DateTime now) {
    final s = shift.toLowerCase();
    if (s.contains('off') || s.contains('libur')) return false;

    final match = RegExp(
      r'(\d{1,2})[:.](\d{2})\s*[-–]\s*(\d{1,2})[:.](\d{2})',
    ).firstMatch(shift);

    final nowMinutes = now.hour * 60 + now.minute;

    if (match != null) {
      final startH = int.parse(match.group(1)!);
      final startM = int.parse(match.group(2)!);
      final endH = int.parse(match.group(3)!);
      final endM = int.parse(match.group(4)!);

      final startTotal = startH * 60 + startM;
      final endTotal = endH * 60 + endM;

      if (startTotal <= endTotal) {
        return nowMinutes >= startTotal && nowMinutes < endTotal;
      } else {
        // Shift lintas tengah malam (misal 22:00 - 02:00)
        return nowMinutes >= startTotal || nowMinutes < endTotal;
      }
    }

    if (s.contains('pagi')) return now.hour >= 8 && now.hour < 12;
    if (s.contains('siang')) return now.hour >= 12 && now.hour < 17;
    if (s.contains('malam')) return now.hour >= 17 && now.hour < 22;
    return false;
  }
}
