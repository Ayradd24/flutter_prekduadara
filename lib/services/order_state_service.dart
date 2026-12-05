import 'api_service.dart';

/// Model data menu yang digunakan bersama antara Beranda, Transaksi, dan katalog backend.
class MenuItemData {
  final String id;
  final String title;
  final String category;
  final int price;
  final int? originalPrice;
  final String imageUrl;
  final String description;
  final int sortOrder;

  const MenuItemData({
    required this.id,
    required this.title,
    required this.category,
    required this.price,
    this.originalPrice,
    required this.imageUrl,
    this.description = '',
    this.sortOrder = 0,
  });

  String get name => title;
}

/// Service singleton untuk menyimpan state keranjang / pesanan aktif
/// serta katalog menu yang disinkronkan dari backend agar tidak hilang saat berpindah halaman.
class OrderStateService {
  static final OrderStateService _instance = OrderStateService._internal();
  factory OrderStateService() => _instance;
  OrderStateService._internal();

  static List<MenuItemData> _menuCatalog = [];

  /// Jumlah pesanan per menu (misal: {'Ayam Geprek Bakar + Es Teh': 2})
  static final Map<String, int> _itemCounts = {};

  /// Pilihan sambal per porsi untuk tiap menu (misal: {'Ayam Geprek Bakar + Es Teh': ['Sambal Bawang', 'Sambal Matah']})
  static final Map<String, List<String?>> _sambalChoices = {};

  /// Tipe pesanan aktif: 'dine_in' atau 'takeaway'
  static String _orderType = 'dine_in';

  /// Catatan pesanan opsional aktif
  static String _notes = '';

  static List<MenuItemData> get menuCatalog => List.unmodifiable(_menuCatalog);

  static void setMenuCatalog(List<MenuItemData> items) {
    _menuCatalog = List<MenuItemData>.from(items);
  }

  static void resetMenuCatalog() {
    _menuCatalog = [];
  }

  /// Menentukan gambar asset fallback berdasarkan nama menu jika kolom gambar di backend kosong.
  static String inferFallbackImageForName(String name) {
    final lower = name.toLowerCase();
    if (lower.contains('bakar')) return 'assets/images/geprek_bakar.jpg';
    if (lower.contains('mozzarella') || lower.contains('mozarella')) {
      return 'assets/images/geprek_mozzarella.jpg';
    }
    if (lower.contains('tanpa nasi')) {
      return 'assets/images/geprek_tanpa_nasi.jpg';
    }
    if (lower.contains('biasa')) return 'assets/images/geprek_biasa.jpg';
    if (lower.contains('tahu') || lower.contains('tempe')) {
      return 'assets/images/tahu_tempe.jpg';
    }
    if (lower.contains('telur')) return 'assets/images/telur_krispi.jpg';
    if (lower.contains('jamur')) return 'assets/images/jamur_krispi.jpg';
    return '';
  }

  /// Konversi JSON item dari /api/products menjadi MenuItemData yang siap pakai di Beranda & Transaksi.
  static MenuItemData mapApiProductToMenuItem(
    Map<String, dynamic> p, {
    String? activeBaseUrl,
  }) {
    final name = (p['name'] ?? p['title'])?.toString() ?? '';
    String img = (p['image'] ?? p['image_url'])?.toString().trim() ?? '';
    if (img.isEmpty) {
      img = inferFallbackImageForName(name);
    } else if (!img.startsWith('assets/') &&
        !img.startsWith('http://') &&
        !img.startsWith('https://') &&
        !img.startsWith('data:image/')) {
      img = ApiService.resolveImageUrl(img, activeBaseUrl);
    }

    final parsedPrice = num.tryParse(p['price']?.toString() ?? '0')?.round() ?? 0;
    final parsedSortOrder =
        num.tryParse(p['sort_order']?.toString() ?? '0')?.round() ?? 0;
    final rawCategory = p['category']?.toString().trim() ?? '';

    return MenuItemData(
      id: p['id']?.toString() ?? '',
      title: name,
      category: rawCategory.isNotEmpty ? rawCategory : 'Paket Menu',
      price: parsedPrice,
      imageUrl: img,
      description: p['description']?.toString() ?? '',
      sortOrder: parsedSortOrder,
    );
  }

