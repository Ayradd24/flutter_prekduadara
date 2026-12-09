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
import 'catatan_kas.dart';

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
  final Future<OperationalSettingsStatus> Function({bool forceRefresh})?
      fetchOperationalStatus;
  final Duration operationalCheckInterval;
  final DateTime Function()? nowProvider;

  const BerandaPage({
    super.key,
    this.currentKasir,
    this.currentShift,
    this.checkSessionActive,
    this.readPasskeyVersion,
    this.clearSession,
    this.sessionCheckInterval = const Duration(seconds: 5),
    this.fetchOperationalStatus,
    this.operationalCheckInterval = const Duration(minutes: 1),
    this.nowProvider,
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
  Timer? _operationalTimer;

  OperationalSettingsStatus _operationalStatus =
      const OperationalSettingsStatus();
  bool _isCheckingOperationalStatus = false;

  late List<MenuItemData> _menuProducts;
  bool _isLoadingProducts = false;
  String _selectedCategoryFilter = 'Semua';

  DateTime get _currentTime => widget.nowProvider?.call() ?? DateTime.now();

  bool get _isCashierLocked =>
      _operationalStatus.isCashierLockedAt(now: _currentTime);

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

  // Map jumlah pesanan berbasis ID produk unik (mencegah bentrok jika nama menu mirip)
  final Map<String, int> _itemCounts = {};

  // Cek apakah ada pesanan yang sedang dipilih
  bool get _hasOrder => _itemCounts.values.any((count) => count > 0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _menuProducts = List<MenuItemData>.from(OrderStateService.menuCatalog);
    _isLoadingProducts = _menuProducts.isEmpty;
    for (final p in _menuProducts) {
      final key = OrderStateService.cartKeyForItem(p);
      _itemCounts[key] = OrderStateService.getItemCountForProduct(p);
    }
    for (final entry in OrderStateService.itemCounts.entries) {
      if (entry.value > 0 && !_itemCounts.containsKey(entry.key)) {
        _itemCounts[entry.key] = entry.value;
      }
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
    _checkOperationalStatus(forceRefresh: true);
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
    _operationalTimer = Timer.periodic(widget.operationalCheckInterval, (_) {
      if (mounted) {
        _checkOperationalStatus(forceRefresh: true);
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
      _checkOperationalStatus(forceRefresh: true);
    }
  }

  /// Ambil & evaluasi status Jam Operasional + Auto-Close Kasir dari backend (dan jam lokal WIB sebagai cadangan)
  Future<void> _checkOperationalStatus({
    bool forceRefresh = true,
    bool showFeedback = false,
  }) async {
    if (!mounted) return;
    if (showFeedback) {
      setState(() => _isCheckingOperationalStatus = true);
    }

    try {
      final fetcher =
          widget.fetchOperationalStatus ?? ApiService.ambilStatusOperasional;
      final status = await fetcher(forceRefresh: forceRefresh);
      if (!mounted) return;

      setState(() {
        _operationalStatus = status;
        _isCheckingOperationalStatus = false;
      });

      if (showFeedback) {
        final now = _currentTime;
        final locked = status.isCashierLockedAt(now: now);
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              locked
                  ? 'Kasir masih terkunci — ${status.reopenInfoText(now: now)}'
                  : 'Toko buka — akses kasir telah dibuka kembali.',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
            backgroundColor: locked ? const Color(0xFFB91C1C) : deepForestGreen,
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        );
      }
    } catch (e) {
      debugPrint('⚠️ Gagal mengecek status operasional: $e');
      if (mounted) {
        setState(() => _isCheckingOperationalStatus = false);
      }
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
        _operationalTimer?.cancel();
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
    _operationalTimer?.cancel();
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
    final isNeg = amount < 0;
    final formatted = amount.abs().toString().replaceAllMapped(
          RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
          (Match m) => '${m[1]}.',
        );
    return isNeg ? '-Rp $formatted' : 'Rp $formatted';
  }

  void _applyLoadedProducts(List<MenuItemData> products) {
    _menuProducts = products;
    _itemCounts.clear();
    for (final p in _menuProducts) {
      final key = OrderStateService.cartKeyForItem(p);
      _itemCounts[key] = OrderStateService.getItemCountForProduct(p);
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

  void _addItem(MenuItemData product) {
    if (_isCashierLocked) return;
    final key = OrderStateService.cartKeyForItem(product);
    OrderStateService.addProduct(product);
    setState(() {
      _itemCounts[key] = OrderStateService.getItemCountForProduct(product);
    });
  }

  void _removeItem(MenuItemData product) {
    if (_isCashierLocked) return;
    final key = OrderStateService.cartKeyForItem(product);
    OrderStateService.removeProduct(product);
    setState(() {
      _itemCounts[key] = OrderStateService.getItemCountForProduct(product);
    });
  }

  String _formatRupiah(int amount) => _formatCurrency(amount);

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
                        await _checkOperationalStatus(forceRefresh: true);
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

                            // Banner Peringatan Kunci Kasir saat Toko Tutup (Auto-Close)
                            if (_isCashierLocked) ...[
                              _buildCashierLockedBanner(),
                              const SizedBox(height: 12),
                            ],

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
                                        child: _buildMenuItemCard(p),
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
    final bool isLocked = _isCashierLocked;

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
              color: isLocked ? const Color(0xFFFEE2E2) : onlinePillBg,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 7,
                  height: 7,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color:
                          isLocked ? const Color(0xFFDC2626) : onlinePillGreen,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  isLocked ? 'Toko Tutup' : 'Online',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: isLocked ? const Color(0xFFB91C1C) : onlinePillGreen,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Container(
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
                  Flexible(
                    child: Text(
                      'Kasir: $namaKasir',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: deepForestGreen,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // --- Banner Peringatan Kunci Kasir (Toko Tutup / Auto-Close) ---
  Widget _buildCashierLockedBanner() {
    final now = _currentTime;
    final reopenLabel = _operationalStatus.reopenInfoText(now: now);
    final scheduleLabel = _operationalStatus.scheduleRangeText(now: now);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFFCA5A5), width: 1.3),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: const BoxDecoration(
                  color: Color(0xFFFEE2E2),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.lock_clock_rounded,
                  color: Color(0xFFB91C1C),
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Kasir Terkunci — Toko Tutup',
                      style: TextStyle(
                        fontFamily: 'serif',
                        fontFamilyFallback: ['Georgia', 'Times New Roman', 'serif'],
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF991B1B),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        const Icon(
                          Icons.schedule_rounded,
                          size: 14,
                          color: Color(0xFFB91C1C),
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            '$reopenLabel • Jadwal $scheduleLabel',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFB91C1C),
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Text(
            'Pembuatan transaksi baru dinonaktifkan sementara. Silakan lakukan rekap dan tutup shift melalui Log Transaksi atau menu Sidebar.',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: Color(0xFF7F1D1D),
              height: 1.4,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _isCheckingOperationalStatus
                      ? null
                      : () => _checkOperationalStatus(
                            forceRefresh: true,
                            showFeedback: true,
                          ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: deepForestGreen,
                    foregroundColor: warmCream,
                    disabledBackgroundColor:
                        deepForestGreen.withValues(alpha: 0.65),
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: _isCheckingOperationalStatus
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: warmCream,
                          ),
                        )
                      : const Icon(
                          Icons.refresh_rounded,
                          size: 16,
                          color: warmCream,
                        ),
                  label: const Text(
                    'Cek Status Ulang',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: warmCream,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => LogTransaksiPage(
                        currentKasir: _effectiveKasir,
                        currentShift: _effectiveShift,
                      ),
                    ),
                  );
                  if (mounted) {
                    _fetchOmsetData();
                    _checkOperationalStatus(forceRefresh: true);
                  }
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF991B1B),
                  backgroundColor: cardWhite,
                  side: const BorderSide(color: Color(0xFFFCA5A5), width: 1.1),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.assignment_turned_in_outlined, size: 15),
                label: const Text(
                  'Rekap Shift',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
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
              const Expanded(
                child: Row(
                  children: [
                    Icon(
                      Icons.insert_chart_outlined_rounded,
                      size: 18,
                      color: deepForestGreen,
                    ),
                    SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        'Omset Shift Saat Ini',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: deepForestGreen,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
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
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 4),
                      child: Icon(Icons.circle, size: 7, color: deepForestGreen),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Tunai: ${_formatCurrency(_tunaiOmset)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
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
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 4),
                      child: Icon(Icons.circle, size: 7, color: warmTerracotta),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'QRIS: ${_formatCurrency(_qrisOmset)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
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
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _openMenuShortcut(Widget Function() pageBuilder) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => pageBuilder()),
    );
    if (mounted) _fetchOmsetData();
  }

  Widget _buildMenuShortcutPill({
    required String label,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: cardWhite,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: warmBorder, width: 1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: deepForestGreen,
                ),
              ),
              const SizedBox(width: 4),
              const Icon(
                Icons.arrow_forward_rounded,
                size: 13,
                color: deepForestGreen,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // --- Menu Section Header ---
  Widget _buildMenuHeader() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.restaurant_menu_rounded,
                        size: 19,
                        color: warmTerracotta,
                      ),
                      SizedBox(width: 7),
                      Flexible(
                        child: Text(
                          'Menu',
                          style: TextStyle(
                            fontFamily: 'serif',
                            fontFamilyFallback: [
                              'Georgia',
                              'Times New Roman',
                              'serif',
                            ],
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            color: deepForestGreen,
                          ),
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: 4),
                  Text(
                    'Tap (+) untuk menambahkan cepat ke pesanan',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: subTextGrey,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                _buildMenuShortcutPill(
                  label: 'Log Transaksi',
                  onTap: () => _openMenuShortcut(
                    () => LogTransaksiPage(
                      currentKasir: _effectiveKasir,
                      currentShift: _effectiveShift,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                _buildMenuShortcutPill(
                  label: 'Catatan Kas',
                  onTap: () => _openMenuShortcut(
                    () => CatatanKasPage(
                      currentKasir: _effectiveKasir,
                      currentShift: _effectiveShift,
                    ),
                  ),
                ),
              ],
            ),
          ],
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
  Widget _buildMenuItemCard(MenuItemData product) {
    final key = OrderStateService.cartKeyForItem(product);
    final count = _itemCounts[key] ?? 0;
    final title = product.name;
    final description = product.description;
    final price = product.price;
    final imageUrl = product.imageUrl;
    final category = product.category;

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
                if (category.trim().isNotEmpty)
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
                  onTap: _isCashierLocked ? null : () => _removeItem(product),
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: _isCashierLocked
                          ? const Color(0xFFE7E5E4)
                          : warmCream,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: warmBorder),
                    ),
                    child: Icon(
                      Icons.remove_rounded,
                      color: _isCashierLocked
                          ? const Color(0xFFA8A29E)
                          : deepForestGreen,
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
                onTap: _isCashierLocked ? null : () => _addItem(product),
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: _isCashierLocked
                        ? const Color(0xFFD6D3CD)
                        : deepForestGreen,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    _isCashierLocked
                        ? Icons.lock_outline_rounded
                        : Icons.add_rounded,
                    color: _isCashierLocked
                        ? const Color(0xFF78716C)
                        : warmCream,
                    size: _isCashierLocked ? 15 : 17,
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

    // 3. Gambar dari server backend (Network) dengan validasi URI aman
    final networkUrl = ApiService.resolveImageUrl(trimmed);
    final parsedUri = Uri.tryParse(networkUrl);
    if (parsedUri == null ||
        !(parsedUri.scheme == 'http' || parsedUri.scheme == 'https') ||
        parsedUri.host.isEmpty) {
      return _buildFoodPlaceholder();
    }

    return Image.network(
      networkUrl,
      fit: BoxFit.cover,
      cacheWidth: 160,
      cacheHeight: 160,
      loadingBuilder: (context, child, loadingProgress) {
        if (loadingProgress == null) return child;
        return _buildFoodPlaceholder();
      },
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
    _itemCounts.forEach((productKey, count) {
      if (count <= 0) return;
      final matched = OrderStateService.findMenuItem(productKey, _menuProducts);
      if (matched != null) {
        totalPrice += count * matched.price;
      }
    });

    final bool isLocked = _isCashierLocked;

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: (isLocked ? const Color(0xFF991B1B) : deepForestGreen)
                .withValues(alpha: 0.24),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ElevatedButton(
        onPressed: isLocked
            ? null
            : () async {
          if (_isCashierLocked) return;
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

          final selectedCountsById = <String, int>{};
          _itemCounts.forEach((key, qty) {
            if (qty > 0) {
              selectedCountsById[key] = qty;
            }
          });

          final result = await Navigator.push<bool>(
            context,
            MaterialPageRoute(
              builder: (context) => TransaksiPage(
                initialItemCounts: selectedCountsById,
                initialMenuItems: List<MenuItemData>.from(_menuProducts),
                currentKasir: _effectiveKasir,
                currentShift: _effectiveShift,
              ),
            ),
          );

          if (mounted) {
            _fetchOmsetData();
            _checkOperationalStatus(forceRefresh: true);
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
                for (final p in _menuProducts) {
                  final key = OrderStateService.cartKeyForItem(p);
                  _itemCounts[key] =
                      OrderStateService.getItemCountForProduct(p);
                }
                for (final entry in OrderStateService.itemCounts.entries) {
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
          disabledBackgroundColor: const Color(0xFF991B1B),
          disabledForegroundColor: warmCream,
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
            Expanded(
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      isLocked
                          ? Icons.lock_outline_rounded
                          : Icons.receipt_long_rounded,
                      color: warmCream,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isLocked
                              ? 'KASIR TERKUNCI — TOKO TUTUP'
                              : 'KONFIRMASI & BAYAR',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: warmCream,
                            letterSpacing: 0.6,
                          ),
                        ),
                        if (isLocked)
                          Text(
                            _operationalStatus.reopenInfoText(now: _currentTime),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: warmCream.withValues(alpha: 0.88),
                            ),
                          )
                        else if (hasOrder)
                          Text(
                            '$totalCount Item • ${_formatRupiah(totalPrice)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: warmCream.withValues(alpha: 0.85),
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              isLocked
                  ? Icons.block_rounded
                  : Icons.arrow_forward_rounded,
              color: warmCream,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}
