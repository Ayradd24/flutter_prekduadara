import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../database/app_database.dart';
import '../services/api_service.dart';
import '../services/order_state_service.dart';
import '../services/secure_storage_service.dart';
import '../services/session_guard.dart';
import '../services/settings_service.dart';
import '../widget/app_drawer.dart';
import 'transaksi.dart';
import 'log_transaksi.dart';

// Palette warna konsisten identitas web PrekDuaDara
const Color warmCream = Color(0xFFF7F5EE);
const Color cardWhite = Color(0xFFFFFFFF);
const Color warmBorder = Color(0xFFEAE6DF);
const Color deepForestGreen = Color(0xFF153B2B);
const Color warmTerracotta = Color(0xFFD96B27);
const Color textDark = Color(0xFF1C1917);
const Color subTextGrey = Color(0xFF78716C);
const Color onlinePillBg = Color(0xFFDCFCE7);
const Color onlinePillGreen = Color(0xFF15803D);

class BerandaPage extends StatefulWidget {
  final String? currentKasir;
  final String? currentShift;
  final Future<bool> Function(String cashier, int? expectedPasskeyVersion)?
      checkSessionActive;
  final Future<int?> Function()? readPasskeyVersion;
  final Future<void> Function()? clearSession;
  final Duration sessionCheckInterval;

  const BerandaPage({
    super.key,
    this.currentKasir,
    this.currentShift,
    this.checkSessionActive,
    this.readPasskeyVersion,
    this.clearSession,
    this.sessionCheckInterval = const Duration(seconds: 5),
  });

  @override
  State<BerandaPage> createState() => _BerandaPageState();
}

class _BerandaPageState extends State<BerandaPage> with WidgetsBindingObserver {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  String? _currentKasir;
  String? _currentShift;

  int _totalOmset = 0;
  int _totalCount = 0;
  int _tunaiOmset = 0;
  int _tunaiCount = 0;
  int _qrisOmset = 0;
  int _qrisCount = 0;
  bool _isLoadingOmset = true;
  Timer? _omsetTimer;
  Timer? _sessionTimer;

  late List<MenuItemData> _menuProducts;
  bool _isLoadingProducts = false;
  String _selectedCategoryFilter = 'Semua';

  String get _effectiveKasir {
    if (_currentKasir != null && _currentKasir!.isNotEmpty && _currentKasir != 'Pilih Kasir') {
      return _currentKasir!;
    }
    if (widget.currentKasir != null && widget.currentKasir!.isNotEmpty && widget.currentKasir != 'Pilih Kasir') {
      return widget.currentKasir!;
    }
    return 'Kasir';
  }

  String get _effectiveShift {
    if (_currentShift != null && _currentShift!.isNotEmpty && _currentShift != '-') {
      return _currentShift!;
    }
    if (widget.currentShift != null && widget.currentShift!.isNotEmpty && widget.currentShift != '-') {
      return widget.currentShift!;
    }
    final hour = DateTime.now().hour;
    if (hour >= 8 && hour < 12) return 'Shift Pagi';
    if (hour >= 12 && hour < 17) return 'Shift Siang';
    return 'Shift Malam';
  }

  // Map of item quantities added
  final Map<String, int> _itemCounts = {};