  /// Urutkan daftar menu secara stabil berdasarkan sortOrder (nilai > 0 didahulukan),
  /// lalu pertahankan urutan asli dari server jika sortOrder sama.
  static List<MenuItemData> sortMenuCatalog(List<MenuItemData> items) {
    final indexed = items.asMap().entries.toList();
    indexed.sort((a, b) {
      final aHasOrder = a.value.sortOrder > 0 ? 0 : 1;
      final bHasOrder = b.value.sortOrder > 0 ? 0 : 1;
      if (aHasOrder != bHasOrder) return aHasOrder.compareTo(bHasOrder);
      if (a.value.sortOrder != b.value.sortOrder) {
        return a.value.sortOrder.compareTo(b.value.sortOrder);
      }
      return a.key.compareTo(b.key);
    });
    return indexed.map((e) => e.value).toList();
  }

  /// Cek apakah dua katalog menu memiliki isi dan urutan yang identik.
  static bool catalogsMatch(List<MenuItemData> a, List<MenuItemData> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final itemA = a[i];
      final itemB = b[i];
      if (itemA.id != itemB.id ||
          itemA.title != itemB.title ||
          itemA.category != itemB.category ||
          itemA.price != itemB.price ||
          itemA.imageUrl != itemB.imageUrl ||
          itemA.description != itemB.description ||
          itemA.sortOrder != itemB.sortOrder) {
        return false;
      }
    }
    return true;
  }

  /// Sinkronkan katalog menu resmi dari /api/products dan simpan di memori aplikasi.
  /// Mengembalikan null jika request API gagal/offline.
  static Future<List<MenuItemData>?> syncMenuCatalogFromApi() async {
    final apiProducts = await ApiService.fetchProductsResult();
    if (apiProducts == null) return null;

    final activeBase = await ApiService.getBaseUrl();
    final mapped = sortMenuCatalog(
      apiProducts
          .map((p) => mapApiProductToMenuItem(p, activeBaseUrl: activeBase))
          .where((item) => item.title.trim().isNotEmpty)
          .toList(),
    );

    setMenuCatalog(mapped);
    return mapped;
  }

  /// Cari menu pada katalog berdasarkan judul persis, lalu fallback ke pencocokan case-insensitive.
  static MenuItemData? findMenuItem(
    String title, [
    List<MenuItemData>? customCatalog,
  ]) {
    final candidates = <MenuItemData>[
      ...?customCatalog,
      ..._menuCatalog,
    ];

    for (final item in candidates) {
      if (item.title == title) return item;
    }

    final normalizedTarget = title.trim().toLowerCase();
    for (final item in candidates) {
      if (item.title.trim().toLowerCase() == normalizedTarget) return item;
    }

    return null;
  }

  static Map<String, int> get itemCounts => Map.unmodifiable(_itemCounts);

  static String get orderType => _orderType;
  static void setOrderType(String value) {
    _orderType = value == 'takeaway' ? 'takeaway' : 'dine_in';
  }

  static String get notes => _notes;
  static void setNotes(String value) {
    _notes = value;
  }

  static int getItemCount(String name) => _itemCounts[name] ?? 0;

  static void setItemCount(String name, int count) {
    if (count <= 0) {
      _itemCounts.remove(name);
      _sambalChoices.remove(name);
    } else {
      _itemCounts[name] = count;
      final currentList = _sambalChoices[name];
      if (currentList != null && currentList.length > count) {
        _sambalChoices[name] = currentList.sublist(0, count);
      }
    }
  }

  static void addItem(String name) {
    _itemCounts[name] = (_itemCounts[name] ?? 0) + 1;
  }

  static void removeItem(String name) {
    final current = _itemCounts[name] ?? 0;
    if (current > 1) {
      _itemCounts[name] = current - 1;
      final currentList = _sambalChoices[name];
      if (currentList != null && currentList.length > current - 1) {
        _sambalChoices[name] = currentList.sublist(0, current - 1);
      }
    } else {
      _itemCounts.remove(name);
      _sambalChoices.remove(name);
    }
  }

  static void setSambalChoices(String name, List<String?> choices) {
    _sambalChoices[name] = List<String?>.from(choices);
  }

  static List<String?>? getSambalChoices(String name) {
    final list = _sambalChoices[name];
    if (list != null) {
      return List<String?>.from(list);
    }
    return null;
  }

  static bool get hasActiveOrder => _itemCounts.values.any((c) => c > 0);

  static int get totalItemCount =>
      _itemCounts.values.fold(0, (sum, count) => sum + count);

  static void clearOrder() {
    _itemCounts.clear();
    _sambalChoices.clear();
    _orderType = 'dine_in';
    _notes = '';
  }
}