  // Cek apakah ada pesanan yang sedang dipilih
  bool get _hasOrder => _itemCounts.values.any((count) => count > 0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _menuProducts = List<MenuItemData>.from(OrderStateService.menuCatalog);
    _isLoadingProducts = _menuProducts.isEmpty;
    for (var p in _menuProducts) {
      _itemCounts[p.name] = OrderStateService.getItemCount(p.name);
    }
    for (var entry in OrderStateService.itemCounts.entries) {
      _itemCounts[entry.key] = entry.value;
    }
    _currentKasir = widget.currentKasir;
    _currentShift = widget.currentShift;
    if (_currentKasir == null) {
      SettingsService.getLastKasir().then((saved) async {
        final resolved = (saved != null && saved.isNotEmpty)
            ? saved
            : await SecureStorageService().getCurrentKasir();
        if (resolved != null && resolved.isNotEmpty && mounted) {
          setState(() {
            _currentKasir = resolved;
          });
          _fetchOmsetData();
        }
      });
    }
    _loadProductsFromDatabase();
    _loadCashiers();
    _fetchOmsetData();
    _omsetTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (mounted) {
        _fetchOmsetData();
        _loadProductsFromDatabase();
      }
    });
    _sessionTimer = Timer.periodic(widget.sessionCheckInterval, (_) {
      if (mounted) {
        _checkActiveSession();
      }
    });
  }

  bool _isAutoRedirecting = false;

  bool get _hasResolvedKasir =>
      (_currentKasir != null &&
          _currentKasir!.isNotEmpty &&
          _currentKasir != 'Pilih Kasir') ||
      (widget.currentKasir != null &&
          widget.currentKasir!.isNotEmpty &&
          widget.currentKasir != 'Pilih Kasir');

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      _checkActiveSession();
    }
  }

  /// Cek berkala apakah sesi kasir di perangkat ini telah ditutup atau passkey diperbarui
  Future<void> _checkActiveSession() async {
    if (_isAutoRedirecting || !mounted || !_hasResolvedKasir) return;

    await SessionGuard.checkAndForceLogoutIfInvalid(
      context: context,
      cashierName: _effectiveKasir,
      checkSessionActive: widget.checkSessionActive,
      readPasskeyVersion: widget.readPasskeyVersion,
      clearSession: widget.clearSession,
      beforeRedirect: () {
        _isAutoRedirecting = true;
        _omsetTimer?.cancel();
        _sessionTimer?.cancel();
      },
    );
  }

  /// Sinkronisasi daftar staf kasir langsung dari backend MariaDB
  Future<void> _loadCashiers() async {
    try {
      final list = await ApiService.ambilDaftarKasir();
      if (list.isNotEmpty && mounted) {
        // Sinkronkan nama kasir aktif hanya jika benar-benar cocok di database
        final current = _effectiveKasir.replaceAll(RegExp(r'\s*\(.*?\)'), '').trim();
        KasirModel? matched;
        for (final c in list) {
          if (c.shortName.toLowerCase() == current.toLowerCase() ||
              c.name.toLowerCase() == current.toLowerCase()) {
            matched = c;
            break;
          }
        }

        if (matched != null &&
            (matched.name != current && matched.shortName != current ||
                matched.shiftName != _effectiveShift)) {
          setState(() {
            _currentKasir = matched!.name;
            _currentShift = matched.shiftName;
          });
          await SettingsService.setLastKasir(matched.name);
        }
      }
    } catch (e) {
      debugPrint('Error loading cashiers in Beranda: $e');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _omsetTimer?.cancel();
    _sessionTimer?.cancel();
    super.dispose();
  }

  Future<void> _fetchOmsetData() async {
    try {
      final summary = await ApiService.ambilOmsetSummary(
        shift: _effectiveShift,
        cashier: _effectiveKasir,
      );
      if (mounted) {
        if (_totalOmset != summary.totalOmset ||
            _totalCount != summary.totalCount ||
            _tunaiOmset != summary.tunaiOmset ||
            _qrisOmset != summary.qrisOmset ||
            _isLoadingOmset) {
          setState(() {
            _totalOmset = summary.totalOmset;
            _totalCount = summary.totalCount;
            _tunaiOmset = summary.tunaiOmset;
            _tunaiCount = summary.tunaiCount;
            _qrisOmset = summary.qrisOmset;
            _qrisCount = summary.qrisCount;
            _isLoadingOmset = false;
          });
        }
      }
    } catch (e) {
      debugPrint('Error fetching omset in Beranda: $e');
      if (mounted) {
        setState(() {
          _isLoadingOmset = false;
        });
      }
    }
  }

  String _formatCurrency(int amount) {
    return 'Rp ${amount.toString().replaceAllMapped(
          RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
          (Match m) => '${m[1]}.',
        )}';
  }

  void _applyLoadedProducts(List<MenuItemData> products) {
    _menuProducts = products;
    _itemCounts.clear();
    for (final p in _menuProducts) {
      _itemCounts[p.name] = OrderStateService.getItemCount(p.name);
    }
    for (final entry in OrderStateService.itemCounts.entries) {
      if (entry.value > 0 && !_itemCounts.containsKey(entry.key)) {
        _itemCounts[entry.key] = entry.value;
      }
    }
    if (!_availableCategories.contains(_selectedCategoryFilter)) {
      _selectedCategoryFilter = 'Semua';
    }
  }

  Future<void> _loadProductsFromDatabase() async {
    try {
      // 1. Jika memori masih kosong, tampilkan cache SQLite lokal lebih dulu (bukan hardcode)
      if (_menuProducts.isEmpty) {
        try {
          final cached = await AppDatabase.instance.getCachedMenuItems();
          if (mounted && cached.isNotEmpty) {
            OrderStateService.setMenuCatalog(cached);
            setState(() {
              _applyLoadedProducts(cached);
              _isLoadingProducts = false;
            });
          }
        } catch (e) {
          debugPrint('Cache SQLite belum tersedia: $e');
        }
      }

      // 2. Ambil daftar menu resmi dari backend MariaDB (/api/products)
      final apiCatalog = await OrderStateService.syncMenuCatalogFromApi();
      if (apiCatalog != null) {
        final hasCatalogChanged =
            !OrderStateService.catalogsMatch(_menuProducts, apiCatalog);
        if (hasCatalogChanged) {
          try {
            await AppDatabase.instance.replaceMenuCache(apiCatalog);
          } catch (e) {
            debugPrint('Gagal memperbarui cache SQLite: $e');
          }
        }
        if (mounted && (hasCatalogChanged || _isLoadingProducts)) {
          setState(() {
            _applyLoadedProducts(apiCatalog);
            _isLoadingProducts = false;
          });
        }
        return;
      }

      // 3. Fallback offline: baca dari cache SQLite Drift (hasil sinkronisasi terakhir)
      final cachedFallback = await AppDatabase.instance.getCachedMenuItems();
      if (mounted) {
        if (cachedFallback.isNotEmpty) {
          OrderStateService.setMenuCatalog(cachedFallback);
        }
        setState(() {
          if (cachedFallback.isNotEmpty) {
            _applyLoadedProducts(cachedFallback);
          }
          _isLoadingProducts = false;
        });
      }
    } catch (e) {
      debugPrint('Error loading products: $e');
      if (mounted) {
        setState(() {
          _isLoadingProducts = false;
        });
      }
    }
  }

  List<String> get _availableCategories {
    final categories = <String>[
      'Semua',
      'Paket Menu',
      'Tambahan',
      'Minuman',
    ];
    final seenLower = categories.map((c) => c.toLowerCase()).toSet();
    for (final p in _menuProducts) {
      final cat = p.category.trim();
      if (cat.isNotEmpty && seenLower.add(cat.toLowerCase())) {
        categories.add(cat);
      }
    }
    return categories;
  }

  void _addItem(String name, int price) {
    OrderStateService.addItem(name);
    setState(() {
      _itemCounts[name] = OrderStateService.getItemCount(name);
    });
  }

  void _removeItem(String name) {
    OrderStateService.removeItem(name);
    setState(() {
      _itemCounts[name] = OrderStateService.getItemCount(name);
    });
  }

  String _formatRupiah(int amount) {
    return 'Rp ${amount.toString().replaceAllMapped(
          RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
          (Match m) => '${m[1]}.',
        )}';
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        statusBarBrightness: Brightness.light,
      ),
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: warmCream,
        endDrawer: AppDrawer(
          currentPage: 'beranda',
          currentKasir: _effectiveKasir,
          currentShift: _effectiveShift,
        ),
        body: Stack(
          children: [
            Column(
              children: [
                // 1. Top Bar / Header (Putih bersih dengan border hangat tipis)
                _buildHeader(),

                // 2. Main Scrollable Content
                Expanded(
                  child: SafeArea(
                    top: false,
                    child: RefreshIndicator(
                      onRefresh: () async {
                        await _fetchOmsetData();
                        await _loadProductsFromDatabase();
                      },
                      color: deepForestGreen,
                      backgroundColor: cardWhite,
                      child: SingleChildScrollView(
                        physics: const AlwaysScrollableScrollPhysics(
                          parent: BouncingScrollPhysics(),
                        ),
                        padding: EdgeInsets.fromLTRB(
                          16,
                          14,
                          16,
                          _hasOrder ? 104 : 24,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Cashier Status Card
                            _buildCashierStatusCard(),
                            const SizedBox(height: 12),

                            // Omset Shift Card
                            _buildOmsetCard(),
                            const SizedBox(height: 18),

                            // Menu Section Header
                            _buildMenuHeader(),
                            const SizedBox(height: 12),

                            // Daftar Menu Produk Dinamis (100% dari database, tanpa hardcode)
                            if (_isLoadingProducts && _menuProducts.isEmpty)
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 32,
                                  horizontal: 16,
                                ),
                                decoration: BoxDecoration(
                                  color: cardWhite,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(color: warmBorder),
                                ),
                                child: const Column(
                                  children: [
                                    SizedBox(
                                      width: 24,
                                      height: 24,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.5,
                                        color: deepForestGreen,
                                      ),
                                    ),
                                    SizedBox(height: 12),
                                    Text(
                                      'Memuat daftar menu dari server...',
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: subTextGrey,
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            else if (_menuProducts.isEmpty)
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 28,
                                  horizontal: 16,
                                ),
                                decoration: BoxDecoration(
                                  color: cardWhite,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(color: warmBorder),
                                ),
                                child: const Text(
                                  'Belum ada daftar menu tersedia. Tambahkan menu melalui web admin lalu tarik layar ke bawah untuk memuat ulang.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                    color: subTextGrey,
                                  ),
                                ),
                              )
                            else
                              ..._menuProducts
                                  .where((p) =>
                                      _selectedCategoryFilter == 'Semua' ||
                                      p.category.trim().toLowerCase() ==
                                          _selectedCategoryFilter
                                              .trim()
                                              .toLowerCase())
                                  .map((p) => Padding(
                                        padding:
                                            const EdgeInsets.only(bottom: 12),
                                        child: _buildMenuItemCard(
                                          title: p.name,
                                          description: p.description,
                                          price: p.price,
                                          imageUrl: p.imageUrl,
                                          category: p.category,
                                        ),
                                      )),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),

            // Tombol Konfirmasi dan Bayar Melayang (Floating di Bawah Layar Saat Ada Pesanan)
            AnimatedPositioned(
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOutCubic,
              left: 16,
              right: 16,
              bottom: _hasOrder ? 16 : -110,
              child: SafeArea(
                top: false,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 250),
                  opacity: _hasOrder ? 1.0 : 0.0,
                  child: IgnorePointer(
                    ignoring: !_hasOrder,
                    child: _buildConfirmPayButton(),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // --- Header ---
  Widget _buildHeader() {
    final topPadding = MediaQuery.of(context).padding.top;
    return Container(
      decoration: const BoxDecoration(
        color: cardWhite,
        border: Border(
          bottom: BorderSide(color: warmBorder, width: 1),
        ),
      ),
      padding: EdgeInsets.only(
        top: topPadding > 0 ? topPadding + 8 : 12,
        bottom: 12,
        left: 18,
        right: 12,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          const Text(
            'Beranda',
            style: TextStyle(
              fontFamily: 'serif',
              fontFamilyFallback: ['Georgia', 'Times New Roman', 'serif'],
              fontSize: 25,
              fontWeight: FontWeight.w700,
              color: deepForestGreen,
              letterSpacing: -0.3,
            ),
          ),
          HamburgerMenuButton(
            onTap: () {
              _scaffoldKey.currentState?.openEndDrawer();
            },
          ),
        ],
      ),
    );
  }

  // --- Cashier Status Card ---
  Widget _buildCashierStatusCard() {
    final namaKasir = _effectiveKasir.replaceAll(RegExp(r'\s*\(.*?\)'), '').trim();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: cardWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: warmBorder, width: 1),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: onlinePillBg,
              borderRadius: BorderRadius.circular(999),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 7,
                  height: 7,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: onlinePillGreen,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                SizedBox(width: 6),
                Text(
                  'Online',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: onlinePillGreen,
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: warmCream,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: warmBorder),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.person_outline_rounded,
                  size: 15,
                  color: deepForestGreen,
                ),
                const SizedBox(width: 5),
                Text(
                  'Kasir: $namaKasir',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: deepForestGreen,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // --- Omset Shift Card ---
  Widget _buildOmsetCard() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: cardWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: warmBorder, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Row(
                children: [
                  Icon(
                    Icons.insert_chart_outlined_rounded,
                    size: 18,
                    color: deepForestGreen,
                  ),
                  SizedBox(width: 7),
                  Text(
                    'Omset Shift Saat Ini',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: deepForestGreen,
                    ),
                  ),
                ],
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: warmCream,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: warmBorder),
                ),
                child: Text(
                  _effectiveShift,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF44403C),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Main Amount
          Text(
            _isLoadingOmset ? 'Memuat...' : _formatCurrency(_totalOmset),
            style: const TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w800,
              color: textDark,
              letterSpacing: -0.6,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 4),

          // Completed Transactions Count
          Row(
            children: [
              const Icon(
                Icons.check_circle_outline_rounded,
                size: 15,
                color: onlinePillGreen,
              ),
              const SizedBox(width: 5),
              Text(
                '$_totalCount Transaksi Selesai',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: subTextGrey,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Dual-segment Progress Bar (Tunai Deep Forest Green + QRIS Warm Terracotta)
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: SizedBox(
              height: 8,
              child: Row(
                children: [
                  // Tunai Segment (Deep Forest Green)
                  if (_tunaiOmset > 0 || _totalOmset == 0)
                    Expanded(
                      flex: _tunaiOmset > 0 ? _tunaiOmset : 1,
                      child: Container(
                        color: _totalOmset == 0
                            ? deepForestGreen.withValues(alpha: 0.25)
                            : deepForestGreen,
                      ),
                    ),
                  if (_tunaiOmset > 0 && _qrisOmset > 0)
                    const SizedBox(width: 2),
                  // QRIS Segment (Warm Terracotta)
                  if (_qrisOmset > 0 || (_totalOmset == 0 && _tunaiOmset == 0))
                    Expanded(
                      flex: _qrisOmset > 0 ? _qrisOmset : 1,
                      child: Container(
                        color: _totalOmset == 0
                            ? warmTerracotta.withValues(alpha: 0.25)
                            : warmTerracotta,
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Legend
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Icon(Icons.circle, size: 7, color: deepForestGreen),
                  ),
                  const SizedBox(width: 6),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Tunai: ${_formatCurrency(_tunaiOmset)}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: deepForestGreen,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$_tunaiCount Transaksi',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: subTextGrey,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Icon(Icons.circle, size: 7, color: warmTerracotta),
                  ),
                  const SizedBox(width: 6),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'QRIS: ${_formatCurrency(_qrisOmset)}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: warmTerracotta,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$_qrisCount Transaksi',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: subTextGrey,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  // --- Menu Section Header ---
  Widget _buildMenuHeader() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Row(
              children: [
                Icon(
                  Icons.restaurant_menu_rounded,
                  size: 19,
                  color: warmTerracotta,
                ),
                SizedBox(width: 7),
                Text(
                  'Menu',
                  style: TextStyle(
                    fontFamily: 'serif',
                    fontFamilyFallback: ['Georgia', 'Times New Roman', 'serif'],
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: deepForestGreen,
                  ),
                ),
              ],
            ),
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => LogTransaksiPage(
                        currentKasir: _effectiveKasir,
                        currentShift: _effectiveShift,
                      ),
                    ),
                  );
                  if (mounted) _fetchOmsetData();
                },
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    color: cardWhite,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: warmBorder, width: 1),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Log Transaksi',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: deepForestGreen,
                        ),
                      ),
                      SizedBox(width: 4),
                      Icon(
                        Icons.arrow_forward_rounded,
                        size: 13,
                        color: deepForestGreen,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        const Text(
          'Tap (+) untuk menambahkan cepat ke pesanan',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: subTextGrey,
          ),
        ),
        const SizedBox(height: 12),
        // Filter Kategori Dinamis (Semua, Paket Menu, Tambahan, Minuman, dan kategori lain dari web)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            children: _availableCategories.asMap().entries.map((entry) {
              final index = entry.key;
              final cat = entry.value;
              final isSel = _selectedCategoryFilter.trim().toLowerCase() ==
                  cat.trim().toLowerCase();
              final isLast = index == _availableCategories.length - 1;
              return Padding(
                padding: EdgeInsets.only(right: isLast ? 0 : 8),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () {
                      setState(() {
                        _selectedCategoryFilter = cat;
                      });
                    },
                    borderRadius: BorderRadius.circular(999),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 15,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: isSel ? deepForestGreen : cardWhite,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: isSel ? deepForestGreen : warmBorder,
                          width: 1,
                        ),
                      ),
                      child: Text(
                        cat,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: isSel ? FontWeight.w700 : FontWeight.w600,
                          color: isSel ? Colors.white : const Color(0xFF44403C),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
      ],
    );
  }

  // --- Menu Item Card ---
  Widget _buildMenuItemCard({
    required String title,
    required String description,
    required int price,
    required String imageUrl,
    String? category,
  }) {
    final count = _itemCounts[title] ?? 0;

    return Container(
      decoration: BoxDecoration(
        color: cardWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: count > 0
              ? deepForestGreen.withValues(alpha: 0.45)
              : warmBorder,
          width: count > 0 ? 1.3 : 1,
        ),
      ),
      padding: const EdgeInsets.all(12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Food Image
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              width: 76,
              height: 76,
              child: _buildFoodThumbnail(imageUrl),
            ),
          ),
          const SizedBox(width: 12),

          // Description & Price
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (category != null && category.trim().isNotEmpty)
                  Builder(
                    builder: (context) {
                      final trimmedCategory = category.trim();
                      final normalizedCategory = trimmedCategory.toLowerCase();
                      final Color badgeBg;
                      final Color badgeText;
                      if (normalizedCategory == 'paket menu') {
                        badgeBg = const Color(0xFFFFF1E6);
                        badgeText = const Color(0xFFB85316);
                      } else if (normalizedCategory == 'minuman') {
                        badgeBg = const Color(0xFFE0F2FE);
                        badgeText = const Color(0xFF0369A1);
                      } else {
                        badgeBg = const Color(0xFFEBF3EE);
                        badgeText = deepForestGreen;
                      }
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: badgeBg,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            trimmedCategory,
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: badgeText,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: textDark,
                    height: 1.25,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  description,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: subTextGrey,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 6),
                Text(
                  _formatRupiah(price),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: textDark,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(width: 8),

          // Count & Controls (Minus if count > 0, Count, Plus)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (count > 0) ...[
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => _removeItem(title),
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: warmCream,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: warmBorder),
                    ),
                    child: const Icon(
                      Icons.remove_rounded,
                      color: deepForestGreen,
                      size: 16,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 7),
                  child: Text(
                    '$count',
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                      color: textDark,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => _addItem(title, price),
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: deepForestGreen,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.add_rounded,
                    color: warmCream,
                    size: 17,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFoodThumbnail(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) {
      return _buildFoodPlaceholder();
    }

    // 1. Asset lokal di dalam bundle Flutter
    if (trimmed.startsWith('assets/')) {
      return Image.asset(
        trimmed,
        fit: BoxFit.cover,
        cacheWidth: 160,
        cacheHeight: 160,
        errorBuilder: (context, error, stackTrace) => _buildFoodPlaceholder(),
      );
    }

    // 2. Data URI base64 (gambar menu yang diunggah dari web dashboard)
    if (trimmed.startsWith('data:image/')) {
      try {
        final dataBytes = Uri.parse(trimmed).data?.contentAsBytes();
        if (dataBytes != null && dataBytes.isNotEmpty) {
          return Image.memory(
            dataBytes,
            fit: BoxFit.cover,
            cacheWidth: 160,
            cacheHeight: 160,
            errorBuilder: (context, error, stackTrace) => _buildFoodPlaceholder(),
          );
        }
      } catch (e) {
        debugPrint('⚠️ Gagal decode gambar base64 menu: $e');
      }
      return _buildFoodPlaceholder();
    }

    // 3. Gambar dari server backend (Network)
    final networkUrl = ApiService.resolveImageUrl(trimmed);

    return Image.network(
      networkUrl,
      fit: BoxFit.cover,
      cacheWidth: 160,
      cacheHeight: 160,
      errorBuilder: (context, error, stackTrace) {
        debugPrint('⚠️ Gagal memuat gambar menu ($networkUrl): $error');
        return _buildFoodPlaceholder();
      },
    );
  }

  Widget _buildFoodPlaceholder() {
    return Container(
      color: warmCream,
      child: const Icon(
        Icons.fastfood_rounded,
        color: Color(0xFFA8A29E),
        size: 30,
      ),
    );
  }

  // --- Confirm & Pay Button ---
  Widget _buildConfirmPayButton() {
    final totalCount = _itemCounts.values.fold(0, (sum, count) => sum + count);
    final bool hasOrder = totalCount > 0;
    int totalPrice = 0;
    _itemCounts.forEach((title, count) {
      if (count <= 0) return;
      final matched = OrderStateService.findMenuItem(title, _menuProducts);
      if (matched != null) {
        totalPrice += count * matched.price;
      }
    });

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: deepForestGreen.withValues(alpha: 0.24),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ElevatedButton(
        onPressed: () async {
          if (!hasOrder) {
            ScaffoldMessenger.of(context).hideCurrentSnackBar();
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: const Row(
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      color: Colors.white,
                      size: 22,
                    ),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Harus ada pesanan terpilih sebelum konfirmasi!',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
                backgroundColor: const Color(0xFFDC2626),
                behavior: SnackBarBehavior.floating,
                duration: const Duration(seconds: 2),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            );
            return;
          }

          final result = await Navigator.push<bool>(
            context,
            MaterialPageRoute(
              builder: (context) => TransaksiPage(
                initialItemCounts: Map<String, int>.from(_itemCounts),
                initialMenuItems: List<MenuItemData>.from(_menuProducts),
                currentKasir: _effectiveKasir,
                currentShift: _effectiveShift,
              ),
            ),
          );

          if (mounted) {
            _fetchOmsetData();
            if (result == true) {
              OrderStateService.clearOrder();
              setState(() {
                _itemCounts.updateAll((key, value) => 0);
              });
            } else {
              setState(() {
                _menuProducts = List<MenuItemData>.from(
                  OrderStateService.menuCatalog,
                );
                _itemCounts.clear();
                for (var p in _menuProducts) {
                  _itemCounts[p.name] = OrderStateService.getItemCount(p.name);
                }
                for (var entry in OrderStateService.itemCounts.entries) {
                  if (entry.value > 0 && !_itemCounts.containsKey(entry.key)) {
                    _itemCounts[entry.key] = entry.value;
                  }
                }
              });
            }
            _loadProductsFromDatabase();
          }
        },
        style: ElevatedButton.styleFrom(
          backgroundColor: deepForestGreen,
          foregroundColor: warmCream,
          padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 18),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(
              color: warmCream.withValues(alpha: 0.16),
              width: 1,
            ),
          ),
          elevation: 0,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.receipt_long_rounded,
                    color: warmCream,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'KONFIRMASI & BAYAR',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: warmCream,
                        letterSpacing: 0.6,
                      ),
                    ),
                    if (hasOrder)
                      Text(
                        '$totalCount Item • ${_formatRupiah(totalPrice)}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: warmCream.withValues(alpha: 0.85),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                  ],
                ),
              ],
            ),
            const Icon(
              Icons.arrow_forward_rounded,
              color: warmCream,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}
